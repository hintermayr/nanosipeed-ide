/* ed25519.c - Ed25519-Signaturen (RFC 8032), reiner Eigencode.
 *
 * SSH nutzt ssh-ed25519 fuer Host- und Nutzerschluessel. Baut auf der schon
 * vorhandenen GF(2^255-19)-Feldarithmetik (curve25519.c) auf, dazu SHA-512
 * (sha512.c) und die Gruppenarithmetik der verdrehten Edwards-Kurve.
 *
 * Freistehend (keine libc). Punkte in erweiterten Koordinaten (X,Y,Z,T), die
 * Additionsformel ist vollstaendig (a=-1 Quadrat, d Nichtquadrat -> keine
 * Ausnahmen). Skalarmultiplikation als double-and-add mit bedingtem fe_cmov,
 * damit der Zweig nicht vom geheimen Bit abhaengt.
 *
 * Verifiziert gegen RFC-8032-Testvektoren (siehe ed25519_test.c).
 */
#ifndef ED25519_C
#define ED25519_C

#include "curve25519.c"   /* fe + fe_add/sub/mul/sq/mul_small/invert/frombytes/tobytes/cswap */
#include "sha512.c"       /* sha512() */

/* ---- zusaetzliche Feld-Hilfen ---- */
static void fe_neg(fe r, const fe a){ fe z; fe_set(z,0); fe_sub(r,z,a); }
static void fe_cmov(fe r, const fe a, uint32_t b){
    uint32_t mask = 0u - (b & 1u);
    for(int i=0;i<8;i++) r[i] = (r[i] & ~mask) | (a[i] & mask);
}
static int fe_iszero(const fe a){
    fe t; fe_copy(t,a); fe_freeze(t);
    uint32_t v=0; for(int i=0;i<8;i++) v|=t[i];
    return v==0;
}
static int fe_isnegative(const fe a){
    fe t; fe_copy(t,a); fe_freeze(t);
    return (int)(t[0] & 1u);
}
/* out = z ^ ((p-5)/8) = z ^ (2^252 - 3); fuer die Wurzel bei der Dekompression. */
static const uint8_t ED_EXP_P58[32] = {
    0xFD,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,
    0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0x0F
};
static void fe_pow_p58(fe out, const fe z){
    fe r; fe_set(r,1);
    for(int i=255;i>=0;i--){
        fe_sq(r,r);
        if((ED_EXP_P58[i>>3]>>(i&7)) & 1u) fe_mul(r,r,z);
    }
    fe_copy(out,r);
}

/* Konstanten der Kurve (uint32 LE, vorab berechnet aus p=2^255-19). */
static const fe ED_D     = {0x135978a3u,0x75eb4dcau,0x4141d8abu,0x00700a4du,0x7779e898u,0x8cc74079u,0x2b6ffe73u,0x52036ceeu};
static const fe ED_D2    = {0x26b2f159u,0xebd69b94u,0x8283b156u,0x00e0149au,0xeef3d130u,0x198e80f2u,0x56dffce7u,0x2406d9dcu};
static const fe ED_SQRTM1= {0x4a0ea0b0u,0xc4ee1b27u,0xad2fe478u,0x2f431806u,0x3dfbd7a7u,0x2b4d0099u,0x4fc1df0bu,0x2b832480u};

/* ---- Gruppenelement in erweiterten Koordinaten ---- */
typedef struct { fe X,Y,Z,T; } ge;

static void ge_identity(ge *r){ fe_set(r->X,0); fe_set(r->Y,1); fe_set(r->Z,1); fe_set(r->T,0); }
static void ge_copy(ge *r, const ge *a){ fe_copy(r->X,a->X); fe_copy(r->Y,a->Y); fe_copy(r->Z,a->Z); fe_copy(r->T,a->T); }
static void ge_cmov(ge *r, const ge *a, uint32_t b){
    fe_cmov(r->X,a->X,b); fe_cmov(r->Y,a->Y,b); fe_cmov(r->Z,a->Z,b); fe_cmov(r->T,a->T,b);
}

