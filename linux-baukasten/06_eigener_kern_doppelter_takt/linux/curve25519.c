/* curve25519.c - X25519-Schluesselaustausch (RFC 7748), reiner Eigencode.
 *
 * Freistehend (keine libc), fuer Host-Test wie auch den RV32-Kern geeignet.
 * Feldarithmetik modulo p = 2^255 - 19 als 8x32-Bit-Schulbuch (little-endian),
 * Skalarmultiplikation ueber die Montgomery-Leiter mit konstantzeitigem Tausch.
 *
 * Bewusst einfach gehalten (256-Bit-Glieder + 38-Faltung) statt der schnelleren
 * 10-Glieder-Radix-2^25.5-Darstellung: leichter nachvollziehbar und hier (ein
 * Schluesselaustausch pro Sitzung) schnell genug. Die Multiplikation braucht
 * 64-Bit-Produkte -> auf rv32i via libgcc (__muldi3), genau wie Poly1305.
 *
 * Verifiziert gegen die Testvektoren aus RFC 7748 (siehe curve25519_test.c).
 */
#ifndef CURVE25519_C
#define CURVE25519_C

#include <stdint.h>

/* Ein Feldelement: 8 Woerter zu 32 Bit, Wert < 2^256, LE (fe[0] niederwertig). */
typedef uint32_t fe[8];

/* p = 2^255 - 19 */
static const uint32_t cc_P[8] = {
    0xFFFFFFEDu, 0xFFFFFFFFu, 0xFFFFFFFFu, 0xFFFFFFFFu,
    0xFFFFFFFFu, 0xFFFFFFFFu, 0xFFFFFFFFu, 0x7FFFFFFFu
};
/* 2p = 2^256 - 38 */
static const uint32_t cc_2P[8] = {
    0xFFFFFFDAu, 0xFFFFFFFFu, 0xFFFFFFFFu, 0xFFFFFFFFu,
    0xFFFFFFFFu, 0xFFFFFFFFu, 0xFFFFFFFFu, 0xFFFFFFFFu
};

static void fe_copy(fe r, const fe a){ for(int i=0;i<8;i++) r[i]=a[i]; }
static void fe_set(fe r, uint32_t v){ r[0]=v; for(int i=1;i<8;i++) r[i]=0; }

/* Faltet einen Ueberlauf jenseits 2^256 zurueck: 2^256 == 38 (mod p). */
static void cc_reduce_carry(uint32_t r[8], uint64_t carry){
    while(carry){
        uint64_t t = carry * 38u;
        carry = 0;
        for(int i=0;i<8;i++){ t += r[i]; r[i]=(uint32_t)t; t >>= 32; }
        carry = t;
    }
}

/* Bringt r (< 2^256) in die kanonische Form [0, p). */
static void fe_freeze(fe r){
    /* Zweimal den Teil >= 2^255 falten: 2^255 == 19 (mod p). */
    for(int iter=0; iter<2; iter++){
        uint32_t top = r[7] >> 31;
        r[7] &= 0x7FFFFFFFu;
        uint64_t c = (uint64_t)top * 19u;
        for(int i=0;i<8;i++){ c += r[i]; r[i]=(uint32_t)c; c >>= 32; }
    }
    /* Bedingt p abziehen (r liegt jetzt in [0, 2^255), also < ~1.00001*p). */
    uint32_t t[8];
    int64_t b = 0;
    for(int i=0;i<8;i++){ b += (int64_t)r[i] - cc_P[i]; t[i]=(uint32_t)b; b >>= 32; }
    uint32_t mask = (b == 0) ? 0xFFFFFFFFu : 0u;   /* b==0 -> r>=p -> ergebnis t */
    for(int i=0;i<8;i++) r[i] = (r[i] & ~mask) | (t[i] & mask);
}

