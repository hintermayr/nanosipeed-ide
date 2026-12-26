/* ssh_server.c - zusammengesetzter SSH-Server (und Gegen-Client) ueber eine
 * abstrakte Byte-Schnittstelle, interoperabel mit echtem OpenSSH.
 *
 * Bindet die bewiesenen Schichten (ssh_msg.c -> ssh_proto.c -> Primitive) zu einer
 * echten, sequenziellen SSH-Zustandsmaschine zusammen:
 *   1. Versionszeilen-Begruessung  (RFC 4253 4.2, "SSH-2.0-...")
 *   2. KEXINIT-Aushandlung + ECDH-Schluesseltausch  (KLARTEXT-Pakete, vor NEWKEYS)
 *   3. NEWKEYS -> Umschalten auf verschluesselte Pakete
 *   4. ssh-userauth-Dienst + Public-Key-Authentifizierung (RFC 4252), inkl. des
 *      OpenSSH-ueblichen Ablaufs "none" -> FAILURE, publickey-Probe -> PK_OK, Signatur
 *   5. Kanal oeffnen, pty-req/env/shell/exec behandeln, CHANNEL_DATA, exit-status/EOF/CLOSE
 *
 * Der einzige neue Baustein gegenueber ssh_msg.c ist die *Ablaufsteuerung* selbst:
 * Begruessungszeilen, der KLARTEXT-Paketrahmen fuer die KEX-Phase (RFC 4253 6:
 * (4+1+payload+pad) ist Vielfaches von 8, Laengenfeld MITGEZAEHLT), die laufenden
 * Sequenznummern je Richtung und der Phasenuebergang bei NEWKEYS. Keine neue Krypto.
 *
 * Transport-agnostisch: der Aufrufer liefert recv/send-Callbacks (ssh_io). Im Hosttest
 * sind das POSIX-Sockets (socketpair bzw. ein echter TCP-Socket fuer OpenSSH-Interop);
 * am Board werden es UART- oder W5500-Bytes. Dieselbe Zustandsmaschine laeuft dann auf
 * echter Hardware - nur die 2 Callbacks aendern sich.
 */
#ifndef SSH_SERVER_C
#define SSH_SERVER_C

#include "ssh_msg.c"

/* weitere Nachrichtentypen (RFC 4252/4254) */
#define SSH_MSG_USERAUTH_PK_OK        60
#define SSH_MSG_GLOBAL_REQUEST        80
#define SSH_MSG_REQUEST_SUCCESS       81
#define SSH_MSG_REQUEST_FAILURE       82
#define SSH_MSG_CHANNEL_WINDOW_ADJUST 93

#define SSH_PKT_MAX 8192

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
static int io_read_fully_1(ssh_io *io, uint8_t *b){ return io_read_fully(io, b, 1); }

/* ---- Verbindungszustand: Schluessel, Sequenznummern, Phase ---- */
typedef struct {
    ssh_io *io;
    const uint8_t *send_key;   /* 64 Byte, gueltig ab NEWKEYS (Senderichtung) */
    const uint8_t *recv_key;   /* 64 Byte, gueltig ab NEWKEYS (Empfangsrichtung) */
    uint64_t sseq, rseq;
    int encrypted;             /* 0 = Klartext (KEX-Phase), 1 = ab NEWKEYS */
} ssh_conn;

/* ---- Klartext-Paket (nur vor NEWKEYS): u32(plen) || padlen||payload||pad.
 * RFC 4253 6: (4 + 1 + payload + pad) ist Vielfaches von 8, pad >= 4.      ---- */
