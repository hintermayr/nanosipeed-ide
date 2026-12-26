/* sha256_test.c - Host-Selbsttest fuer sha256.c gegen NIST (FIPS 180-4) und
   RFC-4231-HMAC-Testvektoren. Bauen+laufen:
       cc -O2 -o sha256_test sha256_test.c && ./sha256_test
   Erwartet: "ALLE 5/5 Tests bestanden". */
#include "sha256.c"
#include <stdio.h>
#include <string.h>

static int check(const char*name, const u8*got, const char*hex){
    char buf[65];
    for(int i=0;i<32;i++) sprintf(buf+2*i,"%02x",got[i]);
    buf[64]=0;
    int ok = (strcmp(buf,hex)==0);
    printf("  [%s] %-28s %s\n", ok?"OK":"FEHLER", name, ok?"":buf);
    return ok;
}

int main(void){
    int pass=0, total=0;
    u8 d[32];

    /* --- SHA-256 (NIST) --- */
    sha256("",0,d); total++;
    pass += check("SHA256(\"\")", d,
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");

    sha256("abc",3,d); total++;
    pass += check("SHA256(\"abc\")", d,
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");

    const char*m2="abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq";
    sha256(m2,(unsigned)strlen(m2),d); total++;
    pass += check("SHA256(56-Byte-Meldung)", d,
        "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1");

    /* --- HMAC-SHA256 (RFC 4231) --- */
    { u8 key[20]; memset(key,0x0b,20); total++;
      hmac_sha256(key,20,(const u8*)"Hi There",8,d);
      pass += check("HMAC Testfall 1", d,
        "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"); }

    { const char*k="Jefe"; const char*msg="what do ya want for nothing?"; total++;
      hmac_sha256((const u8*)k,4,(const u8*)msg,(unsigned)strlen(msg),d);
      pass += check("HMAC Testfall 2", d,
        "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"); }

    printf(pass==total ? "ALLE %d/%d Tests bestanden\n" : "NUR %d/%d Tests bestanden\n", pass, total);
    return pass==total ? 0 : 1;
}