/* r = a + b (mod p); Eingaben < p. */
static void fe_add(fe r, const fe a, const fe b){
    uint64_t c = 0;
    for(int i=0;i<8;i++){ c += (uint64_t)a[i] + b[i]; r[i]=(uint32_t)c; c >>= 32; }
    cc_reduce_carry(r, c);
    fe_freeze(r);
}

/* r = a - b (mod p); Eingaben < p. Rechnet a + 2p - b, bleibt stets >= 0. */
static void fe_sub(fe r, const fe a, const fe b){
    int64_t c = 0;
    for(int i=0;i<8;i++){
        c += (int64_t)a[i] + cc_2P[i] - b[i];
        r[i] = (uint32_t)c;
        c >>= 32;                 /* arithmetische Verschiebung -> Borgen korrekt */
    }
    cc_reduce_carry(r, (uint64_t)c);
    fe_freeze(r);
}

/* r = a * b (mod p). */
static void fe_mul(fe r, const fe a, const fe b){
    uint32_t t[16];
    for(int i=0;i<16;i++) t[i]=0;
    for(int i=0;i<8;i++){
        uint64_t carry = 0;
        for(int j=0;j<8;j++){
            uint64_t x = (uint64_t)a[i]*b[j] + t[i+j] + carry;  /* <= 2^64-1 */
            t[i+j] = (uint32_t)x;
            carry = x >> 32;
        }
        int k = i + 8;
        while(carry){ uint64_t x = (uint64_t)t[k] + carry; t[k]=(uint32_t)x; carry = x>>32; k++; }
    }
    uint32_t rr[8];
    uint64_t c = 0;
    for(int i=0;i<8;i++){
        c += (uint64_t)t[i] + (uint64_t)38u * t[i+8];
        rr[i] = (uint32_t)c;
        c >>= 32;
    }
    cc_reduce_carry(rr, c);
    for(int i=0;i<8;i++) r[i]=rr[i];
    fe_freeze(r);
}

static void fe_sq(fe r, const fe a){ fe_mul(r, a, a); }

/* r = a * k (mod p), k klein (< 2^24). */
static void fe_mul_small(fe r, const fe a, uint32_t k){
    uint64_t c = 0;
    for(int i=0;i<8;i++){ c += (uint64_t)a[i]*k; r[i]=(uint32_t)c; c >>= 32; }
    cc_reduce_carry(r, c);
    fe_freeze(r);
}

/* Konstantzeitiger Tausch von a und b, falls swap==1. */
static void fe_cswap(uint32_t swap, fe a, fe b){
    uint32_t mask = 0u - (swap & 1u);
    for(int i=0;i<8;i++){
        uint32_t t = mask & (a[i]^b[i]);
        a[i] ^= t; b[i] ^= t;
    }
}

/* 32 Bytes LE -> Feldelement; Bit 255 wird (wie in X25519 vorgeschrieben) geloescht. */
static void fe_frombytes(fe r, const uint8_t s[32]){
    for(int i=0;i<8;i++){
        r[i] = (uint32_t)s[4*i] | ((uint32_t)s[4*i+1]<<8)
             | ((uint32_t)s[4*i+2]<<16) | ((uint32_t)s[4*i+3]<<24);
    }
    r[7] &= 0x7FFFFFFFu;
    fe_freeze(r);
}

/* Feldelement -> 32 Bytes LE (kanonisch). */
static void fe_tobytes(uint8_t s[32], const fe a){
    fe t; fe_copy(t, a); fe_freeze(t);
    for(int i=0;i<8;i++){
        s[4*i]   = (uint8_t)(t[i]);
        s[4*i+1] = (uint8_t)(t[i]>>8);
        s[4*i+2] = (uint8_t)(t[i]>>16);
        s[4*i+3] = (uint8_t)(t[i]>>24);
    }
}

