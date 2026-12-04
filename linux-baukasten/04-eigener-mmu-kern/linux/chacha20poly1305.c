/* chacha20poly1305.c - die Record-Layer-Chiffre fuer SSH: ChaCha20 (RFC 8439) als
 * Stromchiffre + Poly1305 (RFC 8439) als Einmal-MAC, zusammengesetzt zum AEAD
 * (ChaCha20-Poly1305, RFC 8439 Abschnitt 2.8). Freistehend, nur Integer-Arithmetik.
 *
 * ChaCha20 ist reines ARX (add / rotate / xor) - kein Multiplizierer noetig, laeuft
 * also auch auf dem reinen RV32I-Kern. Poly1305 nutzt 64-Bit-Multiplikationen (auf
 * rv32i via libgcc-__muldi3). Host-verifiziert gegen die RFC-8439-Testvektoren.
 *
 * Teil der SSH-Krypto-Grundlage neben sha256.c (SHA-256 + HMAC). Siehe Band 3,
 * Kapitel SSHK.
 */
#ifndef CHACHA20POLY1305_C
#define CHACHA20POLY1305_C
#include <stdint.h>

/* ---------- kleine Byte-Helfer (little-endian) ---------- */
static uint32_t cc_ld32(const uint8_t *p){
    return (uint32_t)p[0] | ((uint32_t)p[1]<<8) | ((uint32_t)p[2]<<16) | ((uint32_t)p[3]<<24);
}
static void cc_st32(uint8_t *p, uint32_t v){
    p[0]=(uint8_t)v; p[1]=(uint8_t)(v>>8); p[2]=(uint8_t)(v>>16); p[3]=(uint8_t)(v>>24);
}
static uint32_t cc_rotl(uint32_t x, int n){ return (x<<n) | (x>>(32-n)); }

/* ---------- ChaCha20 (RFC 8439 Abschnitt 2.3) ---------- */
#define CC_QR(a,b,c,d) do {                 \
    a+=b; d^=a; d=cc_rotl(d,16);            \
    c+=d; b^=c; b=cc_rotl(b,12);            \
    a+=b; d^=a; d=cc_rotl(d,8);             \
    c+=d; b^=c; b=cc_rotl(b,7);             \
} while(0)

static void chacha20_block(const uint8_t key[32], uint32_t counter,
                           const uint8_t nonce[12], uint8_t out[64]){
    uint32_t s[16], x[16]; int i;
    s[0]=0x61707865u; s[1]=0x3320646eu; s[2]=0x79622d32u; s[3]=0x6b206574u; /* "expand 32-byte k" */
    for(i=0;i<8;i++) s[4+i]=cc_ld32(key+4*i);
    s[12]=counter;
    for(i=0;i<3;i++) s[13+i]=cc_ld32(nonce+4*i);
    for(i=0;i<16;i++) x[i]=s[i];
    for(i=0;i<10;i++){                        /* 20 Runden = 10 Doppelrunden */
        CC_QR(x[0],x[4],x[8], x[12]);
        CC_QR(x[1],x[5],x[9], x[13]);
        CC_QR(x[2],x[6],x[10],x[14]);
        CC_QR(x[3],x[7],x[11],x[15]);
        CC_QR(x[0],x[5],x[10],x[15]);
        CC_QR(x[1],x[6],x[11],x[12]);
        CC_QR(x[2],x[7],x[8], x[13]);
        CC_QR(x[3],x[4],x[9], x[14]);
    }
    for(i=0;i<16;i++) cc_st32(out+4*i, x[i]+s[i]);
}

/* Ver-/Entschluesseln: XOR mit dem Keystream ab Blockzaehler 'counter'. */
static void chacha20_xor(const uint8_t key[32], uint32_t counter, const uint8_t nonce[12],
                         const uint8_t *in, uint8_t *out, uint32_t len){
    uint8_t ks[64]; uint32_t off=0;
    while(len){
        uint32_t i, n = (len<64u)?len:64u;
        chacha20_block(key, counter, nonce, ks);
        for(i=0;i<n;i++) out[off+i] = in[off+i] ^ ks[i];
        off+=n; len-=n; counter++;
    }
}

