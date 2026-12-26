/* ssh_msg_test.c - vollstaendiger In-Memory-SSH-Handschlag ueber die Nachrichtenschicht.
 * Client und Server tauschen echte KEXINIT-/KEX_ECDH_INIT-/KEX_ECDH_REPLY-Nachrichten
 * aus (als Byte-Puffer, ohne Sockets), leiten die Sitzungsschluessel ab und schicken
 * sich danach VERSCHLUESSELTE Pakete. Beweist die Nachrichtenschicht Ende-zu-Ende.
 * Bauen:  cc -O2 ssh_msg_test.c && ./a.out
 */
#include <stdio.h>
#include <string.h>
#include "ssh_msg.c"

static int pass=0,total=0;
static void check(const char*n,int ok){ total++; if(ok){pass++;printf("  [OK]     %s\n",n);} else printf("  [FEHLER] %s\n",n); }

int main(void){
    uint8_t scratch[2048];

    printf("== SSH-Handschlag (In-Memory, Nachrichtenschicht) ==\n");

    /* feste Eingaben fuer Reproduzierbarkeit */
    uint8_t Vc[] = "SSH-2.0-nano_client", Vs[] = "SSH-2.0-nano_server";
    uint8_t ck_c[16], ck_s[16], ec[32], es[32], hseed[32];
    for(int i=0;i<16;i++){ ck_c[i]=(uint8_t)(0x10+i); ck_s[i]=(uint8_t)(0x90+i); }
    for(int i=0;i<32;i++){ ec[i]=(uint8_t)(0x40+i); es[i]=(uint8_t)(0x80+i); hseed[i]=(uint8_t)(0xA0+i); }

    /* oeffentliche Werte */
    uint8_t Qc[32], Qs[32], hostpub[32];
    x25519_base(Qc, ec);
    x25519_base(Qs, es);
    ed25519_pubkey(hostpub, hseed);

    /* --- KEXINIT beider Seiten (die Payloads gehen in den Exchange-Hash) --- */
    uint8_t Ic[256], Is[256];
    uint32_t Icl = ssh_build_kexinit(Ic, sizeof Ic, ck_c);
    uint32_t Isl = ssh_build_kexinit(Is, sizeof Is, ck_s);
    check("KEXINIT gebaut (Client+Server)", Icl>21 && Isl>21 && Ic[0]==SSH_MSG_KEXINIT);

    /* --- Client -> Server: KEX_ECDH_INIT --- */
    uint8_t m_init[64]; uint32_t m_init_len = ssh_build_ecdh_init(m_init, sizeof m_init, Qc);

    /* === SERVER verarbeitet ECDH_INIT === */
    uint8_t Qc_srv[32]; int srv_ok;
    {
        ssh_rd r = { m_init, m_init_len, 0 };
        uint8_t t = rd_u8(&r);
        uint32_t n; const uint8_t *q = rd_string(&r, &n);
        srv_ok = (t==SSH_MSG_KEX_ECDH_INIT) && (n==32) && q;
        if(q) memcpy(Qc_srv, q, 32);
    }
    check("Server parst KEX_ECDH_INIT (Q_C korrekt)", srv_ok && memcmp(Qc_srv,Qc,32)==0);

    /* Server: K, Hostkey-Blob, H, Signatur, ECDH_REPLY */
    uint8_t K_srv[32], Hs[32], Ksb[64], sig[64], sigb[128], m_reply[256];
    uint32_t Ksbl = ssh_build_hostkey(Ksb, sizeof Ksb, hostpub);
    x25519(K_srv, es, Qc_srv);
    ssh_kex_hash(Hs, Vc,19, Vs,19, Ic,Icl, Is,Isl, Ksb,Ksbl, Qc_srv,Qs,K_srv, scratch,sizeof scratch);
    ed25519_sign(sig, Hs, 32, hseed, hostpub);
    uint32_t sigbl = ssh_build_sigblob(sigb, sizeof sigb, sig);
    uint32_t m_reply_len = ssh_build_ecdh_reply(m_reply, sizeof m_reply, Ksb,Ksbl, Qs, sigb,sigbl);

    /* === CLIENT verarbeitet ECDH_REPLY === */
    uint8_t K_cli[32], Hc[32], cli_pub[32], cli_sig[64], Qs_cli[32];
    int parse_ok=0, verify_ok=0;
    {
        ssh_rd r = { m_reply, m_reply_len, 0 };
        uint8_t t = rd_u8(&r);
        uint32_t hkl; const uint8_t *hk = rd_string(&r, &hkl);      /* K_S Blob */
        uint32_t qsl; const uint8_t *qs = rd_string(&r, &qsl);      /* Q_S      */
        uint32_t sbl; const uint8_t *sb = rd_string(&r, &sbl);      /* sig Blob */
        if(t==SSH_MSG_KEX_ECDH_REPLY && hk && qs && qsl==32 && sb){
            /* Hostkey-Blob auspacken: string("ssh-ed25519") || string(pub) */
            ssh_rd rh = { hk, hkl, 0 };
            uint32_t nnl; const uint8_t *nn = rd_string(&rh, &nnl);
            uint32_t pkl; const uint8_t *pk = rd_string(&rh, &pkl);
            /* Signatur-Blob auspacken */
            ssh_rd rs = { sb, sbl, 0 };
            uint32_t snl; const uint8_t *sn = rd_string(&rs, &snl);
            uint32_t sgl; const uint8_t *sg = rd_string(&rs, &sgl);
            if(nn && nnl==11 && memcmp(nn,"ssh-ed25519",11)==0 && pk && pkl==32 &&
               sn && snl==11 && memcmp(sn,"ssh-ed25519",11)==0 && sg && sgl==64){
                memcpy(cli_pub, pk, 32); memcpy(Qs_cli, qs, 32); memcpy(cli_sig, sg, 64);
                parse_ok = 1;
            }
        }
    }
    check("Client parst KEX_ECDH_REPLY (Hostkey/Q_S/Signatur)", parse_ok);

    if(parse_ok){
        x25519(K_cli, ec, Qs_cli);
        ssh_kex_hash(Hc, Vc,19, Vs,19, Ic,Icl, Is,Isl, Ksb,Ksbl, Qc,Qs_cli,K_cli, scratch,sizeof scratch);
        verify_ok = (ed25519_verify(cli_sig, Hc, 32, cli_pub)==0);
    }
    check("Client: K stimmt beidseitig", parse_ok && memcmp(K_cli,K_srv,32)==0);
    check("Client: Exchange-Hash stimmt beidseitig", parse_ok && memcmp(Hc,Hs,32)==0);
    check("Client verifiziert Hostschluessel-Signatur ueber H", verify_ok);

    /* --- Sitzungsschluessel ableiten (C = c->s, D = s->c) --- */
    uint8_t cs_cli[64], sc_cli[64], cs_srv[64], sc_srv[64];
    ssh_kdf(cs_cli,64,K_cli,Hc,Hc,'C',scratch,sizeof scratch);
    ssh_kdf(sc_cli,64,K_cli,Hc,Hc,'D',scratch,sizeof scratch);
    ssh_kdf(cs_srv,64,K_srv,Hs,Hs,'C',scratch,sizeof scratch);
    ssh_kdf(sc_srv,64,K_srv,Hs,Hs,'D',scratch,sizeof scratch);
    check("Sitzungsschluessel c->s beidseitig gleich", memcmp(cs_cli,cs_srv,64)==0);
    check("Sitzungsschluessel s->c beidseitig gleich", memcmp(sc_cli,sc_srv,64)==0);

    /* --- verschluesselte Anwendungs-Pakete in beide Richtungen --- */
    {
        const char *req = "hallo server, dies ist verschluesselt";
        uint8_t wire[128], got[128]; uint32_t glen;
        uint32_t wl = ssh_packet_send(wire, 0, (const uint8_t*)req, (uint32_t)strlen(req), cs_cli);
        int ok = (ssh_packet_recv(got,&glen,0,wire,cs_srv)==0)
                 && glen==strlen(req) && memcmp(got,req,glen)==0;
        check("verschluesseltes Paket Client->Server", ok);
        (void)wl;

        const char *resp = "hallo client, empfangen und entschluesselt";
        uint32_t wl2 = ssh_packet_send(wire, 0, (const uint8_t*)resp, (uint32_t)strlen(resp), sc_srv);
        int ok2 = (ssh_packet_recv(got,&glen,0,wire,sc_cli)==0)
                  && glen==strlen(resp) && memcmp(got,resp,glen)==0;
        check("verschluesseltes Paket Server->Client", ok2);
        (void)wl2;

        /* Manipulation erkannt */
        uint32_t wl3 = ssh_packet_send(wire, 1, (const uint8_t*)req, (uint32_t)strlen(req), cs_cli);
        wire[8] ^= 0x01;
        check("manipuliertes Paket wird abgewiesen", ssh_packet_recv(got,&glen,1,wire,cs_srv)!=0);
        (void)wl3;
    }

    /* --- Benutzer-Authentifizierung per Public Key (RFC 4252) --- */
    {
        /* Session-ID = erster Exchange-Hash H */
        const uint8_t *sid = Hc;
        /* Nutzer-Schluessel (Ed25519) */
        uint8_t useed[32], upub[32];
        for(int i=0;i<32;i++) useed[i]=(uint8_t)(0xC0+i);
        ed25519_pubkey(upub, useed);
        const char *user = "mammut";

        /* pk_blob = string("ssh-ed25519") || string(upub) */
        uint8_t pkblob[64]; uint32_t pkbl = ssh_build_hostkey(pkblob, sizeof pkblob, upub);

        /* Client signiert die session-gebundenen Daten */
        uint8_t signdata[512];
        uint32_t sdl = ssh_build_userauth_signdata(signdata, sizeof signdata, sid, 32,
                                                   user, (uint32_t)strlen(user), pkblob, pkbl);
        uint8_t usig[64]; ed25519_sign(usig, signdata, sdl, useed, upub);
        uint8_t sigblob[128]; uint32_t sbl = ssh_build_sigblob(sigblob, sizeof sigblob, usig);

        /* Client baut die USERAUTH_REQUEST-Nachricht */
        uint8_t req[768];
        uint32_t reqlen = ssh_build_userauth_request(req, sizeof req, user, (uint32_t)strlen(user),
                                                     pkblob, pkbl, sigblob, sbl);

        /* Server prueft */
        uint8_t got_pub[32];
        int vok = (ssh_verify_userauth(req, reqlen, sid, 32, got_pub)==0)
                  && memcmp(got_pub, upub, 32)==0;
        check("Server akzeptiert gueltige Public-Key-Authentifizierung", vok);

        /* Manipulierte Anfrage (ein Byte im Signaturbereich) -> abgewiesen */
        uint8_t bad[768]; memcpy(bad, req, reqlen); bad[reqlen-10] ^= 0x01;
        check("Server weist verfaelschte Authentifizierung ab",
              ssh_verify_userauth(bad, reqlen, sid, 32, got_pub)!=0);

        /* Falsche Session-ID (Replay in anderer Sitzung) -> abgewiesen */
        uint8_t other_sid[32]; memcpy(other_sid, sid, 32); other_sid[0]^=0x01;
        check("Server weist Authentifizierung mit falscher Session-ID ab",
              ssh_verify_userauth(req, reqlen, other_sid, 32, got_pub)!=0);
    }

    /* --- Interaktive Sitzung: Kanal oeffnen, Shell, Daten (RFC 4254) ---
     * Alle Kanal-Nachrichten reiten auf der verschluesselten Paketschicht. */
    {
        uint64_t qcs = 0, qsc = 0;     /* laufende Sequenznummern je Richtung */
        uint8_t wire[256], msg[256]; uint32_t ml;

        /* 1) Client -> Server: CHANNEL_OPEN "session" (sender=0) */
        uint8_t co[64]; uint32_t col = ssh_build_channel_open(co, sizeof co, 0, 0x200000, 32768);
        ssh_packet_send(wire, qcs, co, col, cs_cli);
        int r1 = (ssh_packet_recv(msg,&ml,qcs,wire,cs_srv)==0) && msg[0]==SSH_MSG_CHANNEL_OPEN;
        /* Server liest Kanaltyp "session" */
        { ssh_rd r={msg,ml,1}; uint32_t tnl; const uint8_t*tn=rd_string(&r,&tnl);
          r1 = r1 && tn && tnl==7 && memcmp(tn,"session",7)==0; }
        qcs++;
        check("Kanal: Server empfaengt CHANNEL_OPEN session", r1);

        /* 2) Server -> Client: CHANNEL_OPEN_CONFIRMATION */
        uint8_t cc[64]; uint32_t ccl = ssh_build_channel_open_conf(cc, sizeof cc, 0, 0, 0x200000, 32768);
        ssh_packet_send(wire, qsc, cc, ccl, sc_srv);
        int r2 = (ssh_packet_recv(msg,&ml,qsc,wire,sc_cli)==0) && msg[0]==SSH_MSG_CHANNEL_OPEN_CONFIRMATION;
        qsc++;
        check("Kanal: Client empfaengt OPEN_CONFIRMATION", r2);

        /* 3) Client -> Server: CHANNEL_REQUEST "shell" */
        uint8_t rq[64]; uint32_t rql = ssh_build_channel_request_shell(rq, sizeof rq, 0, 1);
        ssh_packet_send(wire, qcs, rq, rql, cs_cli);
        int r3 = (ssh_packet_recv(msg,&ml,qcs,wire,cs_srv)==0) && msg[0]==SSH_MSG_CHANNEL_REQUEST;
        { ssh_rd r={msg,ml,1}; (void)rd_u32(&r); uint32_t snl; const uint8_t*sn=rd_string(&r,&snl);
          r3 = r3 && sn && snl==5 && memcmp(sn,"shell",5)==0; }
        qcs++;
        /* Server -> Client: CHANNEL_SUCCESS */
        uint8_t su[32]; uint32_t sul = ssh_build_channel_success(su, sizeof su, 0);
        ssh_packet_send(wire, qsc, su, sul, sc_srv);
        int r3b = (ssh_packet_recv(msg,&ml,qsc,wire,sc_cli)==0) && msg[0]==SSH_MSG_CHANNEL_SUCCESS;
        qsc++;
        check("Kanal: Shell angefordert + CHANNEL_SUCCESS", r3 && r3b);

        /* 4) Client -> Server: CHANNEL_DATA (Eingabe) */
        const char *cmd = "uname -a\n";
        uint8_t cd[64]; uint32_t cdl = ssh_build_channel_data(cd, sizeof cd, 0, (const uint8_t*)cmd, (uint32_t)strlen(cmd));
        ssh_packet_send(wire, qcs, cd, cdl, cs_cli);
        uint32_t ch; const uint8_t *dp; uint32_t dl;
        int r4 = (ssh_packet_recv(msg,&ml,qcs,wire,cs_srv)==0)
                 && ssh_parse_channel_data(msg,ml,&ch,&dp,&dl)==0
                 && ch==0 && dl==strlen(cmd) && memcmp(dp,cmd,dl)==0;
        qcs++;
        check("Kanal: CHANNEL_DATA Eingabe Client->Server", r4);

        /* 5) Server -> Client: CHANNEL_DATA (Shell-Ausgabe) */
        const char *outp = "nanosipeed rv32ima GNU/Linux\n";
        uint8_t sd[64]; uint32_t sdl = ssh_build_channel_data(sd, sizeof sd, 0, (const uint8_t*)outp, (uint32_t)strlen(outp));
        ssh_packet_send(wire, qsc, sd, sdl, sc_srv);
        int r5 = (ssh_packet_recv(msg,&ml,qsc,wire,sc_cli)==0)
                 && ssh_parse_channel_data(msg,ml,&ch,&dp,&dl)==0
                 && ch==0 && dl==strlen(outp) && memcmp(dp,outp,dl)==0;
        qsc++;
        check("Kanal: CHANNEL_DATA Shell-Ausgabe Server->Client", r5);
    }

    if(pass==total) printf("ALLE %d/%d Tests bestanden\n", pass, total);
    else            printf("NUR %d/%d Tests bestanden\n", pass, total);
    return pass==total ? 0 : 1;
}
