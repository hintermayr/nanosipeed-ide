/* ssh_server.c - zusammengesetzter SSH-Server (und Gegen-Client) ueber eine
 * abstrakte Byte-Schnittstelle.
 *
 * Bindet die bewiesenen Schichten (ssh_msg.c -> ssh_proto.c -> Primitive) zu einer
 * echten, sequenziellen SSH-Sitzung zusammen:
 *   1. Versionszeilen-Begruessung  (RFC 4253 4.2, "SSH-2.0-...")
 *   2. KEXINIT-Aushandlung + ECDH-Schluesseltausch  (KLARTEXT-Pakete, vor NEWKEYS)
 *   3. NEWKEYS -> Umschalten auf verschluesselte Pakete
 *   4. ssh-userauth-Dienst + Public-Key-Authentifizierung (RFC 4252)
 *   5. Kanal oeffnen, Shell anfordern, CHANNEL_DATA hin und her (RFC 4254)
 *
 * Der einzige neue Baustein gegenueber ssh_msg.c ist die *Ablaufsteuerung* selbst:
 * Begruessungszeilen, Klartext-Paketrahmen fuer die KEX-Phase, die laufenden
 * Sequenznummern je Richtung und der Phasenuebergang bei NEWKEYS. Keine neue Krypto.
 *
 * Transport-agnostisch: der Aufrufer liefert recv/send-Callbacks (ssh_io). Im Hosttest
 * sind das POSIX-Sockets (socketpair); am Board werden es UART- oder W5500-Bytes. Genau
 * dieselbe Zustandsmaschine laeuft dann auf echter Hardware - nur die 2 Callbacks aendern
 * sich. Interop mit echtem OpenSSH bleibt board-/netzpendent (dafuer braucht es die
 * strikte RFC-4253-Klartext-Polsterung inkl. Laengenfeld; hier teilen Client und Server
 * dieselbe AEAD-Polsterkonvention aus ssh_pack, was fuer die eigene Gegenstelle genuegt).
 */
#ifndef SSH_SERVER_C
#define SSH_SERVER_C

#include "ssh_msg.c"

/* ---- Byte-Transport-Abstraktion ----
 * recv: liest bis zu n Bytes, Rueckgabe = gelesene Anzahl (>0) oder <=0 bei EOF/Fehler.
 * send: schreibt genau n Bytes, Rueckgabe 0 = ok, -1 = Fehler.
 */
typedef struct {
    int (*recv)(void *ctx, uint8_t *buf, uint32_t n);
    int (*send)(void *ctx, const uint8_t *buf, uint32_t n);
    void *ctx;
} ssh_io;

static int io_read_fully(ssh_io *io, uint8_t *buf, uint32_t n){
    uint32_t got = 0;
    while(got < n){
        int r = io->recv(io->ctx, buf+got, n-got);
        if(r <= 0) return -1;
        got += (uint32_t)r;
    }
    return 0;
}

/* ---- Begruessungszeile: "<id>\r\n" senden, Gegenzeile (ohne CRLF) lesen ---- */
static int ssh_banner_exchange(ssh_io *io, const char *my_id,
                               uint8_t *peer_id, uint32_t peer_cap){
    uint32_t n = (uint32_t)__builtin_strlen(my_id);
    uint8_t line[256];
    if(n+2 > sizeof line) return -1;
    for(uint32_t i=0;i<n;i++) line[i] = (uint8_t)my_id[i];
    line[n]='\r'; line[n+1]='\n';
    if(io->send(io->ctx, line, n+2) != 0) return -1;
    uint32_t p = 0;
    for(;;){
        uint8_t c;
        if(io_read_fully(io, &c, 1) != 0) return -1;
        if(c == '\n') break;
        if(c == '\r') continue;
        if(p < peer_cap-1) peer_id[p++] = c;
    }
    peer_id[p] = 0;
    return (int)p;
}

