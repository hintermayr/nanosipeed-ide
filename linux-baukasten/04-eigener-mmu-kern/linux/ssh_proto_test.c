/* ssh_proto_test.c - Host-Selbsttest der SSH-Transportschicht (ssh_proto.c).
 * Prueft:
 *  - chacha20-poly1305@openssh.com gegen eine spec-treue Referenz + Round-Trip + Tamper
 *  - curve25519-sha256 Exchange-Hash H gegen Referenz
 *  - RFC-4253-KDF gegen Referenz
 *  - einen VOLLSTAENDIGEN In-Process-Handshake: X25519-KEX, H, Ed25519-Host-
 *    schluessel signiert/verifiziert, beidseitig gleiche Schluessel, Paket-Round-Trip.
 * Referenzwerte unabhaengig mit einer Python-Referenz erzeugt (ChaCha20/Poly1305
 * dort gegen RFC 8439 gegengeprueft). Bauen:  cc -O2 ssh_proto_test.c && ./a.out
 */
#include <stdio.h>
#include <string.h>
#include "ssh_proto.c"
#include "ed25519.c"      /* zieht curve25519.c (x25519) + sha512.c mit herein */

static int hx(char c){ if(c>='0'&&c<='9')return c-'0'; if(c>='a'&&c<='f')return c-'a'+10; if(c>='A'&&c<='F')return c-'A'+10; return 0; }
static unsigned unhex(uint8_t*o,const char*h){ unsigned n=0; while(h[2*n]){ o[n]=(uint8_t)((hx(h[2*n])<<4)|hx(h[2*n+1])); n++; } return n; }

static int pass=0,total=0;
static void check(const char*n,int ok){ total++; if(ok){pass++;printf("  [OK]     %s\n",n);} else printf("  [FEHLER] %s\n",n); }

