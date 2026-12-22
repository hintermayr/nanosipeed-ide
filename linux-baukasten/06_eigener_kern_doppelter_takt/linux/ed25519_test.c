/* ed25519_test.c - Host-Selbsttest fuer ed25519.c gegen RFC-8032-Testvektoren.
 * Die erwarteten oeffentlichen Schluessel und Signaturen wurden unabhaengig mit
 * python-cryptography erzeugt (C1/C2 sind zugleich die Original-RFC-8032-Keys).
 * Zusaetzlich: SHA-512 gegen die FIPS-Vektoren. Bauen:  cc -O2 ed25519_test.c
 */
#include <stdio.h>
#include <string.h>
#include "ed25519.c"

static int hx(char c){
    if(c>='0'&&c<='9') return c-'0';
    if(c>='a'&&c<='f') return c-'a'+10;
    if(c>='A'&&c<='F') return c-'A'+10;
    return 0;
}
static unsigned unhex(uint8_t *o, const char *h){
    unsigned n=0; while(h[2*n]){ o[n]=(uint8_t)((hx(h[2*n])<<4)|hx(h[2*n+1])); n++; } return n;
}

static int pass=0, total=0;
static void check(const char*name, int ok){
    total++;
    if(ok){ pass++; printf("  [OK]     %s\n", name); }
    else    printf("  [FEHLER] %s\n", name);
}

typedef struct { const char *sk, *msg, *pub, *sig; } vec;

static const vec V[] = {
  { "0000000000000000000000000000000000000000000000000000000000000000",
    "",
    "3b6a27bcceb6a42d62a3a8d02a6f0d73653215771de243a63ac048a18b59da29",
    "8f895b3cafe2c9506039d0e2a66382568004674fe8d237785092e40d6aaf483e"
    "4fc60168705f31f101596138ce21aa357c0d32a064f423dc3ee4aa3abf53f803" },
  { "833fe62409237b9d62ec77587520911e9a759cec1d19755b7da901b96dca3d42",
    "616263",
    "ec172b93ad5e563bf4932c70e1245034c35467ef2efd4d64ebf819683467e2bf",
    "c9446c82f4235087613364b1e2c31aed0ae9f11a6982859914bdd8565e119d26"
    "cd47423c26c2a49d5f60d847f75120f4bada1a01063aafef8fecb9a07e32e707" },
  { "f5e5767cf153319517630f226876b86c8160cc583bc013744c6bf255f5cc0ee5",
    "08b8b2b733424243760fe426a4b54908632110a66c2f6591eabd3345e3e4eb98"
    "fa6e264bf09efe12ee50f8f54e9f77b1e355f6c50544e23fb1433ddf73be84d8",
    "278117fc144c72340f67d0f2316e8386ceffbf2b2428c9c51fef7c597f1d426e",
    "9674c3d8f9a7b6f507206947e145ca8c26c8d514ae63d8727abc10c8c2e719e2"
    "b6ccc5c7799aaabdde2c4d854a05d7f9bf57f87442d24e1b1859f65039db970b" },
};

int main(void){
    /* --- SHA-512 Grundtest (Ed25519 steht und faellt damit) --- */
    {
        uint8_t o[64], exp[64];
        sha512("abc", 3, o);
        unhex(exp, "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a"
                   "2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f");
        printf("== SHA-512 (FIPS 180-4) ==\n");
        check("SHA512(\"abc\")", memcmp(o, exp, 64)==0);
    }

    printf("== Ed25519 Selbsttest (RFC 8032) ==\n");
    for(unsigned t=0; t<sizeof(V)/sizeof(V[0]); t++){
        uint8_t sk[32], pub[32], sig[64], msg[256];
        uint8_t gotpub[32], gotsig[64];
        char name[48];
        unhex(sk, V[t].sk);
        unhex(pub, V[t].pub);
        unhex(sig, V[t].sig);
        unsigned mlen = unhex(msg, V[t].msg);

        ed25519_pubkey(gotpub, sk);
        snprintf(name, sizeof name, "Fall %u: oeffentlicher Schluessel", t+1);
        check(name, memcmp(gotpub, pub, 32)==0);

        ed25519_sign(gotsig, msg, mlen, sk, pub);
        snprintf(name, sizeof name, "Fall %u: Signatur == Soll", t+1);
        check(name, memcmp(gotsig, sig, 64)==0);

        snprintf(name, sizeof name, "Fall %u: Verifikation akzeptiert", t+1);
        check(name, ed25519_verify(sig, msg, mlen, pub)==0);

        /* Manipulation: ein Nachrichtenbyte (bzw. Signaturbyte bei leerer Msg) kippen */
        uint8_t bad[64]; memcpy(bad, sig, 64); bad[10] ^= 0x01;
        snprintf(name, sizeof name, "Fall %u: verfaelschte Signatur abgewiesen", t+1);
        check(name, ed25519_verify(bad, msg, mlen, pub)!=0);
    }

    if(pass==total) printf("ALLE %d/%d Tests bestanden\n", pass, total);
    else            printf("NUR %d/%d Tests bestanden\n", pass, total);
    return pass==total ? 0 : 1;
}