/* ---- Klartext-Paket (nur KEX-Phase, vor NEWKEYS): u32(plen) || padlen||payload||pad ---- */
static int pt_send(ssh_io *io, const uint8_t *payload, uint32_t paylen, uint64_t *seq){
    uint8_t packet[1024];
    uint32_t plen = ssh_pack(packet, payload, paylen);
    uint8_t hdr[4] = {(uint8_t)(plen>>24),(uint8_t)(plen>>16),(uint8_t)(plen>>8),(uint8_t)plen};
    if(io->send(io->ctx, hdr, 4) != 0) return -1;
    if(io->send(io->ctx, packet, plen) != 0) return -1;
    (*seq)++;
    return 0;
}
static int pt_recv(ssh_io *io, uint8_t *payload, uint32_t *paylen, uint64_t *seq){
    uint8_t hdr[4];
    if(io_read_fully(io, hdr, 4) != 0) return -1;
    uint32_t plen = ((uint32_t)hdr[0]<<24)|((uint32_t)hdr[1]<<16)|((uint32_t)hdr[2]<<8)|hdr[3];
    if(plen == 0 || plen > 1024) return -1;
    uint8_t packet[1024];
    if(io_read_fully(io, packet, plen) != 0) return -1;
    uint8_t pad = packet[0];
    if((uint32_t)pad + 1 > plen) return -1;
    *paylen = plen - 1 - pad;
    for(uint32_t i=0;i<*paylen;i++) payload[i] = packet[1+i];
    (*seq)++;
    return 0;
}

/* ---- Verschluesseltes Paket (nach NEWKEYS): chacha20-poly1305@openssh.com ---- */
static int enc_send(ssh_io *io, const uint8_t *payload, uint32_t paylen,
                    const uint8_t key[64], uint64_t *seq){
    uint8_t wire[1088];
    uint32_t wl = ssh_packet_send(wire, *seq, payload, paylen, key);
    if(io->send(io->ctx, wire, wl) != 0) return -1;
    (*seq)++;
    return 0;
}
static int enc_recv(ssh_io *io, uint8_t *payload, uint32_t *paylen,
                    const uint8_t key[64], uint64_t *seq){
    uint8_t wire[1088];
    if(io_read_fully(io, wire, 4) != 0) return -1;
    uint32_t plen = ssh_cc_open_len(*seq, wire, key);
    if(plen == 0 || plen > 1024) return -1;
    if(io_read_fully(io, wire+4, plen+16) != 0) return -1;
    if(ssh_packet_recv(payload, paylen, *seq, wire, key) != 0) return -1;
    (*seq)++;
    return 0;
}

#define SSH_SRV_ID "SSH-2.0-nanosipeed_0.1"
#define SSH_CLI_ID "SSH-2.0-nanosipeed_cli_0.1"

/* ============================ SERVER ============================
 * Fuehrt eine komplette Sitzung ueber io. hostseed = Ed25519-Hostschluessel-Seed,
 * eph_s = X25519-Ephemeralskalar des Servers (am Board aus TRNG/DRBG), authorized_pub =
 * zugelassener Ed25519-Nutzer-Pubkey. Rueckgabe 0 bei sauber beendeter Sitzung.
 */