/* Vollstaendige Addition (Hisil-Wong-Carter-Dawson, a=-1). r darf auf p/q zeigen. */
static void ge_add(ge *r, const ge *p, const ge *q){
    fe A,B,C,D,E,F,G,H,t;
    fe_sub(t, p->Y, p->X); fe_sub(A, q->Y, q->X); fe_mul(A, t, A);   /* A=(Y1-X1)(Y2-X2) */
    fe_add(t, p->Y, p->X); fe_add(B, q->Y, q->X); fe_mul(B, t, B);   /* B=(Y1+X1)(Y2+X2) */
    fe_mul(C, p->T, q->T); fe_mul(C, C, ED_D2);                      /* C=T1*2d*T2       */
    fe_mul(D, p->Z, q->Z); fe_add(D, D, D);                          /* D=2*Z1*Z2        */
    fe_sub(E, B, A);
    fe_sub(F, D, C);
    fe_add(G, D, C);
    fe_add(H, B, A);
    fe_mul(r->X, E, F);
    fe_mul(r->Y, G, H);
    fe_mul(r->T, E, H);
    fe_mul(r->Z, F, G);
}

/* Punkt -> 32 Byte (komprimiert): y mit x-Vorzeichen im obersten Bit. */
static void ge_tobytes(uint8_t s[32], const ge *p){
    fe recip,x,y;
    fe_invert(recip, p->Z);
    fe_mul(x, p->X, recip);
    fe_mul(y, p->Y, recip);
    fe_tobytes(s, y);
    s[31] = (uint8_t)(s[31] | (fe_isnegative(x) << 7));
}

/* 32 Byte -> Punkt (dekomprimiert). Rueckgabe 0 = gueltig, -1 = kein Kurvenpunkt. */
static int ge_frombytes(ge *r, const uint8_t s[32]){
    fe u,v,v3,v7,t,vxx,chk;
    fe_frombytes(r->Y, s);     /* laedt y, loescht Vorzeichenbit */
    fe_set(r->Z, 1);
    fe_sq(u, r->Y);            /* y^2            */
    fe_mul(v, u, ED_D);        /* d*y^2          */
    fe_sub(u, u, r->Z);        /* u = y^2 - 1    */
    fe_add(v, v, r->Z);        /* v = d*y^2 + 1  */
    fe_sq(v3, v); fe_mul(v3, v3, v);        /* v^3  */
    fe_sq(v7, v3); fe_mul(v7, v7, v);       /* v^7  */
    fe_mul(t, u, v7);
    fe_pow_p58(t, t);                        /* (u*v^7)^((p-5)/8) */
    fe_mul(t, t, v3); fe_mul(t, t, u);       /* x = u*v^3*(...)   */
    fe_sq(vxx, t); fe_mul(vxx, vxx, v);      /* v*x^2             */
    fe_sub(chk, vxx, u);
    if(!fe_iszero(chk)){
        fe_add(chk, vxx, u);
        if(!fe_iszero(chk)) return -1;       /* keine Wurzel -> ungueltig */
        fe_mul(t, t, ED_SQRTM1);
    }
    if(fe_isnegative(t) != (int)(s[31] >> 7)) fe_neg(t, t);
    fe_copy(r->X, t);
    fe_mul(r->T, r->X, r->Y);
    return 0;
}

/* r = scalar * P  (scalar little-endian, 256 Bit). Zweigfrei via ge_cmov. */
static void ge_scalarmult(ge *r, const uint8_t scalar[32], const ge *P){
    ge R, A;
    ge_identity(&R);
    for(int i=255;i>=0;i--){
        ge_add(&R, &R, &R);          /* Verdoppeln */
        ge_add(&A, &R, P);           /* R + P      */
        ge_cmov(&R, &A, (scalar[i>>3] >> (i & 7)) & 1u);
    }
    ge_copy(r, &R);
}

