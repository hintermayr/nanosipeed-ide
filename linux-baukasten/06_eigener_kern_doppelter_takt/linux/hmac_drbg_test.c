/* hmac_drbg_test.c - Host-Selbsttest fuer hmac_drbg.c (HMAC-DRBG mit SHA-256).
 *
 * Testfall 1 ist ein AUTORITATIVER Vektor: OpenSSLs "HMAC-DRBG-KDF"-Testwert fuer
 * SHA-256 (test/recipes/30-test_evp_data/evpkdf_hmac_drbg.txt), abgeleitet aus den
 * RFC-6979-Zwischenwerten und von OpenSSLs Testsuite gegengeprueft:
 *   entropy || nonce -> instantiate, dann 1 Block (32 Byte) generate.
 * Faelle 2+3 (Mehrblock bzw. Personalization+AdditionalInput) wurden mit einer
 * spec-treuen Python-Referenz erzeugt, die zuvor exakt Fall 1 reproduziert hat.
 * Bauen/laufen:  cc -O2 hmac_drbg_test.c && ./a.out
 */
#include <stdio.h>
#include <string.h>
#include "hmac_drbg.c"

static int hx(char c){
    if(c>='0'&&c<='9') return c-'0';
    if(c>='a'&&c<='f') return c-'a'+10;
    if(c>='A'&&c<='F') return c-'A'+10;
    return 0;
}
static unsigned unhex(u8 *o, const char *h){
    unsigned n=0; while(h[2*n]){ o[n]=(u8)((hx(h[2*n])<<4)|hx(h[2*n+1])); n++; } return n;
}

static int pass=0, total=0;
static void check(const char*name, int ok){
    total++;
    if(ok){ pass++; printf("  [OK]     %s\n", name); }
    else    printf("  [FEHLER] %s\n", name);
}

int main(void){
    u8 e[64], no[64], ps[64], a1[64], a2[64], out[128], exp[128];
    unsigned el, nl, pl;

    printf("== HMAC-DRBG Selbsttest (SHA-256, NIST SP 800-90A) ==\n");

    /* --- Fall 1: autoritativer OpenSSL/RFC-6979-Vektor (1 Block) --- */
    el = unhex(e,  "69c7548c21d0dfea6b9a51c9ead4e27c33d3b3f180316e5bcab92c933f0e4dbc");
    nl = unhex(no, "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08");
    {
        hmac_drbg d; drbg_init(&d, e, el, no, nl, 0, 0);
        drbg_generate(&d, out, 32, 0, 0);
        unhex(exp, "1d6ce6dda1c5d37307839cd03ab0a5cbb18e60d800937d67dfb4479aac8dead7");
        check("OpenSSL/RFC-6979-Vektor (SHA-256, 1 Block)", memcmp(out, exp, 32)==0);
    }

    /* --- Fall 2: zwei generate-Aufrufe zu je 128 Byte (Mehrblock-Schleife) --- */
    {
        hmac_drbg d; drbg_init(&d, e, el, no, nl, 0, 0);
        drbg_generate(&d, out, 128, 0, 0);
        unhex(exp, "1d6ce6dda1c5d37307839cd03ab0a5cbb18e60d800937d67dfb4479aac8dead7"
                   "a8bfa71a73fe7e3ae4cdd58cca7d3bfad872af257fd96226ceca968427645287"
                   "fd0e19d197ba6ca735fef086be32d68e435646e90454ca7026b8a00c2a42ca12"
                   "5f179c94beadeee2e0caecc9d7dccf930d17a7d3e9d678d893283655f828f183");
        check("Mehrblock 128 Byte (1. generate)", memcmp(out, exp, 128)==0);
        drbg_generate(&d, out, 128, 0, 0);
        unhex(exp, "5ae9a452244ea49480ea0431f472516bcdeb00cb851ab7f88ad1c204fd04df71"
                   "4a1f90884b6ef26d70c755808e6f39fd42042eb1984c74be509f9a2eb77dde0d"
                   "08e8f436083f431c38b27fddd0adf15618b28932d27aae7f9e838f86c237e38b"
                   "212aa6de6399e2150a1c52e46c331d6f649b8a311ee0a844d59382f9f5ceede3");
        check("Mehrblock 128 Byte (2. generate, Zustand fortgefuehrt)", memcmp(out, exp, 128)==0);
    }

    /* --- Fall 3: Personalization + AdditionalInput --- */
    el = unhex(e,  "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff");
    nl = unhex(no, "0123456789abcdef0123456789abcdef");
    pl = unhex(ps, "f0e0d0c0b0a090807060504030201000");
    unhex(a1, "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa");
    unhex(a2, "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb");
    {
        hmac_drbg d; drbg_init(&d, e, el, no, nl, ps, pl);
        drbg_generate(&d, out, 64, a1, 16);
        unhex(exp, "f569db7c19b9aba3bfd87c69e07c14fbded5a6b79c6aa9ca3e5afc5024a5f818"
                   "42977fbd4ed4cb353e922279081840acc07b220a49c11c59bea5a778b267d37a");
        check("Personalization + AdditionalInput (1. generate)", memcmp(out, exp, 64)==0);
        drbg_generate(&d, out, 64, a2, 16);
        unhex(exp, "f0ed192010efe17495f69249393179a4d2fc07307313e2aeaa7d18e5b8850064"
                   "a22eecbc46280d448bb4aa5bee421bcb6dcf12d412f5387eef5777eda5eb2aad");
        check("Personalization + AdditionalInput (2. generate)", memcmp(out, exp, 64)==0);
    }

    /* --- Fall 4: Reseed (neue Entropie mitten im Betrieb) --- */
    el = unhex(e,  "69c7548c21d0dfea6b9a51c9ead4e27c33d3b3f180316e5bcab92c933f0e4dbc");
    nl = unhex(no, "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08");
    {
        u8 re[64]; unsigned rl;
        hmac_drbg d; drbg_init(&d, e, el, no, nl, 0, 0);
        drbg_generate(&d, out, 32, 0, 0);
        rl = unhex(re, "fedcba98765432100123456789abcdeffedcba98765432100123456789abcdef");
        drbg_reseed(&d, re, rl, 0, 0);
        drbg_generate(&d, out, 64, 0, 0);
        unhex(exp, "ff7b46292b3131fb3eb55eb6187193418334e0720cf87c2eaff5d8bdb38421a5"
                   "fff54c18ebab5eae6289ed3e4bf609c5c08c02d5cb065cef48c88b8306050e82");
        check("Reseed + generate 64 Byte", memcmp(out, exp, 64)==0);
    }

    if(pass==total) printf("ALLE %d/%d Tests bestanden\n", pass, total);
    else            printf("NUR %d/%d Tests bestanden\n", pass, total);
    return pass==total ? 0 : 1;
}
