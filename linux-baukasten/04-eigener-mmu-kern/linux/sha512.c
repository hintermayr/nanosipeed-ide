/* sha512.c - SHA-512 (FIPS 180-4), freistehend (keine libc), fuer Ed25519/SSH.
 * Eigencode. Verifiziert gegen die bekannten FIPS-Testvektoren (siehe die
 * Selbsttests in ed25519_test.c bzw. sha512_test).
 */
#ifndef SHA512_C
#define SHA512_C
#include <stdint.h>

typedef struct {
    uint64_t h[8];
    uint64_t len;          /* Gesamtlaenge in Bytes (reicht fuer unsere Nachrichten) */
    unsigned char buf[128];
    unsigned idx;
} sha512_ctx;

static uint64_t s512_ror(uint64_t x, unsigned n){ return (x>>n) | (x<<(64-n)); }

static const uint64_t S512_K[80] = {
    0x428a2f98d728ae22ULL,0x7137449123ef65cdULL,0xb5c0fbcfec4d3b2fULL,0xe9b5dba58189dbbcULL,
    0x3956c25bf348b538ULL,0x59f111f1b605d019ULL,0x923f82a4af194f9bULL,0xab1c5ed5da6d8118ULL,
    0xd807aa98a3030242ULL,0x12835b0145706fbeULL,0x243185be4ee4b28cULL,0x550c7dc3d5ffb4e2ULL,
    0x72be5d74f27b896fULL,0x80deb1fe3b1696b1ULL,0x9bdc06a725c71235ULL,0xc19bf174cf692694ULL,
    0xe49b69c19ef14ad2ULL,0xefbe4786384f25e3ULL,0x0fc19dc68b8cd5b5ULL,0x240ca1cc77ac9c65ULL,
    0x2de92c6f592b0275ULL,0x4a7484aa6ea6e483ULL,0x5cb0a9dcbd41fbd4ULL,0x76f988da831153b5ULL,
    0x983e5152ee66dfabULL,0xa831c66d2db43210ULL,0xb00327c898fb213fULL,0xbf597fc7beef0ee4ULL,
    0xc6e00bf33da88fc2ULL,0xd5a79147930aa725ULL,0x06ca6351e003826fULL,0x142929670a0e6e70ULL,
    0x27b70a8546d22ffcULL,0x2e1b21385c26c926ULL,0x4d2c6dfc5ac42aedULL,0x53380d139d95b3dfULL,
    0x650a73548baf63deULL,0x766a0abb3c77b2a8ULL,0x81c2c92e47edaee6ULL,0x92722c851482353bULL,
    0xa2bfe8a14cf10364ULL,0xa81a664bbc423001ULL,0xc24b8b70d0f89791ULL,0xc76c51a30654be30ULL,
    0xd192e819d6ef5218ULL,0xd69906245565a910ULL,0xf40e35855771202aULL,0x106aa07032bbd1b8ULL,
    0x19a4c116b8d2d0c8ULL,0x1e376c085141ab53ULL,0x2748774cdf8eeb99ULL,0x34b0bcb5e19b48a8ULL,
    0x391c0cb3c5c95a63ULL,0x4ed8aa4ae3418acbULL,0x5b9cca4f7763e373ULL,0x682e6ff3d6b2b8a3ULL,
    0x748f82ee5defb2fcULL,0x78a5636f43172f60ULL,0x84c87814a1f0ab72ULL,0x8cc702081a6439ecULL,
    0x90befffa23631e28ULL,0xa4506cebde82bde9ULL,0xbef9a3f7b2c67915ULL,0xc67178f2e372532bULL,
    0xca273eceea26619cULL,0xd186b8c721c0c207ULL,0xeada7dd6cde0eb1eULL,0xf57d4f7fee6ed178ULL,
    0x06f067aa72176fbaULL,0x0a637dc5a2c898a6ULL,0x113f9804bef90daeULL,0x1b710b35131c471bULL,
    0x28db77f523047d84ULL,0x32caab7b40c72493ULL,0x3c9ebe0a15c9bebcULL,0x431d67c49c100d4cULL,
    0x4cc5d4becb3e42b6ULL,0x597f299cfc657e2aULL,0x5fcb6fab3ad6faecULL,0x6c44198c4a475817ULL
};

