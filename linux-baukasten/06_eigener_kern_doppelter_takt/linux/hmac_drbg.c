/* hmac_drbg.c - HMAC-DRBG nach NIST SP 800-90A (mit SHA-256), reiner Eigencode.
 *
 * Deterministischer Zufallsbit-Generator: aus einem Entropie-Seed erzeugt er einen
 * praktisch unbegrenzten Strom nicht vorhersagbarer Bytes. SSH braucht ihn fuer die
 * privaten X25519-Skalare, Cookies und Nonces. DER SEED MUSS AUS ECHTER ENTROPIE
 * kommen (Hardware-Jitter/Ring-Oszillator am Board) - das ist die noch offene
 * Hardware-Seite; dieser Baustein ist der kryptografisch gepruefte Software-Teil.
 *
 * Freistehend (keine libc). Nutzt hmac_sha256() aus sha256.c.
 * Verifiziert gegen die offiziellen NIST-CAVP-Vektoren (siehe hmac_drbg_test.c).
 */
#ifndef HMAC_DRBG_C
#define HMAC_DRBG_C

#include "sha256.c"   /* liefert hmac_sha256(key,klen,msg,mlen,out[32]) + u8 */

typedef struct {
    u8 K[32];
    u8 V[32];
    unsigned reseed_counter;
} hmac_drbg;

/* HMAC(K, V || tag || p1 || p2) -> out. tag<0 bedeutet: Tag-Byte weglassen. */
static void drbg_hmac_cat(const u8 K[32], const u8 V[32], int tag,
                          const u8 *p1, unsigned l1, const u8 *p2, unsigned l2,
                          u8 out[32]){
    u8 buf[32 + 1 + 256];
    unsigned n = 0;
    for(unsigned i=0;i<32;i++) buf[n++] = V[i];
    if(tag >= 0) buf[n++] = (u8)tag;
    for(unsigned i=0;i<l1;i++) buf[n++] = p1[i];
    for(unsigned i=0;i<l2;i++) buf[n++] = p2[i];
    hmac_sha256(K, 32, buf, n, out);
}

/* Update-Funktion (SP 800-90A 10.1.2.2): verruehrt optionales Eingabematerial. */
static void drbg_update(hmac_drbg *d, const u8 *p1, unsigned l1, const u8 *p2, unsigned l2){
    u8 tmp[32];
    unsigned provided = l1 + l2;

    /* K = HMAC(K, V || 0x00 || provided_data) */
    drbg_hmac_cat(d->K, d->V, 0x00, p1, l1, p2, l2, tmp);
    for(int i=0;i<32;i++) d->K[i] = tmp[i];
    /* V = HMAC(K, V) */
    hmac_sha256(d->K, 32, d->V, 32, d->V);

    if(provided == 0) return;

    /* K = HMAC(K, V || 0x01 || provided_data) */
    drbg_hmac_cat(d->K, d->V, 0x01, p1, l1, p2, l2, tmp);
    for(int i=0;i<32;i++) d->K[i] = tmp[i];
    /* V = HMAC(K, V) */
    hmac_sha256(d->K, 32, d->V, 32, d->V);
}

/* Instanziieren (10.1.2.3): seed = entropy || nonce || personalization. */
static void drbg_init(hmac_drbg *d,
                      const u8 *entropy, unsigned elen,
                      const u8 *nonce,   unsigned nlen,
                      const u8 *perso,   unsigned plen){
    for(int i=0;i<32;i++){ d->K[i]=0x00; d->V[i]=0x01; }
    /* provided_data = entropy || nonce || perso; hier in zwei Haelften + ein Rest.
       Wir rufen update zweimal auf? Nein - update erwartet EIN Datenstueck. Daher
       bauen wir hier das Seed-Material explizit zusammen (max elen+nlen+plen). */
    u8 seed[256];
    unsigned n = 0;
    for(unsigned i=0;i<elen;i++) seed[n++]=entropy[i];
    for(unsigned i=0;i<nlen;i++) seed[n++]=nonce[i];
    for(unsigned i=0;i<plen;i++) seed[n++]=perso[i];
    drbg_update(d, seed, n, 0, 0);
    d->reseed_counter = 1;
}

/* Reseed (10.1.2.4): seed = entropy || additional_input. */
static void drbg_reseed(hmac_drbg *d,
                        const u8 *entropy, unsigned elen,
                        const u8 *addin,   unsigned alen){
    drbg_update(d, entropy, elen, addin, alen);
    d->reseed_counter = 1;
}

/* Generieren (10.1.2.5): out <- nbytes zufaellige Bytes. 0 = ok. */
static int drbg_generate(hmac_drbg *d, u8 *out, unsigned nbytes,
                         const u8 *addin, unsigned alen){
    if(d->reseed_counter > 10000) return -1;   /* Reseed faellig */
    if(alen) drbg_update(d, addin, alen, 0, 0);

    unsigned done = 0;
    while(done < nbytes){
        hmac_sha256(d->K, 32, d->V, 32, d->V);   /* V = HMAC(K, V) */
        unsigned take = nbytes - done;
        if(take > 32) take = 32;
        for(unsigned i=0;i<take;i++) out[done+i] = d->V[i];
        done += take;
    }
    drbg_update(d, addin, alen, 0, 0);
    d->reseed_counter++;
    return 0;
}

#endif /* HMAC_DRBG_C */