static int pt_send(ssh_conn *c, const uint8_t *payload, uint32_t paylen){
    uint8_t wire[SSH_PKT_MAX];
    uint32_t base = 4 + 1 + paylen;
    uint32_t pad  = 8 - (base % 8);
    if(pad < 4) pad += 8;
    uint32_t plen = 1 + paylen + pad;          /* Wert des Laengenfeldes */
    if(4 + plen > sizeof wire) return -1;
    wire[0]=(uint8_t)(plen>>24); wire[1]=(uint8_t)(plen>>16);
    wire[2]=(uint8_t)(plen>>8);  wire[3]=(uint8_t)plen;
    wire[4]=(uint8_t)pad;
    for(uint32_t i=0;i<paylen;i++) wire[5+i]=payload[i];
    for(uint32_t i=0;i<pad;i++)    wire[5+paylen+i]=0;
    if(c->io->send(c->io->ctx, wire, 4+plen) != 0) return -1;
    c->sseq++;
    return 0;
}
static int pt_recv(ssh_conn *c, uint8_t *payload, uint32_t *paylen){
    uint8_t hdr[4];
    if(io_read_fully(c->io, hdr, 4) != 0) return -1;
    uint32_t plen = ((uint32_t)hdr[0]<<24)|((uint32_t)hdr[1]<<16)|((uint32_t)hdr[2]<<8)|hdr[3];
    if(plen == 0 || plen > SSH_PKT_MAX-4) return -1;
    uint8_t packet[SSH_PKT_MAX];
    if(io_read_fully(c->io, packet, plen) != 0) return -1;
    uint8_t pad = packet[0];
    if((uint32_t)pad + 1 > plen) return -1;
    *paylen = plen - 1 - pad;
    for(uint32_t i=0;i<*paylen;i++) payload[i] = packet[1+i];
    c->rseq++;
    return 0;
}

/* ---- Verschluesseltes Paket (ab NEWKEYS): chacha20-poly1305@openssh.com ---- */
static int enc_send(ssh_conn *c, const uint8_t *payload, uint32_t paylen){
    uint8_t wire[SSH_PKT_MAX];
    if(4 + 1 + paylen + 8 + 16 > sizeof wire) return -1;
    uint32_t wl = ssh_packet_send(wire, c->sseq, payload, paylen, c->send_key);
    if(c->io->send(c->io->ctx, wire, wl) != 0) return -1;
    c->sseq++;
    return 0;
}
static int enc_recv(ssh_conn *c, uint8_t *payload, uint32_t *paylen){
    uint8_t wire[SSH_PKT_MAX];
    if(io_read_fully(c->io, wire, 4) != 0) return -1;
    uint32_t plen = ssh_cc_open_len(c->rseq, wire, c->recv_key);
    if(plen == 0 || plen > sizeof(wire)-20) return -1;
    if(io_read_fully(c->io, wire+4, plen+16) != 0) return -1;
    if(ssh_packet_recv(payload, paylen, c->rseq, wire, c->recv_key) != 0) return -1;
    c->rseq++;
    return 0;
}

/* Einheitlicher Versand/Empfang je nach Phase */
static int ssh_send(ssh_conn *c, const uint8_t *p, uint32_t n){
    return c->encrypted ? enc_send(c,p,n) : pt_send(c,p,n);
}
static int ssh_recv(ssh_conn *c, uint8_t *p, uint32_t *n){
    return c->encrypted ? enc_recv(c,p,n) : pt_recv(c,p,n);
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
    /* Gegenzeile lesen; evtl. vorangehende Hinweiszeilen (nicht "SSH-") ueberlesen */
    uint32_t p = 0;
    for(;;){
        uint8_t ch;
        if(io_read_fully_1(io, &ch) != 0) return -1;
        if(ch == '\n'){
            peer_id[p] = 0;
            if(p >= 4 && peer_id[0]=='S'&&peer_id[1]=='S'&&peer_id[2]=='H'&&peer_id[3]=='-')
                return (int)p;
            p = 0;                       /* war eine Vorspannzeile -> naechste lesen */
            continue;
        }
        if(ch == '\r') continue;
        if(p < peer_cap-1) peer_id[p++] = ch;
    }
}

#define SSH_SRV_ID "SSH-2.0-nanosipeed_0.1"
#define SSH_CLI_ID "SSH-2.0-nanosipeed_cli_0.1"