/* ---- Skalararithmetik modulo der Gruppenordnung L ---- */
/* L = 2^252 + 27742317777372353535851937790883648493 */
static const uint32_t ED_L[8] = {
    0x5cf5d3edu,0x5812631au,0xa2f79cd6u,0x14def9deu,0x00000000u,0x00000000u,0x00000000u,0x10000000u
};
static int bn_ge_L(const uint32_t r[8]){
    for(int i=7;i>=0;i--){ if(r[i]!=ED_L[i]) return r[i]>ED_L[i]; }
    return 1;  /* gleich -> als >= behandeln */
}
static void bn_sub_L(uint32_t r[8]){
    int64_t c=0;
    for(int i=0;i<8;i++){ c += (int64_t)r[i] - ED_L[i]; r[i]=(uint32_t)c; c>>=32; }
}
/* out = x (nwords*32 Bit, LE) mod L; Bit-fuer-Bit-Division. */
static void mod_L_words(uint32_t out[8], const uint32_t *x, int nwords){
    uint32_t r[8]={0,0,0,0,0,0,0,0};
    for(int bit = nwords*32-1; bit>=0; bit--){
        uint32_t carry = (x[bit>>5] >> (bit & 31)) & 1u;
        for(int i=0;i<8;i++){ uint32_t nc = r[i]>>31; r[i]=(r[i]<<1)|carry; carry=nc; }
        if(bn_ge_L(r)) bn_sub_L(r);
    }
    for(int i=0;i<8;i++) out[i]=r[i];
}
static void bn_mul(uint32_t r[16], const uint32_t a[8], const uint32_t b[8]){
    for(int i=0;i<16;i++) r[i]=0;
    for(int i=0;i<8;i++){
        uint64_t carry=0;
        for(int j=0;j<8;j++){
            uint64_t x=(uint64_t)a[i]*b[j]+r[i+j]+carry;
            r[i+j]=(uint32_t)x; carry=x>>32;
        }
        int k=i+8;
        while(carry){ uint64_t x=(uint64_t)r[k]+carry; r[k]=(uint32_t)x; carry=x>>32; k++; }
    }
}
static void load_words(uint32_t *w, int nw, const uint8_t *b){
    for(int i=0;i<nw;i++)
        w[i] = (uint32_t)b[4*i] | ((uint32_t)b[4*i+1]<<8) | ((uint32_t)b[4*i+2]<<16) | ((uint32_t)b[4*i+3]<<24);
}
static void store_words(uint8_t *b, const uint32_t *w, int nw){
    for(int i=0;i<nw;i++){ b[4*i]=(uint8_t)w[i]; b[4*i+1]=(uint8_t)(w[i]>>8); b[4*i+2]=(uint8_t)(w[i]>>16); b[4*i+3]=(uint8_t)(w[i]>>24); }
}
/* out[32] = in[64] mod L */
static void sc_reduce(uint8_t out[32], const uint8_t in[64]){
    uint32_t x[16], o[8];
    load_words(x,16,in);
    mod_L_words(o,x,16);
    store_words(out,o,8);
}
/* out[32] = (a*b + c) mod L */
static void sc_muladd(uint8_t out[32], const uint8_t a[32], const uint8_t b[32], const uint8_t c[32]){
    uint32_t aw[8],bw[8],cw[8],prod[16],o[8];
    load_words(aw,8,a); load_words(bw,8,b); load_words(cw,8,c);
    bn_mul(prod,aw,bw);
    uint64_t carry=0;
    for(int i=0;i<8;i++){ uint64_t x=(uint64_t)prod[i]+cw[i]+carry; prod[i]=(uint32_t)x; carry=x>>32; }
    for(int i=8;i<16 && carry;i++){ uint64_t x=(uint64_t)prod[i]+carry; prod[i]=(uint32_t)x; carry=x>>32; }
    mod_L_words(o,prod,16);
    store_words(out,o,8);
}
static int sc_lt_L(const uint8_t s[32]){
    uint32_t w[8]; load_words(w,8,s);
    for(int i=7;i>=0;i--){ if(w[i]!=ED_L[i]) return w[i]<ED_L[i]; }
    return 0;  /* gleich -> nicht < L */
}

