/* sha256.c - SHA-256 + HMAC-SHA256, freistehend (keine libc), fuer SSH.
   Reine Software-Variante, identisch nutzbar unter Linux (nsh) und im
   Bare-Metal-Firmware-Pfad. (Das Board hat zusaetzlich einen SHA-256-Hardware-
   Core, siehe Doku-Kapitel CR; diese C-Fassung ist der portable, testbare
   Referenzweg und die Grundlage fuer den spaeteren SSH-Transport.)
   Eigene Implementierung nach FIPS 180-4. Host-verifiziert gegen NIST- und
   RFC-4231-Testvektoren (sha256_test.c). */
#ifndef SHA256_C
#define SHA256_C

typedef unsigned int   u32;
typedef unsigned char  u8;
typedef unsigned long long u64;

typedef struct {
    u32 h[8];
    u64 len;          /* Gesamtlaenge in Bytes */
    u8  buf[64];
    unsigned idx;     /* Fuellstand buf */
} sha256_ctx;

static u32 ror(u32 x, unsigned n){ return (x>>n)|(x<<(32-n)); }

static const u32 K[64] = {
    0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
    0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
    0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
    0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
    0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
};

static void sha256_blk(sha256_ctx*c, const u8*p){
    u32 w[64]; unsigned i;
    for(i=0;i<16;i++)
        w[i]=((u32)p[4*i]<<24)|((u32)p[4*i+1]<<16)|((u32)p[4*i+2]<<8)|((u32)p[4*i+3]);
    for(i=16;i<64;i++){
        u32 s0=ror(w[i-15],7)^ror(w[i-15],18)^(w[i-15]>>3);
        u32 s1=ror(w[i-2],17)^ror(w[i-2],19)^(w[i-2]>>10);
        w[i]=w[i-16]+s0+w[i-7]+s1;
    }
    u32 a=c->h[0],b=c->h[1],cc=c->h[2],d=c->h[3],e=c->h[4],f=c->h[5],g=c->h[6],h=c->h[7];
    for(i=0;i<64;i++){
        u32 S1=ror(e,6)^ror(e,11)^ror(e,25);
        u32 ch=(e&f)^((~e)&g);
        u32 t1=h+S1+ch+K[i]+w[i];
        u32 S0=ror(a,2)^ror(a,13)^ror(a,22);
        u32 maj=(a&b)^(a&cc)^(b&cc);
        u32 t2=S0+maj;
        h=g; g=f; f=e; e=d+t1; d=cc; cc=b; b=a; a=t1+t2;
    }
    c->h[0]+=a; c->h[1]+=b; c->h[2]+=cc; c->h[3]+=d;
    c->h[4]+=e; c->h[5]+=f; c->h[6]+=g; c->h[7]+=h;
}

static void sha256_init(sha256_ctx*c){
    c->h[0]=0x6a09e667; c->h[1]=0xbb67ae85; c->h[2]=0x3c6ef372; c->h[3]=0xa54ff53a;
    c->h[4]=0x510e527f; c->h[5]=0x9b05688c; c->h[6]=0x1f83d9ab; c->h[7]=0x5be0cd19;
    c->len=0; c->idx=0;
}
static void sha256_update(sha256_ctx*c, const void*data, unsigned n){
    const u8*p=(const u8*)data; c->len+=n;
    while(n){
        unsigned take=64-c->idx; if(take>n) take=n;
        for(unsigned i=0;i<take;i++) c->buf[c->idx+i]=p[i];
        c->idx+=take; p+=take; n-=take;
        if(c->idx==64){ sha256_blk(c,c->buf); c->idx=0; }
    }
}
static void sha256_final(sha256_ctx*c, u8 out[32]){
    u64 bits=c->len*8ull;
    u8 pad=0x80; sha256_update(c,&pad,1);
    u8 zero=0; while(c->idx!=56) sha256_update(c,&zero,1);
    u8 lb[8]; for(int i=0;i<8;i++) lb[i]=(u8)(bits>>(56-8*i));
    sha256_update(c,lb,8);
    for(int i=0;i<8;i++){ out[4*i]=(u8)(c->h[i]>>24); out[4*i+1]=(u8)(c->h[i]>>16);
                          out[4*i+2]=(u8)(c->h[i]>>8); out[4*i+3]=(u8)c->h[i]; }
}
static void sha256(const void*data, unsigned n, u8 out[32]){
    sha256_ctx c; sha256_init(&c); sha256_update(&c,data,n); sha256_final(&c,out);
}

/* HMAC-SHA256 nach RFC 2104 (Blocklaenge 64). */
static void hmac_sha256(const u8*key, unsigned klen, const u8*msg, unsigned mlen, u8 out[32]){
    u8 k[64], ipad[64], opad[64], ihash[32];
    unsigned i;
    for(i=0;i<64;i++) k[i]=0;
    if(klen>64){ sha256(key,klen,k); }               /* langer Schluessel -> gehasht */
    else for(i=0;i<klen;i++) k[i]=key[i];
    for(i=0;i<64;i++){ ipad[i]=k[i]^0x36; opad[i]=k[i]^0x5c; }
    sha256_ctx c;
    sha256_init(&c); sha256_update(&c,ipad,64); sha256_update(&c,msg,mlen); sha256_final(&c,ihash);
    sha256_init(&c); sha256_update(&c,opad,64); sha256_update(&c,ihash,32); sha256_final(&c,out);
}

#endif /* SHA256_C */