/* ---- gemeinsamer KEX-Teil: fuehrt H, K und die Sitzungsschluessel herbei ----
 * Rolle: is_server. Fuellt cs (Client->Server) und sc (Server->Client) sowie H.
 * Vor Aufruf: Begruessung erledigt, V_c/V_s bekannt. */

/* ============================ SERVER ============================ */
static int ssh_server_run(ssh_io *io, const uint8_t hostseed[32],
                          const uint8_t eph_s[32], const uint8_t authorized_pub[32]){
    uint8_t scratch[4096], pay[SSH_PKT_MAX], msg[SSH_PKT_MAX];
    uint32_t paylen, ml;
    ssh_conn c = { io, 0, 0, 0, 0, 0 };

    /* 1) Begruessung */
    uint8_t Vc[256];
    int vcl = ssh_banner_exchange(io, SSH_SRV_ID, Vc, sizeof Vc);
    if(vcl < 0) return -1;
    const char *Vs = SSH_SRV_ID;
    uint32_t Vsl = (uint32_t)__builtin_strlen(Vs);

    uint8_t hostpub[32], Qs[32];
    ed25519_pubkey(hostpub, hostseed);
    x25519_base(Qs, eph_s);

    /* 2) KEXINIT senden + empfangen */
    uint8_t Is[256], Ic[4096];
    uint8_t cookie[16]; for(int i=0;i<16;i++) cookie[i]=(uint8_t)(0x90+i);
    uint32_t Isl = ssh_build_kexinit(Is, sizeof Is, cookie);
    if(pt_send(&c, Is, Isl) != 0) return -1;
    if(pt_recv(&c, Ic, &ml) != 0 || Ic[0] != SSH_MSG_KEXINIT) return -1;
    uint32_t Icl = ml;

    /* KEX_ECDH_INIT -> Q_C */
    if(pt_recv(&c, pay, &paylen) != 0) return -1;
    uint8_t Qc[32];
    { ssh_rd r = { pay, paylen, 0 };
      if(rd_u8(&r) != SSH_MSG_KEX_ECDH_INIT) return -1;
      uint32_t n; const uint8_t *q = rd_string(&r,&n);
      if(!q || n!=32) return -1;
      for(int i=0;i<32;i++) Qc[i]=q[i]; }

    /* K, H, Signatur, KEX_ECDH_REPLY */
    uint8_t K[32], H[32], Ksb[64], sig[64], sigb[128], reply[256];
    uint32_t Ksbl = ssh_build_hostkey(Ksb, sizeof Ksb, hostpub);
    x25519(K, eph_s, Qc);
    ssh_kex_hash(H, Vc,(uint32_t)vcl, (const uint8_t*)Vs,Vsl, Ic,Icl, Is,Isl,
                 Ksb,Ksbl, Qc,Qs,K, scratch,sizeof scratch);
    ed25519_sign(sig, H, 32, hostseed, hostpub);
    uint32_t sigbl = ssh_build_sigblob(sigb, sizeof sigb, sig);
    uint32_t rl = ssh_build_ecdh_reply(reply, sizeof reply, Ksb,Ksbl, Qs, sigb,sigbl);
    if(pt_send(&c, reply, rl) != 0) return -1;

    /* 3) NEWKEYS */
    uint8_t nk = SSH_MSG_NEWKEYS;
    if(pt_send(&c, &nk, 1) != 0) return -1;
    if(pt_recv(&c, pay, &paylen) != 0 || pay[0] != SSH_MSG_NEWKEYS) return -1;

    uint8_t cs[64], sc[64];
    ssh_kdf(cs, 64, K, H, H, 'C', scratch, sizeof scratch);   /* Client->Server (wir empfangen) */
    ssh_kdf(sc, 64, K, H, H, 'D', scratch, sizeof scratch);   /* Server->Client (wir senden)    */
    c.recv_key = cs; c.send_key = sc; c.encrypted = 1;
    const uint8_t *sid = H;

    /* 4) ssh-userauth */
    if(enc_recv(&c, pay, &paylen) != 0 || pay[0] != SSH_MSG_SERVICE_REQUEST) return -1;
    { sp_buf b={msg,0,sizeof msg};
      sp_put_u8(&b, SSH_MSG_SERVICE_ACCEPT); sp_put_string(&b,"ssh-userauth",12);
      if(enc_send(&c, msg, b.len) != 0) return -1; }

    /* Userauth-Automat: "none" -> FAILURE(publickey); publickey-Probe -> PK_OK;
     * publickey mit Signatur -> SUCCESS (oder FAILURE). */
    uint8_t user_pub[32]; int authed = 0;
    while(!authed){
        if(enc_recv(&c, pay, &paylen) != 0) return -1;
        if(pay[0] != SSH_MSG_USERAUTH_REQUEST) return -1;
        ssh_rd r = { pay, paylen, 1 };
        uint32_t ul; const uint8_t *user = rd_string(&r,&ul);
        uint32_t svl; rd_string(&r,&svl);                 /* service */
        uint32_t mnl; const uint8_t *meth = rd_string(&r,&mnl);
        if(!user || !meth) return -1;
        if(mnl==9 && __builtin_memcmp(meth,"publickey",9)==0){
            uint8_t has_sig = rd_u8(&r);
            uint32_t al; const uint8_t *alg = rd_string(&r,&al);
            uint32_t pkl; const uint8_t *pkblob = rd_string(&r,&pkl);
            if(!alg || !pkblob) return -1;
            if(!has_sig){
                /* Probe: Schluessel annehmbar? -> PK_OK (Algo + Blob zurueck) */
                sp_buf b={msg,0,sizeof msg};
                sp_put_u8(&b, SSH_MSG_USERAUTH_PK_OK);
                sp_put_string(&b, alg, al);
                sp_put_string(&b, pkblob, pkl);
                if(enc_send(&c, msg, b.len) != 0) return -1;
                continue;
            }
            /* mit Signatur: gegen Session-ID pruefen */
            if(ssh_verify_userauth(pay, paylen, sid, 32, user_pub)==0
               && __builtin_memcmp(user_pub, authorized_pub, 32)==0){
                uint8_t ok = SSH_MSG_USERAUTH_SUCCESS;
                if(enc_send(&c, &ok, 1) != 0) return -1;
                authed = 1;
                continue;
            }
        }
        /* alles andere (none, falscher Schluessel) -> FAILURE, weiter auffordern */
        sp_buf b={msg,0,sizeof msg};
        sp_put_u8(&b, SSH_MSG_USERAUTH_FAILURE);
        sp_put_string(&b, "publickey", 9);
        sp_put_u8(&b, 0);
        if(enc_send(&c, msg, b.len) != 0) return -1;
    }

    /* 5) Kanal oeffnen (GLOBAL_REQUEST davor ggf. ueberlesen) */
    uint32_t peer_ch = 0;
    for(;;){
        if(enc_recv(&c, pay, &paylen) != 0) return -1;
        if(pay[0] == SSH_MSG_GLOBAL_REQUEST){
            ssh_rd r={pay,paylen,1}; uint32_t nl; rd_string(&r,&nl);
            uint8_t wr = rd_u8(&r);
            if(wr){ uint8_t f=SSH_MSG_REQUEST_FAILURE; if(enc_send(&c,&f,1)!=0) return -1; }
            continue;
        }
        if(pay[0] == SSH_MSG_CHANNEL_OPEN){
            ssh_rd r={pay,paylen,1}; uint32_t tnl; rd_string(&r,&tnl);
            peer_ch = rd_u32(&r);
            break;
        }
        return -1;
    }
    uint32_t ccl = ssh_build_channel_open_conf(msg, sizeof msg, peer_ch, 0, 0x200000, 32768);
    if(enc_send(&c, msg, ccl) != 0) return -1;

    /* Kanal-Anfragen bis shell/exec */
    int started = 0;
    while(!started){
        if(enc_recv(&c, pay, &paylen) != 0) return -1;
        if(pay[0] == SSH_MSG_CHANNEL_REQUEST){
            ssh_rd r={pay,paylen,1}; rd_u32(&r);
            uint32_t rl2; const uint8_t *rt = rd_string(&r,&rl2);
            uint8_t wr = rd_u8(&r);
            int is_shell = (rl2==5 && __builtin_memcmp(rt,"shell",5)==0);
            int is_exec  = (rl2==4 && __builtin_memcmp(rt,"exec",4)==0);
            int is_pty   = (rl2==7 && __builtin_memcmp(rt,"pty-req",7)==0);
            if(is_shell || is_exec){
                if(wr){ uint32_t s=ssh_build_channel_success(msg,sizeof msg,peer_ch);
                        if(enc_send(&c,msg,s)!=0) return -1; }
                started = 1;
            } else if(is_pty){
                if(wr){ uint32_t s=ssh_build_channel_success(msg,sizeof msg,peer_ch);
                        if(enc_send(&c,msg,s)!=0) return -1; }
            } else {
                if(wr){ sp_buf b={msg,0,sizeof msg};
                        sp_put_u8(&b,SSH_MSG_CHANNEL_FAILURE); sp_put_u32(&b,peer_ch);
                        if(enc_send(&c,msg,b.len)!=0) return -1; }
            }
        } else if(pay[0]==SSH_MSG_CHANNEL_EOF || pay[0]==SSH_MSG_CHANNEL_CLOSE){
            started = 1;   /* Client gibt auf -> trotzdem sauber schliessen */
        }
        /* WINDOW_ADJUST u.a. ignorieren */
    }

    /* Begruessung in den Kanal */
    const char *welcome = "nanosipeed ssh bereit\n";
    uint32_t wl = ssh_build_channel_data(msg, sizeof msg, peer_ch,
                                         (const uint8_t*)welcome,
                                         (uint32_t)__builtin_strlen(welcome));
    if(enc_send(&c, msg, wl) != 0) return -1;

    /* interaktive Schleife: CHANNEL_DATA beantworten; bei "exit"/EOF/CLOSE beenden */
    int finishing = 0;
    for(;;){
        if(enc_recv(&c, pay, &paylen) != 0) return -1;
        uint8_t t = pay[0];
        if(t == SSH_MSG_CHANNEL_DATA){
            uint32_t ch; const uint8_t *d; uint32_t dl;
            if(ssh_parse_channel_data(pay, paylen, &ch, &d, &dl) != 0) return -1;
            if(dl==5 && __builtin_memcmp(d,"exit\n",5)==0){ finishing=1; }
            else {
                uint8_t resp[1024]; uint32_t rp=0; resp[rp++]='>'; resp[rp++]=' ';
                for(uint32_t i=0;i<dl && rp<sizeof resp;i++) resp[rp++]=d[i];
                uint32_t ol = ssh_build_channel_data(msg, sizeof msg, peer_ch, resp, rp);
                if(enc_send(&c, msg, ol) != 0) return -1;
            }
        } else if(t == SSH_MSG_CHANNEL_EOF){
            finishing = 1;
        } else if(t == SSH_MSG_CHANNEL_CLOSE){
            break;
        }
        if(finishing){
            /* exit-status 0, EOF, CLOSE */
            { sp_buf b={msg,0,sizeof msg};
              sp_put_u8(&b,SSH_MSG_CHANNEL_REQUEST); sp_put_u32(&b,peer_ch);
              sp_put_string(&b,"exit-status",11); sp_put_u8(&b,0); sp_put_u32(&b,0);
              if(enc_send(&c,msg,b.len)!=0) return -1; }
            { sp_buf b={msg,0,sizeof msg};
              sp_put_u8(&b,SSH_MSG_CHANNEL_EOF); sp_put_u32(&b,peer_ch);
              if(enc_send(&c,msg,b.len)!=0) return -1; }
            { sp_buf b={msg,0,sizeof msg};
              sp_put_u8(&b,SSH_MSG_CHANNEL_CLOSE); sp_put_u32(&b,peer_ch);
              if(enc_send(&c,msg,b.len)!=0) return -1; }
            /* auf das CLOSE des Clients warten (oder EOF der Leitung) */
            for(;;){ if(enc_recv(&c, pay, &paylen)!=0) return 0;
                     if(pay[0]==SSH_MSG_CHANNEL_CLOSE) return 0; }
        }
    }
    return 0;
}