/* out = z^(p-2) = z^(-1) (mod p), Additionskette (254 S + 11 M). */
static void fe_invert(fe out, const fe z){
    fe t0,t1,t2,t3; int i;
    fe_sq(t0,z);                              /* z^2        */
    fe_sq(t1,t0); fe_sq(t1,t1);               /* z^8        */
    fe_mul(t1,z,t1);                          /* z^9        */
    fe_mul(t0,t0,t1);                         /* z^11       */
    fe_sq(t2,t0);                             /* z^22       */
    fe_mul(t1,t1,t2);                         /* 2^5 - 1    */
    fe_sq(t2,t1); for(i=1;i<5;i++) fe_sq(t2,t2);
    fe_mul(t1,t2,t1);                         /* 2^10 - 1   */
    fe_sq(t2,t1); for(i=1;i<10;i++) fe_sq(t2,t2);
    fe_mul(t2,t2,t1);                         /* 2^20 - 1   */
    fe_sq(t3,t2); for(i=1;i<20;i++) fe_sq(t3,t3);
    fe_mul(t2,t3,t2);                         /* 2^40 - 1   */
    fe_sq(t2,t2); for(i=1;i<10;i++) fe_sq(t2,t2);
    fe_mul(t1,t2,t1);                         /* 2^50 - 1   */
    fe_sq(t2,t1); for(i=1;i<50;i++) fe_sq(t2,t2);
    fe_mul(t2,t2,t1);                         /* 2^100 - 1  */
    fe_sq(t3,t2); for(i=1;i<100;i++) fe_sq(t3,t3);
    fe_mul(t2,t3,t2);                         /* 2^200 - 1  */
    fe_sq(t2,t2); for(i=1;i<50;i++) fe_sq(t2,t2);
    fe_mul(t1,t2,t1);                         /* 2^250 - 1  */
    fe_sq(t1,t1); for(i=1;i<5;i++) fe_sq(t1,t1);
    fe_mul(out,t1,t0);                        /* 2^255 - 21 = p-2 */
}

/* X25519: out = scalar * point (RFC 7748). Rueckgabe 0. */
int x25519(uint8_t out[32], const uint8_t scalar[32], const uint8_t point[32]){
    uint8_t e[32];
    for(int i=0;i<32;i++) e[i]=scalar[i];
    e[0]  &= 248;          /* Clamping */
    e[31] &= 127;
    e[31] |= 64;

    fe x1, x2, z2, x3, z3;
    fe_frombytes(x1, point);
    fe_set(x2, 1); fe_set(z2, 0);
    fe_copy(x3, x1); fe_set(z3, 1);

    uint32_t swap = 0;
    for(int pos=254; pos>=0; pos--){
        uint32_t bit = (e[pos>>3] >> (pos & 7)) & 1u;
        swap ^= bit;
        fe_cswap(swap, x2, x3);
        fe_cswap(swap, z2, z3);
        swap = bit;

        fe a,aa,b,bb,ee,c,d,da,cb,t;
        fe_add(a,  x2, z2);
        fe_sq (aa, a);
        fe_sub(b,  x2, z2);
        fe_sq (bb, b);
        fe_sub(ee, aa, bb);
        fe_add(c,  x3, z3);
        fe_sub(d,  x3, z3);
        fe_mul(da, d, a);
        fe_mul(cb, c, b);
        fe_add(t,  da, cb); fe_sq(x3, t);
        fe_sub(t,  da, cb); fe_sq(t, t); fe_mul(z3, x1, t);
        fe_mul(x2, aa, bb);
        fe_mul_small(t, ee, 121665u);
        fe_add(t,  aa, t);
        fe_mul(z2, ee, t);
    }
    fe_cswap(swap, x2, x3);
    fe_cswap(swap, z2, z3);

    fe zinv, res;
    fe_invert(zinv, z2);
    fe_mul(res, x2, zinv);
    fe_tobytes(out, res);
    return 0;
}

/* Erzeugt den oeffentlichen Schluessel aus einem privaten (Basispunkt u=9). */
int x25519_base(uint8_t out[32], const uint8_t scalar[32]){
    static const uint8_t nine[32] = { 9 };
    return x25519(out, scalar, nine);
}

#endif /* CURVE25519_C */