/* ---- Basispunkt B (dekomprimiert aus dem Standard-Encoding) ---- */
static void ge_base(ge *B){
    static const uint8_t b[32] = {
        0x58,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,
        0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66,0x66
    };
    ge_frombytes(B, b);
}

/* ---- oeffentliche API ---- */

/* oeffentlicher Schluessel (32 B) aus privatem Seed (32 B). */
void ed25519_pubkey(uint8_t pub[32], const uint8_t priv[32]){
    uint8_t h[64], a[32];
    sha512(priv, 32, h);
    for(int i=0;i<32;i++) a[i]=h[i];
    a[0]  &= 248; a[31] &= 127; a[31] |= 64;     /* Clamping */
    ge B, A;
    ge_base(&B);
    ge_scalarmult(&A, a, &B);
    ge_tobytes(pub, &A);
}

/* Signatur (64 B) ueber msg. pub ist der zu priv passende oeffentliche Schluessel. */
void ed25519_sign(uint8_t sig[64], const uint8_t *msg, unsigned mlen,
                  const uint8_t priv[32], const uint8_t pub[32]){
    uint8_t h[64], a[32], prefix[32], rbuf[64], r[32], kbuf[64], k[32];
    sha512(priv, 32, h);
    for(int i=0;i<32;i++){ a[i]=h[i]; prefix[i]=h[32+i]; }
    a[0]&=248; a[31]&=127; a[31]|=64;

    /* r = H(prefix || msg) mod L */
    sha512_ctx c; sha512_init(&c);
    sha512_update(&c, prefix, 32);
    sha512_update(&c, msg, mlen);
    sha512_final(&c, rbuf);
    sc_reduce(r, rbuf);

    /* R = r*B */
    ge B, R;
    ge_base(&B);
    ge_scalarmult(&R, r, &B);
    ge_tobytes(sig, &R);            /* sig[0..31] = R */

    /* k = H(R || A || msg) mod L */
    sha512_init(&c);
    sha512_update(&c, sig, 32);
    sha512_update(&c, pub, 32);
    sha512_update(&c, msg, mlen);
    sha512_final(&c, kbuf);
    sc_reduce(k, kbuf);

    /* S = (k*a + r) mod L */
    sc_muladd(sig+32, k, a, r);
}

/* Verifikation. Rueckgabe 0 = gueltig, -1 = ungueltig. */
int ed25519_verify(const uint8_t sig[64], const uint8_t *msg, unsigned mlen,
                   const uint8_t pub[32]){
    if(!sc_lt_L(sig+32)) return -1;      /* S muss < L sein */
    ge A, R, B, sB, kA, RkA;
    if(ge_frombytes(&A, pub) != 0) return -1;
    if(ge_frombytes(&R, sig) != 0) return -1;

    uint8_t kbuf[64], k[32];
    sha512_ctx c; sha512_init(&c);
    sha512_update(&c, sig, 32);
    sha512_update(&c, pub, 32);
    sha512_update(&c, msg, mlen);
    sha512_final(&c, kbuf);
    sc_reduce(k, kbuf);

    ge_base(&B);
    ge_scalarmult(&sB, sig+32, &B);      /* S*B      */
    ge_scalarmult(&kA, k, &A);           /* k*A      */
    ge_add(&RkA, &R, &kA);               /* R + k*A  */

    uint8_t e1[32], e2[32];
    ge_tobytes(e1, &sB);
    ge_tobytes(e2, &RkA);
    int diff=0; for(int i=0;i<32;i++) diff |= e1[i]^e2[i];
    return diff==0 ? 0 : -1;
}

#endif /* ED25519_C */