/* ============================ CLIENT ============================
 * Eigener Gegen-Client (fuer den In-Memory-/socketpair-Test). Verifiziert den
 * Hostschluessel gegen expected_hostpub, meldet sich per Public Key an, oeffnet
 * Kanal+Shell, schickt command und legt die Serverantwort in reply_out ab.
 */
static int ssh_client_run(ssh_io *io, const uint8_t expected_hostpub[32],
                          const uint8_t eph_c[32],
                          const uint8_t userseed[32], const char *user,
                          const char *command,
                          uint8_t *reply_out, uint32_t *reply_len){
    uint8_t scratch[4096], pay[SSH_PKT_MAX], msg[SSH_PKT_MAX];
    uint32_t paylen, ml;
    ssh_conn c = { io, 0, 0, 0, 0, 0 };

    uint8_t Vs[256];
    int vsl = ssh_banner_exchange(io, SSH_CLI_ID, Vs, sizeof Vs);
    if(vsl < 0) return -1;
    const char *Vc = SSH_CLI_ID;
    uint32_t Vcl = (uint32_t)__builtin_strlen(Vc);

    uint8_t Qc[32]; x25519_base(Qc, eph_c);

    uint8_t Ic[256], Is[4096];
    uint8_t cookie[16]; for(int i=0;i<16;i++) cookie[i]=(uint8_t)(0x10+i);
    uint32_t Icl = ssh_build_kexinit(Ic, sizeof Ic, cookie);
    if(pt_send(&c, Ic, Icl) != 0) return -1;
    if(pt_recv(&c, Is, &ml) != 0 || Is[0] != SSH_MSG_KEXINIT) return -1;
    uint32_t Isl = ml;

    uint8_t init[64]; uint32_t il = ssh_build_ecdh_init(init, sizeof init, Qc);
    if(pt_send(&c, init, il) != 0) return -1;

    if(pt_recv(&c, pay, &paylen) != 0) return -1;
    uint8_t hostpub[32], Qs[32], hsig[64];
    { ssh_rd r = { pay, paylen, 0 };
      if(rd_u8(&r) != SSH_MSG_KEX_ECDH_REPLY) return -1;
      uint32_t hkl; const uint8_t *hk = rd_string(&r,&hkl);
      uint32_t qsl; const uint8_t *qs = rd_string(&r,&qsl);
      uint32_t sbl; const uint8_t *sb = rd_string(&r,&sbl);
      if(!hk||!qs||qsl!=32||!sb) return -1;
      ssh_rd rh={hk,hkl,0}; uint32_t nnl; const uint8_t*nn=rd_string(&rh,&nnl);
      uint32_t pkl; const uint8_t*pk=rd_string(&rh,&pkl);
      ssh_rd rs={sb,sbl,0}; uint32_t snl; const uint8_t*sn=rd_string(&rs,&snl);
      uint32_t sgl; const uint8_t*sg=rd_string(&rs,&sgl);
      if(!nn||nnl!=11||__builtin_memcmp(nn,"ssh-ed25519",11)!=0||!pk||pkl!=32) return -1;
      if(!sn||snl!=11||__builtin_memcmp(sn,"ssh-ed25519",11)!=0||!sg||sgl!=64) return -1;
      for(int i=0;i<32;i++){ hostpub[i]=pk[i]; Qs[i]=qs[i]; } for(int i=0;i<64;i++) hsig[i]=sg[i]; }
    if(__builtin_memcmp(hostpub, expected_hostpub, 32) != 0) return -1;

    uint8_t K[32], H[32], Ksb[64];
    uint32_t Ksbl = ssh_build_hostkey(Ksb, sizeof Ksb, hostpub);
    x25519(K, eph_c, Qs);
    ssh_kex_hash(H, (const uint8_t*)Vc,Vcl, Vs,(uint32_t)vsl, Ic,Icl, Is,Isl,
                 Ksb,Ksbl, Qc,Qs,K, scratch,sizeof scratch);
    if(ed25519_verify(hsig, H, 32, hostpub) != 0) return -1;

    uint8_t nk = SSH_MSG_NEWKEYS;
    if(pt_send(&c, &nk, 1) != 0) return -1;
    if(pt_recv(&c, pay, &paylen) != 0 || pay[0] != SSH_MSG_NEWKEYS) return -1;

    uint8_t cs[64], sc[64];
    ssh_kdf(cs, 64, K, H, H, 'C', scratch, sizeof scratch);
    ssh_kdf(sc, 64, K, H, H, 'D', scratch, sizeof scratch);
    c.send_key = cs; c.recv_key = sc; c.encrypted = 1;
    const uint8_t *sid = H;

    { sp_buf b={msg,0,sizeof msg};
      sp_put_u8(&b,SSH_MSG_SERVICE_REQUEST); sp_put_string(&b,"ssh-userauth",12);
      if(enc_send(&c, msg, b.len) != 0) return -1; }
    if(enc_recv(&c, pay, &paylen) != 0 || pay[0] != SSH_MSG_SERVICE_ACCEPT) return -1;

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
    if(enc_send(&c, areq, arl) != 0) return -1;
    if(enc_recv(&c, pay, &paylen) != 0 || pay[0] != SSH_MSG_USERAUTH_SUCCESS) return -1;

    uint32_t col = ssh_build_channel_open(msg, sizeof msg, 0, 0x200000, 32768);
    if(enc_send(&c, msg, col) != 0) return -1;
    if(enc_recv(&c, pay, &paylen) != 0 || pay[0] != SSH_MSG_CHANNEL_OPEN_CONFIRMATION) return -1;
    uint32_t rql = ssh_build_channel_request_shell(msg, sizeof msg, 0, 1);
    if(enc_send(&c, msg, rql) != 0) return -1;
    if(enc_recv(&c, pay, &paylen) != 0 || pay[0] != SSH_MSG_CHANNEL_SUCCESS) return -1;

    /* Begruessung (verwerfen) */
    if(enc_recv(&c, pay, &paylen) != 0 || pay[0] != SSH_MSG_CHANNEL_DATA) return -1;

    uint32_t cl = ssh_build_channel_data(msg, sizeof msg, 0,
                                         (const uint8_t*)command,(uint32_t)__builtin_strlen(command));
    if(enc_send(&c, msg, cl) != 0) return -1;
    /* erste CHANNEL_DATA-Antwort einsammeln */
    for(;;){
        if(enc_recv(&c, pay, &paylen) != 0) return -1;
        if(pay[0]==SSH_MSG_CHANNEL_DATA){
            uint32_t ch; const uint8_t *d; uint32_t dl;
            if(ssh_parse_channel_data(pay, paylen, &ch,&d,&dl)!=0) return -1;
            *reply_len=dl; for(uint32_t i=0;i<dl;i++) reply_out[i]=d[i];
            break;
        }
    }
    /* exit senden, dann bis CHANNEL_CLOSE lesen (exit-status/EOF tolerieren) */
    uint32_t el = ssh_build_channel_data(msg, sizeof msg, 0, (const uint8_t*)"exit\n", 5);
    if(enc_send(&c, msg, el) != 0) return -1;
    for(;;){ if(enc_recv(&c, pay, &paylen)!=0) return 0;
             if(pay[0]==SSH_MSG_CHANNEL_CLOSE) return 0; }
}

#endif /* SSH_SERVER_C */