static int ssh_server_run(ssh_io *io, const uint8_t hostseed[32],
                          const uint8_t eph_s[32], const uint8_t authorized_pub[32]){
    uint8_t scratch[2048], pay[1024], msg[1024];
    uint32_t paylen, ml;
    uint64_t rseq = 0, sseq = 0;

    /* 1) Begruessung */
    uint8_t Vc[256];
    int vcl = ssh_banner_exchange(io, SSH_SRV_ID, Vc, sizeof Vc);
    if(vcl < 0) return -1;
    const char *Vs = SSH_SRV_ID;
    uint32_t Vsl = (uint32_t)__builtin_strlen(Vs);

    /* Schluessel/Punkte des Servers */
    uint8_t hostpub[32], Qs[32];
    ed25519_pubkey(hostpub, hostseed);
    x25519_base(Qs, eph_s);

    /* 2) KEXINIT: erst senden, dann das des Clients lesen */
    uint8_t Is[256], Ic[256];
    uint8_t cookie[16]; for(int i=0;i<16;i++) cookie[i]=(uint8_t)(0x90+i);
    uint32_t Isl = ssh_build_kexinit(Is, sizeof Is, cookie);
    if(pt_send(io, Is, Isl, &sseq) != 0) return -1;
    if(pt_recv(io, Ic, &ml, &rseq) != 0) return -1;
    uint32_t Icl = ml;
    if(Ic[0] != SSH_MSG_KEXINIT) return -1;

    /* KEX_ECDH_INIT -> Q_C */
    if(pt_recv(io, pay, &paylen, &rseq) != 0) return -1;
    uint8_t Qc[32];
    {
        ssh_rd r = { pay, paylen, 0 };
        if(rd_u8(&r) != SSH_MSG_KEX_ECDH_INIT) return -1;
        uint32_t n; const uint8_t *q = rd_string(&r, &n);
        if(!q || n != 32) return -1;
        for(int i=0;i<32;i++) Qc[i]=q[i];
    }

    /* K, Hostkey-Blob, Exchange-Hash H, Signatur -> KEX_ECDH_REPLY */
    uint8_t K[32], H[32], Ksb[64], sig[64], sigb[128], reply[256];
    uint32_t Ksbl = ssh_build_hostkey(Ksb, sizeof Ksb, hostpub);
    x25519(K, eph_s, Qc);
    ssh_kex_hash(H, Vc,(uint32_t)vcl, (const uint8_t*)Vs,Vsl, Ic,Icl, Is,Isl,
                 Ksb,Ksbl, Qc,Qs,K, scratch,sizeof scratch);
    ed25519_sign(sig, H, 32, hostseed, hostpub);
    uint32_t sigbl = ssh_build_sigblob(sigb, sizeof sigb, sig);
    uint32_t rl = ssh_build_ecdh_reply(reply, sizeof reply, Ksb,Ksbl, Qs, sigb,sigbl);
    if(pt_send(io, reply, rl, &sseq) != 0) return -1;

    /* 3) NEWKEYS beidseitig (Klartext), dann verschluesselt weiter */
    uint8_t nk = SSH_MSG_NEWKEYS;
    if(pt_send(io, &nk, 1, &sseq) != 0) return -1;
    if(pt_recv(io, pay, &paylen, &rseq) != 0 || pay[0] != SSH_MSG_NEWKEYS) return -1;

    /* Sitzungsschluessel: C = Client->Server (wir empfangen), D = Server->Client (wir senden) */
    uint8_t cs[64], sc[64];
    ssh_kdf(cs, 64, K, H, H, 'C', scratch, sizeof scratch);
    ssh_kdf(sc, 64, K, H, H, 'D', scratch, sizeof scratch);
    const uint8_t *sid = H;   /* Session-ID = erster Exchange-Hash */

    /* 4) ssh-userauth-Dienst */
    if(enc_recv(io, pay, &paylen, cs, &rseq) != 0 || pay[0] != SSH_MSG_SERVICE_REQUEST) return -1;
    { /* SERVICE_ACCEPT("ssh-userauth") */
        sp_buf b = { msg, 0, sizeof msg };
        sp_put_u8(&b, SSH_MSG_SERVICE_ACCEPT);
        sp_put_string(&b, "ssh-userauth", 12);
        if(enc_send(io, msg, b.len, sc, &sseq) != 0) return -1;
    }

    /* Public-Key-Authentifizierung pruefen */
    if(enc_recv(io, pay, &paylen, cs, &rseq) != 0) return -1;
    uint8_t got_pub[32];
    int auth_ok = (ssh_verify_userauth(pay, paylen, sid, 32, got_pub) == 0)
               && (__builtin_memcmp(got_pub, authorized_pub, 32) == 0);
    if(!auth_ok){
        uint8_t f = SSH_MSG_USERAUTH_FAILURE;
        enc_send(io, &f, 1, sc, &sseq);
        return -1;
    }
    uint8_t ok = SSH_MSG_USERAUTH_SUCCESS;
    if(enc_send(io, &ok, 1, sc, &sseq) != 0) return -1;

    /* 5) Kanal oeffnen */
    if(enc_recv(io, pay, &paylen, cs, &rseq) != 0 || pay[0] != SSH_MSG_CHANNEL_OPEN) return -1;
    uint32_t peer_ch;
    { ssh_rd r = { pay, paylen, 1 }; uint32_t tnl; rd_string(&r,&tnl); peer_ch = rd_u32(&r); }
    uint32_t ccl = ssh_build_channel_open_conf(msg, sizeof msg, peer_ch, 0, 0x200000, 32768);
    if(enc_send(io, msg, ccl, sc, &sseq) != 0) return -1;

    /* Shell anfordern */
    if(enc_recv(io, pay, &paylen, cs, &rseq) != 0 || pay[0] != SSH_MSG_CHANNEL_REQUEST) return -1;
    uint32_t sul = ssh_build_channel_success(msg, sizeof msg, peer_ch);
    if(enc_send(io, msg, sul, sc, &sseq) != 0) return -1;

    /* Begruessung in den Kanal */
    const char *welcome = "nanosipeed ssh bereit\n";
    uint32_t wl = ssh_build_channel_data(msg, sizeof msg, peer_ch,
                                         (const uint8_t*)welcome,
                                         (uint32_t)__builtin_strlen(welcome));
    if(enc_send(io, msg, wl, sc, &sseq) != 0) return -1;

    /* Shell-Schleife: Kommando empfangen, beantworten, bei "exit" schliessen */
    for(;;){
        if(enc_recv(io, pay, &paylen, cs, &rseq) != 0) return -1;
        if(pay[0] == SSH_MSG_CHANNEL_CLOSE) break;
        if(pay[0] != SSH_MSG_CHANNEL_DATA) continue;
        uint32_t ch; const uint8_t *d; uint32_t dl;
        if(ssh_parse_channel_data(pay, paylen, &ch, &d, &dl) != 0) return -1;
        if(dl == 5 && __builtin_memcmp(d,"exit\n",5)==0){
            uint8_t cl[8]; sp_buf b={cl,0,sizeof cl};
            sp_put_u8(&b, SSH_MSG_CHANNEL_CLOSE); sp_put_u32(&b, peer_ch);
            enc_send(io, cl, b.len, sc, &sseq);
            break;
        }
        /* Antwort: "> " + Kommando zurueck */
        uint8_t resp[1024]; uint32_t rp = 0;
        resp[rp++]='>'; resp[rp++]=' ';
        for(uint32_t i=0;i<dl && rp<sizeof resp;i++) resp[rp++]=d[i];
        uint32_t ol = ssh_build_channel_data(msg, sizeof msg, peer_ch, resp, rp);
        if(enc_send(io, msg, ol, sc, &sseq) != 0) return -1;
    }
    return 0;
}

