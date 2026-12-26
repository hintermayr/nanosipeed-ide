/* curve25519_test.c - Host-Selbsttest fuer curve25519.c gegen die offiziellen
 * Testvektoren aus RFC 7748 (Abschnitt 5.2 Einzelvektoren + 6.1 Diffie-Hellman).
 * Bauen/laufen:  cc -O2 curve25519_test.c && ./a.out
 */
#include <stdio.h>
#include <string.h>
#include "curve25519.c"

static int hx(char c){
    if(c>='0'&&c<='9') return c-'0';
    if(c>='a'&&c<='f') return c-'a'+10;
    if(c>='A'&&c<='F') return c-'A'+10;
    return 0;
}
static void unhex(uint8_t out[32], const char *h){
    for(int i=0;i<32;i++) out[i] = (uint8_t)((hx(h[2*i])<<4) | hx(h[2*i+1]));
}

static int pass=0, total=0;
static void check(const char*name, int ok){
    total++;
    if(ok){ pass++; printf("  [OK]     %s\n", name); }
    else    printf("  [FEHLER] %s\n", name);
}

int main(void){
    uint8_t scalar[32], u[32], exp[32], got[32];

    printf("== X25519 Selbsttest (RFC 7748) ==\n");

    /* --- 5.2 Vektor 1 --- */
    unhex(scalar, "a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4");
    unhex(u,      "e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c");
    unhex(exp,    "c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552");
    x25519(got, scalar, u);
    check("5.2 Vektor 1", memcmp(got, exp, 32)==0);

    /* --- 5.2 Vektor 2 --- */
    unhex(scalar, "4b66e9d4d1b4673c5ad22691957d6af5c11b6421e0ea01d42ca4169e7918ba0d");
    unhex(u,      "e5210f12786811d3f4b7959d0538ae2c31dbe7106fc03c3efc4cd549c715a493");
    unhex(exp,    "95cbde9476e8907d7aade45cb4b873f88b595a68799fa152e6f8f7647aac7957");
    x25519(got, scalar, u);
    check("5.2 Vektor 2", memcmp(got, exp, 32)==0);

    /* --- 6.1 Diffie-Hellman --- */
    uint8_t a_priv[32], a_pub[32], b_priv[32], b_pub[32], shared_exp[32];
    uint8_t ss_a[32], ss_b[32], a_pub_exp[32], b_pub_exp[32];
    unhex(a_priv,     "77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a");
    unhex(a_pub_exp,  "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a");
    unhex(b_priv,     "5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb");
    unhex(b_pub_exp,  "de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f");
    unhex(shared_exp, "4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742");

    x25519_base(a_pub, a_priv);
    check("6.1 oeffentl. Schluessel A", memcmp(a_pub, a_pub_exp, 32)==0);
    x25519_base(b_pub, b_priv);
    check("6.1 oeffentl. Schluessel B", memcmp(b_pub, b_pub_exp, 32)==0);

    x25519(ss_a, a_priv, b_pub);   /* A rechnet mit B's oeffentl. Schluessel */
    x25519(ss_b, b_priv, a_pub);   /* B rechnet mit A's oeffentl. Schluessel */
    check("6.1 gemeinsames Geheimnis A==B", memcmp(ss_a, ss_b, 32)==0);
    check("6.1 gemeinsames Geheimnis == Soll", memcmp(ss_a, shared_exp, 32)==0);

    if(pass==total) printf("ALLE %d/%d Tests bestanden\n", pass, total);
    else            printf("NUR %d/%d Tests bestanden\n", pass, total);
    return pass==total ? 0 : 1;
}