/* ---------- Poly1305 (RFC 8439 Abschnitt 2.5), inkrementell ---------- */
/* 130-Bit-Akkumulator in 5 Gliedern zu 26 Bit; Reduktion mod 2^130-5. */
typedef struct {
    uint32_t r0,r1,r2,r3,r4;        /* geklammertes r */
    uint32_t s1,s2,s3,s4;           /* r1..r4 * 5 (fuer die Reduktion) */
    uint32_t h0,h1,h2,h3,h4;        /* Akkumulator */
    uint8_t  pad[16];               /* der "s"-Teil des Schluessels */
    uint8_t  buf[16]; uint32_t buflen;
} poly1305_ctx;

static void poly1305_init(poly1305_ctx *c, const uint8_t key[32]){
    uint32_t t0=cc_ld32(key+0), t1=cc_ld32(key+4), t2=cc_ld32(key+8), t3=cc_ld32(key+12);
    c->r0 =   t0                      & 0x3ffffffu;
    c->r1 = ((t0>>26)|(t1<<6))        & 0x3ffff03u;
    c->r2 = ((t1>>20)|(t2<<12))       & 0x3ffc0ffu;
    c->r3 = ((t2>>14)|(t3<<18))       & 0x3f03fffu;
    c->r4 = ((t3>>8))                 & 0x00fffffu;
    c->s1 = c->r1*5u; c->s2 = c->r2*5u; c->s3 = c->r3*5u; c->s4 = c->r4*5u;
    c->h0=c->h1=c->h2=c->h3=c->h4=0;
    { int i; for(i=0;i<16;i++) c->pad[i]=key[16+i]; }
    c->buflen=0;
}

/* nblocks volle 16-Byte-Bloecke verarbeiten; hibit = 2^128-Bit (0 nur im letzten
 * partiellen Block, der ueber poly1305_finish mit 0x01 abgeschlossen wird). */
static void poly1305_blocks(poly1305_ctx *c, const uint8_t *m, uint32_t nblocks, uint32_t hibit){
    uint32_t h0=c->h0,h1=c->h1,h2=c->h2,h3=c->h3,h4=c->h4;
    while(nblocks--){
        uint32_t b0=cc_ld32(m+0), b1=cc_ld32(m+4), b2=cc_ld32(m+8), b3=cc_ld32(m+12);
        h0 += ( b0                 ) & 0x3ffffffu;
        h1 += ((b0>>26)|(b1<<6)    ) & 0x3ffffffu;
        h2 += ((b1>>20)|(b2<<12)   ) & 0x3ffffffu;
        h3 += ((b2>>14)|(b3<<18)   ) & 0x3ffffffu;
        h4 += ((b3>>8)             ) | hibit;
        {
            uint64_t d0 = (uint64_t)h0*c->r0 + (uint64_t)h1*c->s4 + (uint64_t)h2*c->s3 + (uint64_t)h3*c->s2 + (uint64_t)h4*c->s1;
            uint64_t d1 = (uint64_t)h0*c->r1 + (uint64_t)h1*c->r0 + (uint64_t)h2*c->s4 + (uint64_t)h3*c->s3 + (uint64_t)h4*c->s2;
            uint64_t d2 = (uint64_t)h0*c->r2 + (uint64_t)h1*c->r1 + (uint64_t)h2*c->r0 + (uint64_t)h3*c->s4 + (uint64_t)h4*c->s3;
            uint64_t d3 = (uint64_t)h0*c->r3 + (uint64_t)h1*c->r2 + (uint64_t)h2*c->r1 + (uint64_t)h3*c->r0 + (uint64_t)h4*c->s4;
            uint64_t d4 = (uint64_t)h0*c->r4 + (uint64_t)h1*c->r3 + (uint64_t)h2*c->r2 + (uint64_t)h3*c->r1 + (uint64_t)h4*c->r0;
            uint64_t cc;
            cc = d0>>26; h0=(uint32_t)d0 & 0x3ffffffu; d1+=cc;
            cc = d1>>26; h1=(uint32_t)d1 & 0x3ffffffu; d2+=cc;
            cc = d2>>26; h2=(uint32_t)d2 & 0x3ffffffu; d3+=cc;
            cc = d3>>26; h3=(uint32_t)d3 & 0x3ffffffu; d4+=cc;
            cc = d4>>26; h4=(uint32_t)d4 & 0x3ffffffu; h0 += (uint32_t)cc*5u;
            cc = h0>>26; h0 &= 0x3ffffffu; h1 += (uint32_t)cc;
        }
        m += 16;
    }
    c->h0=h0; c->h1=h1; c->h2=h2; c->h3=h3; c->h4=h4;
}