int main(void){
    uint8_t scratch[1024];

    printf("== SSH-Transport Selbsttest ==\n");

    /* --- 1) openssh-Chiffre gegen Referenz --- */
    {
        uint8_t key[64], packet[64], sealed[128], exp[128];
        unsigned kl = unhex(key, "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"
                                 "202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f");
        (void)kl;
        unsigned pl = unhex(packet, "0a0adeadbeefdeadbeefdeadbeef00000000000000000000");
        ssh_cc_seal(sealed, 3, packet, pl, key);
        unsigned el = unhex(exp, "fb1a92928a4fc2168ca57adc36a022a70508964367dc4cc7c0dd5f479c6f4c96"
                                 "867a3fe591a3b82eb5621541");
        check("chacha20-poly1305@openssh.com Versiegeln == Referenz", (el==pl+4+16) && memcmp(sealed,exp,el)==0);

        /* Round-Trip: Laenge entschluesseln, oeffnen */
        uint32_t plen = ssh_cc_open_len(3, sealed, key);
        uint8_t out[64];
        int ok = (plen==pl) && (ssh_cc_open(out, 3, sealed, plen, key)==0) && (memcmp(out,packet,pl)==0);
        check("openssh-Chiffre Round-Trip (open == Klartext)", ok);

        /* Tamper: ein Byte der Nutzdaten kippen -> Tag muss scheitern */
        uint8_t bad[128]; memcpy(bad, sealed, el); bad[6]^=0x01;
        check("openssh-Chiffre weist manipuliertes Paket ab", ssh_cc_open(out,3,bad,plen,key)!=0);
    }

    /* --- 2) Exchange-Hash gegen Referenz --- */
    uint8_t H[32];
    {
        uint8_t Vc[32],Vs[32],Ic[32],Is[32],Ks[64],Qc[32],Qs[32],K[32],exp[32];
        unsigned Vcl=unhex(Vc,"5353482d322e302d6e616e6f5f636c69656e74");
        unsigned Vsl=unhex(Vs,"5353482d322e302d6e616e6f5f736572766572");
        unsigned Icl=unhex(Ic,"000102030405060708090a0b0c0d0e0f10111213");
        unsigned Isl=unhex(Is,"1415161718191a1b1c1d1e1f2021222324252627");
        unsigned Ksl=unhex(Ks,"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa");
        unhex(Qc,"1111111111111111111111111111111111111111111111111111111111111111");
        unhex(Qs,"2222222222222222222222222222222222222222222222222222222222222222");
        unhex(K, "3333333333333333333333333333333333333333333333333333333333333333");
        ssh_kex_hash(H, Vc,Vcl, Vs,Vsl, Ic,Icl, Is,Isl, Ks,Ksl, Qc,Qs,K, scratch,sizeof scratch);
        unhex(exp,"b6365cc4c1b48105329607b60b9fec33f8d910e096b380806e32b386f8733ce7");
        check("curve25519-sha256 Exchange-Hash == Referenz", memcmp(H,exp,32)==0);
    }

    /* --- 3) KDF gegen Referenz --- */
    {
        uint8_t K[32],Href[32],sid[32],out[64],exp[64];
        unhex(K, "3333333333333333333333333333333333333333333333333333333333333333");
        unhex(Href,"b6365cc4c1b48105329607b60b9fec33f8d910e096b380806e32b386f8733ce7");
        memcpy(sid,Href,32);
        struct { char X; const char*hex; } kv[] = {
            {'A',"b7c9d160d5b39dc5c92dcf6bc37e5d34bc21a9956cce7d5b85f3cd360a9e22fa39559cf8b174b6a59505e883c57dba61c8f2ec781e50ef8eb6d8e3f737cce3ee"},
            {'C',"6e953912aedd876f2f57be7428ec228dbdad776d3d386cb8a4eda311739b2f6360c0f055c750c72c1382c138d14cfd6da185d372cabfbafbbd37f2194c5bb00c"},
            {'E',"a4e533c3b821ab8d3d7b6ddaf111377bcca499fd8a067cc27ecf5d9a6477f41ca24b6aa95acfb8d88fcb870daa0059ae9c93c8449b486b23b135928b9f26e883"},
        };
        int all=1;
        for(unsigned i=0;i<3;i++){
            ssh_kdf(out,64,K,Href,sid,kv[i].X,scratch,sizeof scratch);
            unhex(exp,kv[i].hex);
            if(memcmp(out,exp,64)!=0) all=0;
        }
        check("RFC-4253-KDF (A/C/E, 64 Byte) == Referenz", all);
    }

    /* --- 4) Vollstaendiger In-Process-Handshake --- */
    {
        /* feste ephemere X25519-Schluessel + fester Ed25519-Hostschluessel */
        uint8_t ec[32], es[32], Qc[32], Qs[32], Kc[32], Ks_[32];
        for(int i=0;i<32;i++){ ec[i]=(uint8_t)(0x40+i); es[i]=(uint8_t)(0x80+i); }
        x25519_base(Qc, ec);
        x25519_base(Qs, es);
        x25519(Kc, ec, Qs);     /* Client: eigener priv * Server-Pub  */
        x25519(Ks_, es, Qc);    /* Server: eigener priv * Client-Pub  */
        check("Handshake: gemeinsames X25519-Geheimnis identisch", memcmp(Kc,Ks_,32)==0);

        uint8_t hostseed[32], hostpub[32];
        for(int i=0;i<32;i++) hostseed[i]=(uint8_t)(0xA0+i);
        ed25519_pubkey(hostpub, hostseed);   /* = K_S (Hostschluessel) */

        uint8_t Vc[]="SSH-2.0-nano_client", Vs[]="SSH-2.0-nano_server";
        uint8_t Ic[20],Is[20];
        for(int i=0;i<20;i++){ Ic[i]=(uint8_t)i; Is[i]=(uint8_t)(20+i); }

        uint8_t Hc[32], Hs[32];
        ssh_kex_hash(Hc, Vc,19, Vs,19, Ic,20, Is,20, hostpub,32, Qc,Qs,Kc, scratch,sizeof scratch);
        ssh_kex_hash(Hs, Vc,19, Vs,19, Ic,20, Is,20, hostpub,32, Qc,Qs,Ks_, scratch,sizeof scratch);
        check("Handshake: Exchange-Hash beidseitig identisch", memcmp(Hc,Hs,32)==0);

        /* Server signiert H, Client prueft */
        uint8_t sig[64];
        ed25519_sign(sig, Hs, 32, hostseed, hostpub);
        check("Handshake: Client verifiziert Server-Signatur ueber H", ed25519_verify(sig, Hc, 32, hostpub)==0);

        /* beide leiten den C-Richtungsschluessel (64 B) ab -> muessen gleich sein */
        uint8_t kc[64], ks[64];
        ssh_kdf(kc,64,Kc,Hc,Hc,'C',scratch,sizeof scratch);
        ssh_kdf(ks,64,Ks_,Hs,Hs,'C',scratch,sizeof scratch);
        check("Handshake: abgeleiteter Sitzungsschluessel beidseitig gleich", memcmp(kc,ks,64)==0);

        /* Client versiegelt ein Paket, Server oeffnet es */
        const char *msg = "hallo ueber SSH-Transport!";
        uint8_t packet[64]; uint32_t plen = ssh_pack(packet, (const uint8_t*)msg, (uint32_t)strlen(msg));
        uint8_t sealed[128];
        ssh_cc_seal(sealed, 7, packet, plen, kc);
        uint32_t gl = ssh_cc_open_len(7, sealed, ks);
        uint8_t got[64];
        int ok = (gl==plen) && (ssh_cc_open(got,7,sealed,gl,ks)==0) && (memcmp(got,packet,plen)==0);
        check("Handshake: Paket-Round-Trip ueber abgeleiteten Schluessel", ok);
    }

    if(pass==total) printf("ALLE %d/%d Tests bestanden\n", pass, total);
    else            printf("NUR %d/%d Tests bestanden\n", pass, total);
    return pass==total ? 0 : 1;
}