static void sha512_blk(sha512_ctx*c, const unsigned char*p){
    uint64_t w[80];
    for(int i=0;i<16;i++){
        w[i] = ((uint64_t)p[8*i]<<56)|((uint64_t)p[8*i+1]<<48)|((uint64_t)p[8*i+2]<<40)
             | ((uint64_t)p[8*i+3]<<32)|((uint64_t)p[8*i+4]<<24)|((uint64_t)p[8*i+5]<<16)
             | ((uint64_t)p[8*i+6]<<8)|((uint64_t)p[8*i+7]);
    }
    for(int i=16;i<80;i++){
        uint64_t s0 = s512_ror(w[i-15],1) ^ s512_ror(w[i-15],8) ^ (w[i-15]>>7);
        uint64_t s1 = s512_ror(w[i-2],19) ^ s512_ror(w[i-2],61) ^ (w[i-2]>>6);
        w[i] = w[i-16] + s0 + w[i-7] + s1;
    }
    uint64_t a=c->h[0],b=c->h[1],cc=c->h[2],d=c->h[3],e=c->h[4],f=c->h[5],g=c->h[6],h=c->h[7];
    for(int i=0;i<80;i++){
        uint64_t S1 = s512_ror(e,14) ^ s512_ror(e,18) ^ s512_ror(e,41);
        uint64_t ch = (e&f) ^ ((~e)&g);
        uint64_t t1 = h + S1 + ch + S512_K[i] + w[i];
        uint64_t S0 = s512_ror(a,28) ^ s512_ror(a,34) ^ s512_ror(a,39);
        uint64_t maj= (a&b) ^ (a&cc) ^ (b&cc);
        uint64_t t2 = S0 + maj;
        h=g; g=f; f=e; e=d+t1; d=cc; cc=b; b=a; a=t1+t2;
    }
    c->h[0]+=a; c->h[1]+=b; c->h[2]+=cc; c->h[3]+=d;
    c->h[4]+=e; c->h[5]+=f; c->h[6]+=g; c->h[7]+=h;
}

static void sha512_init(sha512_ctx*c){
    c->h[0]=0x6a09e667f3bcc908ULL; c->h[1]=0xbb67ae8584caa73bULL;
    c->h[2]=0x3c6ef372fe94f82bULL; c->h[3]=0xa54ff53a5f1d36f1ULL;
    c->h[4]=0x510e527fade682d1ULL; c->h[5]=0x9b05688c2b3e6c1fULL;
    c->h[6]=0x1f83d9abfb41bd6bULL; c->h[7]=0x5be0cd19137e2179ULL;
    c->len=0; c->idx=0;
}
static void sha512_update(sha512_ctx*c, const void*data, unsigned n){
    const unsigned char*p=(const unsigned char*)data;
    c->len += n;
    while(n--){
        c->buf[c->idx++]=*p++;
        if(c->idx==128){ sha512_blk(c,c->buf); c->idx=0; }
    }
}
static void sha512_final(sha512_ctx*c, unsigned char out[64]){
    uint64_t bits = c->len*8ULL;              /* < 2^64 Bit reicht hier */
    unsigned char pad=0x80; sha512_update(c,&pad,1);
    unsigned char zero=0;
    while(c->idx!=112) sha512_update(c,&zero,1);   /* bis 112 mod 128 */
    unsigned char lb[16];
    for(int i=0;i<8;i++) lb[i]=0;                   /* obere 64 Bit der Laenge = 0 */
    for(int i=0;i<8;i++) lb[8+i]=(unsigned char)(bits>>(56-8*i));
    sha512_update(c,lb,16);
    for(int i=0;i<8;i++){
        out[8*i]  =(unsigned char)(c->h[i]>>56); out[8*i+1]=(unsigned char)(c->h[i]>>48);
        out[8*i+2]=(unsigned char)(c->h[i]>>40); out[8*i+3]=(unsigned char)(c->h[i]>>32);
        out[8*i+4]=(unsigned char)(c->h[i]>>24); out[8*i+5]=(unsigned char)(c->h[i]>>16);
        out[8*i+6]=(unsigned char)(c->h[i]>>8);  out[8*i+7]=(unsigned char)(c->h[i]);
    }
}
static void sha512(const void*data, unsigned n, unsigned char out[64]){
    sha512_ctx c; sha512_init(&c); sha512_update(&c,data,n); sha512_final(&c,out);
}

#endif /* SHA512_C */