static void poly1305_update(poly1305_ctx *c, const uint8_t *m, uint32_t len){
    if(c->buflen){                           /* erst den Puffer auffuellen */
        uint32_t i, want = 16 - c->buflen;
        if(want>len) want=len;
        for(i=0;i<want;i++) c->buf[c->buflen+i]=m[i];
        c->buflen+=want; m+=want; len-=want;
        if(c->buflen==16){ poly1305_blocks(c, c->buf, 1, (1u<<24)); c->buflen=0; }
    }
    if(len>=16){
        uint32_t nb = len>>4;
        poly1305_blocks(c, m, nb, (1u<<24));
        m += nb<<4; len -= nb<<4;
    }
    if(len){ uint32_t i; for(i=0;i<len;i++) c->buf[i]=m[i]; c->buflen=len; }
}

static void poly1305_finish(poly1305_ctx *c, uint8_t tag[16]){
    uint32_t h0,h1,h2,h3,h4, g0,g1,g2,g3,g4, mask, cc; uint32_t h32[4]; uint64_t f;
    if(c->buflen){                           /* letzter partieller Block: 0x01 anhaengen, kein hibit */
        uint32_t i; c->buf[c->buflen]=1;
        for(i=c->buflen+1;i<16;i++) c->buf[i]=0;
        poly1305_blocks(c, c->buf, 1, 0u);
    }
    h0=c->h0; h1=c->h1; h2=c->h2; h3=c->h3; h4=c->h4;
    cc=h1>>26; h1&=0x3ffffffu; h2+=cc;        /* restliche Uebertraege */
    cc=h2>>26; h2&=0x3ffffffu; h3+=cc;
    cc=h3>>26; h3&=0x3ffffffu; h4+=cc;
    cc=h4>>26; h4&=0x3ffffffu; h0+=cc*5u;
    cc=h0>>26; h0&=0x3ffffffu; h1+=cc;
    /* g = h + 5 (prueft h >= p = 2^130-5) */
    g0=h0+5u;      cc=g0>>26; g0&=0x3ffffffu;
    g1=h1+cc;      cc=g1>>26; g1&=0x3ffffffu;
    g2=h2+cc;      cc=g2>>26; g2&=0x3ffffffu;
    g3=h3+cc;      cc=g3>>26; g3&=0x3ffffffu;
    g4=h4+cc-(1u<<26);
    mask=(g4>>31)-1u;                         /* h>=p -> mask=0xffffffff (nimm g), sonst 0 (nimm h) */
    g0&=mask; g1&=mask; g2&=mask; g3&=mask; g4&=mask;
    mask=~mask;
    h0=(h0&mask)|g0; h1=(h1&mask)|g1; h2=(h2&mask)|g2; h3=(h3&mask)|g3; h4=(h4&mask)|g4;
    /* 5x26-Bit-Glieder -> 4x32-Bit-Woerter (mod 2^128) */
    h32[0]=  h0        | (h1<<26);
    h32[1]= (h1>>6)    | (h2<<20);
    h32[2]= (h2>>12)   | (h3<<14);
    h32[3]= (h3>>18)   | (h4<<8);
    /* tag = (h + s) mod 2^128 */
    f = (uint64_t)h32[0] + cc_ld32(c->pad+0);  cc_st32(tag+0,(uint32_t)f);
    f = (uint64_t)h32[1] + cc_ld32(c->pad+4)  + (f>>32); cc_st32(tag+4,(uint32_t)f);
    f = (uint64_t)h32[2] + cc_ld32(c->pad+8)  + (f>>32); cc_st32(tag+8,(uint32_t)f);
    f = (uint64_t)h32[3] + cc_ld32(c->pad+12) + (f>>32); cc_st32(tag+12,(uint32_t)f);
}