/* ============================ CLIENT ============================
 * Spiegelt den Server. Verifiziert den Hostschluessel gegen expected_hostpub, meldet sich
 * mit userseed/user per Public Key an, oeffnet Kanal+Shell, schickt EIN command und legt
 * die Antwort des Servers (nach der Begruessung) in reply_out/reply_len ab, dann "exit".
 */
static int ssh_client_run(ssh_io *io, const uint8_t expected_hostpub[32],
                          const uint8_t eph_c[32],
                          const uint8_t userseed[32], const char *user,
                          const char *command,
                          uint8_t *reply_out, uint32_t *reply_len){
    uint8_t scratch[2048], pay[1024], msg[1024];
    uint32_t paylen, ml;
    uint64_t rseq = 0, sseq = 0;

    uint8_t Vs[256];
    int vsl = ssh_banner_exchange(io, SSH_CLI_ID, Vs, sizeof Vs);
    if(vsl < 0) return -1;
    const char *Vc = SSH_CLI_ID;
    uint32_t Vcl = (uint32_t)__builtin_strlen(Vc);

    uint8_t Qc[32];
    x25519_base(Qc, eph_c);

    /* KEXINIT */
    uint8_t Ic[256], Is[256];
    uint8_t cookie[16]; for(int i=0;i<16;i++) cookie[i]=(uint8_t)(0x10+i);
    uint32_t Icl = ssh_build_kexinit(Ic, sizeof Ic, cookie);
    if(pt_send(io, Ic, Icl, &sseq) != 0) return -1;
    if(pt_recv(io, Is, &ml, &rseq) != 0 || Is[0] != SSH_MSG_KEXINIT) return -1;
    uint32_t Isl = ml;

    /* KEX_ECDH_INIT */
    uint8_t init[64];
    uint32_t il = ssh_build_ecdh_init(init, sizeof init, Qc);
    if(pt_send(io, init, il, &sseq) != 0) return -1;

    /* KEX_ECDH_REPLY */
    if(pt_recv(io, pay, &paylen, &rseq) != 0) return -1;
    uint8_t hostpub[32], Qs[32], hsig[64];
    {
        ssh_rd r = { pay, paylen, 0 };
        if(rd_u8(&r) != SSH_MSG_KEX_ECDH_REPLY) return -1;
        uint32_t hkl; const uint8_t *hk = rd_string(&r, &hkl);
        uint32_t qsl; const uint8_t *qs = rd_string(&r, &qsl);
        uint32_t sbl; const uint8_t *sb = rd_string(&r, &sbl);
        if(!hk || !qs || qsl!=32 || !sb) return -1;
        ssh_rd rh = { hk, hkl, 0 };
        uint32_t nnl; const uint8_t *nn = rd_string(&rh,&nnl);
        uint32_t pkl; const uint8_t *pk = rd_string(&rh,&pkl);
        ssh_rd rs = { sb, sbl, 0 };
        uint32_t snl; const uint8_t *sn = rd_string(&rs,&snl);
        uint32_t sgl; const uint8_t *sg = rd_string(&rs,&sgl);
        if(!nn||nnl!=11||__builtin_memcmp(nn,"ssh-ed25519",11)!=0||!pk||pkl!=32) return -1;
        if(!sn||snl!=11||__builtin_memcmp(sn,"ssh-ed25519",11)!=0||!sg||sgl!=64) return -1;
        for(int i=0;i<32;i++){ hostpub[i]=pk[i]; Qs[i]=qs[i]; }
        for(int i=0;i<64;i++) hsig[i]=sg[i];
    }
    /* Hostschluessel gegen die erwartete Identitaet pruefen (known_hosts) */
    if(__builtin_memcmp(hostpub, expected_hostpub, 32) != 0) return -1;

    uint8_t K[32], H[32], Ksb[64];
    uint32_t Ksbl = ssh_build_hostkey(Ksb, sizeof Ksb, hostpub);
    x25519(K, eph_c, Qs);
    ssh_kex_hash(H, (const uint8_t*)Vc,Vcl, Vs,(uint32_t)vsl, Ic,Icl, Is,Isl,
                 Ksb,Ksbl, Qc,Qs,K, scratch,sizeof scratch);
    if(ed25519_verify(hsig, H, 32, hostpub) != 0) return -1;   /* Hostsignatur */

    /* NEWKEYS */
    uint8_t nk = SSH_MSG_NEWKEYS;
    if(pt_send(io, &nk, 1, &sseq) != 0) return -1;
    if(pt_recv(io, pay, &paylen, &rseq) != 0 || pay[0] != SSH_MSG_NEWKEYS) return -1;

    uint8_t cs[64], sc[64];
    ssh_kdf(cs, 64, K, H, H, 'C', scratch, sizeof scratch);   /* wir senden auf C */
    ssh_kdf(sc, 64, K, H, H, 'D', scratch, sizeof scratch);   /* wir empfangen auf D */
    const uint8_t *sid = H;

    /* SERVICE_REQUEST("ssh-userauth") */
    { sp_buf b={msg,0,sizeof msg};
      sp_put_u8(&b, SSH_MSG_SERVICE_REQUEST); sp_put_string(&b,"ssh-userauth",12);
      if(enc_send(io, msg, b.len, cs, &sseq) != 0) return -1; }
    if(enc_recv(io, pay, &paylen, sc, &rseq) != 0 || pay[0] != SSH_MSG_SERVICE_ACCEPT) return -1;

    /* USERAUTH_REQUEST publickey (session-gebunden signiert) */
    uint8_t upub[32]; ed25519_pubkey(upub, userseed);
    uint8_t pkblob[64]; uint32_t pkbl = ssh_build_hostkey(pkblob, sizeof pkblob, upub);
    uint8_t signdata[512];
    uint32_t sdl = ssh_build_userauth_signdata(signdata, sizeof signdata, sid, 32,
                                               user,(uint32_t)__builtin_strlen(user), pkblob,pkbl);
    uint8_t usig[64]; ed25519_sign(usig, signdata, sdl, userseed, upub);
    uint8_t ausb[128]; uint32_t ausbl = ssh_build_sigblob(ausb, sizeof ausb, usig);
    uint8_t areq[768];
    uint32_t arl = ssh_build_userauth_request(areq, sizeof areq, user,(uint32_t)__builtin_strlen(user),
                                              pkblob,pkbl, ausb,ausbl);
    if(enc_send(io, areq, arl, cs, &sseq) != 0) return -1;
    if(enc_recv(io, pay, &paylen, sc, &rseq) != 0 || pay[0] != SSH_MSG_USERAUTH_SUCCESS) return -1;

    /* Kanal oeffnen + Shell */
    uint32_t col = ssh_build_channel_open(msg, sizeof msg, 0, 0x200000, 32768);
    if(enc_send(io, msg, col, cs, &sseq) != 0) return -1;
    if(enc_recv(io, pay, &paylen, sc, &rseq) != 0 || pay[0] != SSH_MSG_CHANNEL_OPEN_CONFIRMATION) return -1;
    uint32_t rql = ssh_build_channel_request_shell(msg, sizeof msg, 0, 1);
    if(enc_send(io, msg, rql, cs, &sseq) != 0) return -1;
    if(enc_recv(io, pay, &paylen, sc, &rseq) != 0 || pay[0] != SSH_MSG_CHANNEL_SUCCESS) return -1;

    /* Begruessung (verwerfen), dann command senden und Antwort einsammeln */
    if(enc_recv(io, pay, &paylen, sc, &rseq) != 0 || pay[0] != SSH_MSG_CHANNEL_DATA) return -1;

    uint32_t cl = ssh_build_channel_data(msg, sizeof msg, 0,
                                         (const uint8_t*)command,
                                         (uint32_t)__builtin_strlen(command));
    if(enc_send(io, msg, cl, cs, &sseq) != 0) return -1;
    if(enc_recv(io, pay, &paylen, sc, &rseq) != 0 || pay[0] != SSH_MSG_CHANNEL_DATA) return -1;
    { uint32_t ch; const uint8_t *d; uint32_t dl;
      if(ssh_parse_channel_data(pay, paylen, &ch, &d, &dl) != 0) return -1;
      *reply_len = dl;
      for(uint32_t i=0;i<dl;i++) reply_out[i]=d[i]; }

    /* exit -> Kanal schliessen, Server-CHANNEL_CLOSE noch abholen (sauberes Shutdown) */
    uint32_t el = ssh_build_channel_data(msg, sizeof msg, 0, (const uint8_t*)"exit\n", 5);
    if(enc_send(io, msg, el, cs, &sseq) != 0) return -1;
    if(enc_recv(io, pay, &paylen, sc, &rseq) != 0 || pay[0] != SSH_MSG_CHANNEL_CLOSE) return -1;
    return 0;
}

#endif /* SSH_SERVER_C */