static void poly1305_mac(uint8_t tag[16], const uint8_t *msg, uint32_t len, const uint8_t key[32]){
    poly1305_ctx c; poly1305_init(&c, key); poly1305_update(&c, msg, len); poly1305_finish(&c, tag);
}

/* ---------- ChaCha20-Poly1305 AEAD (RFC 8439 Abschnitt 2.8) ---------- */
static void poly1305_le64(poly1305_ctx *c, uint64_t v){
    uint8_t b[8]; int i; for(i=0;i<8;i++){ b[i]=(uint8_t)v; v>>=8; } poly1305_update(c,b,8);
}
static void poly1305_pad16(poly1305_ctx *c, uint32_t len){
    static const uint8_t z[16]={0}; uint32_t r=len&15u; if(r) poly1305_update(c,z,16-r);
}

/* MAC-Eingabe = AAD || pad16 || Ciphertext || pad16 || le64(aadlen) || le64(ctlen). */
static void aead_tag(const uint8_t polykey[32], const uint8_t *aad, uint32_t aadlen,
                     const uint8_t *ct, uint32_t ctlen, uint8_t tag[16]){
    poly1305_ctx c; poly1305_init(&c, polykey);
    poly1305_update(&c, aad, aadlen); poly1305_pad16(&c, aadlen);
    poly1305_update(&c, ct,  ctlen);  poly1305_pad16(&c, ctlen);
    poly1305_le64(&c, aadlen); poly1305_le64(&c, ctlen);
    poly1305_finish(&c, tag);
}

static void chacha20poly1305_encrypt(const uint8_t key[32], const uint8_t nonce[12],
                                     const uint8_t *aad, uint32_t aadlen,
                                     const uint8_t *pt, uint32_t ptlen,
                                     uint8_t *ct, uint8_t tag[16]){
    uint8_t polyblock[64], polykey[32]; int i;
    chacha20_block(key, 0, nonce, polyblock);          /* Poly1305-Schluessel aus Block 0 */
    for(i=0;i<32;i++) polykey[i]=polyblock[i];
    chacha20_xor(key, 1, nonce, pt, ct, ptlen);        /* Nutzdaten ab Zaehler 1 */
    aead_tag(polykey, aad, aadlen, ct, ptlen, tag);
}

/* Entschluesseln + Tag pruefen. Rueckgabe 0 = ok (pt gefuellt), -1 = Tag falsch. */
static int chacha20poly1305_decrypt(const uint8_t key[32], const uint8_t nonce[12],
                                    const uint8_t *aad, uint32_t aadlen,
                                    const uint8_t *ct, uint32_t ctlen,
                                    const uint8_t tag[16], uint8_t *pt){
    uint8_t polyblock[64], polykey[32], want[16]; int i; uint32_t diff=0;
    chacha20_block(key, 0, nonce, polyblock);
    for(i=0;i<32;i++) polykey[i]=polyblock[i];
    aead_tag(polykey, aad, aadlen, ct, ctlen, want);
    for(i=0;i<16;i++) diff |= (uint32_t)(want[i]^tag[i]);   /* konstante Zeit */
    if(diff) return -1;
    chacha20_xor(key, 1, nonce, ct, pt, ctlen);
    return 0;
}

#endif /* CHACHA20POLY1305_C */
