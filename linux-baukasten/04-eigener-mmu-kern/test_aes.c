/* test_aes.c – verifiziert die AES-128-Kryptoeinheit (aes_accel) ueber ihre MMIO-
   Registerkarte gegen bekannte Vektoren und zeigt das SSH-taugliche CTR-Muster:
     1) ECB-Einzelblock gegen FIPS-197 (Appendix B)
     2) CTR-Block 1 gegen NIST SP800-38A (F.5.1)
     3) CTR-Round-Trip ueber 4 Bloecke (ver- dann entschluesseln == Original)
   Erwartet "PASS 3/3" + '$'. */
#define UART_TX    (*(volatile unsigned int*)0x02000008u)
#define UART_STAT  (*(volatile unsigned int*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; for(i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xFu; pc(d<10?('0'+d):('a'+d-10)); } }

/* --- AES-128-Kryptoeinheit, Registerkarte bei 0x0200_9000 --- */
#define AES        0x02009000u
#define AES_KEY(i) (*(volatile unsigned int*)(AES + 4u*(i)))
#define AES_BLK(i) (*(volatile unsigned int*)(AES + 0x10u + 4u*(i)))
#define AES_CTRL   (*(volatile unsigned int*)(AES + 0x20u))
#define AES_STAT   (*(volatile unsigned int*)(AES + 0x24u))
#define AES_OUT(i) (*(volatile unsigned int*)(AES + 0x30u + 4u*(i)))

static unsigned be32(const unsigned char*b){
    return ((unsigned)b[0]<<24)|((unsigned)b[1]<<16)|((unsigned)b[2]<<8)|b[3]; }
static void wr32(unsigned char*b, unsigned w){ b[0]=w>>24; b[1]=w>>16; b[2]=w>>8; b[3]=w; }

/* eine 128-Bit-Blockverschluesselung in Hardware (AES-ECB-Primitive) */
static void aes_ecb(const unsigned char key[16], const unsigned char in[16], unsigned char out[16]){
    int i;
    for (i=0;i<4;i++) AES_KEY(i) = be32(key+4*i);
    for (i=0;i<4;i++) AES_BLK(i) = be32(in +4*i);
    AES_CTRL = 1u;
    while (AES_STAT & 1u){}            /* auf busy=0 warten */
    for (i=0;i<4;i++) wr32(out+4*i, AES_OUT(i));
}

/* AES-CTR: Keystream = AES(counter), ciphertext = plaintext xor keystream,
   Counter als 128-Bit-Big-Endian-Zahl hochzaehlen. Ent- = Verschluesseln. */
static void ctr_crypt(const unsigned char key[16], unsigned char ctr[16],
                      const unsigned char* in, unsigned char* out, int nblk){
    int b,i; unsigned char ks[16];
    for (b=0;b<nblk;b++){
        aes_ecb(key, ctr, ks);
        for (i=0;i<16;i++) out[b*16+i] = in[b*16+i] ^ ks[i];
        for (i=15;i>=0;i--){ if (++ctr[i]) break; }   /* Counter++ */
    }
}

static int beq(const unsigned char*a, const unsigned char*b, int n){ int i; for(i=0;i<n;i++) if(a[i]!=b[i]) return 0; return 1; }
static void showb(const char*name, const unsigned char*b, int n, int ok){
    int i; ps(name); ps(ok?"  OK  ":"  FAIL "); for(i=0;i<n;i++){ pc("0123456789abcdef"[b[i]>>4]); pc("0123456789abcdef"[b[i]&15]); } ps("\r\n"); }

int main(void){
    unsigned pass=0; int i;
    unsigned char out[64], tmp[64];

    /* 1) ECB FIPS-197 */
    static const unsigned char k1[16]={0x00,0x01,0x02,0x03,0x04,0x05,0x06,0x07,0x08,0x09,0x0a,0x0b,0x0c,0x0d,0x0e,0x0f};
    static const unsigned char p1[16]={0x00,0x11,0x22,0x33,0x44,0x55,0x66,0x77,0x88,0x99,0xaa,0xbb,0xcc,0xdd,0xee,0xff};
    static const unsigned char c1[16]={0x69,0xc4,0xe0,0xd8,0x6a,0x7b,0x04,0x30,0xd8,0xcd,0xb7,0x80,0x70,0xb4,0xc5,0x5a};
    aes_ecb(k1,p1,out); { int ok=beq(out,c1,16); showb("AES128-ECB(FIPS)", out,16,ok); if(ok)pass++; }

    /* 2) CTR Block 1 (NIST SP800-38A F.5.1) */
    static const unsigned char k2[16]={0x2b,0x7e,0x15,0x16,0x28,0xae,0xd2,0xa6,0xab,0xf7,0x15,0x88,0x09,0xcf,0x4f,0x3c};
    static const unsigned char iv2[16]={0xf0,0xf1,0xf2,0xf3,0xf4,0xf5,0xf6,0xf7,0xf8,0xf9,0xfa,0xfb,0xfc,0xfd,0xfe,0xff};
    static const unsigned char p2[16]={0x6b,0xc1,0xbe,0xe2,0x2e,0x40,0x9f,0x96,0xe9,0x3d,0x7e,0x11,0x73,0x93,0x17,0x2a};
    static const unsigned char c2[16]={0x87,0x4d,0x61,0x91,0xb6,0x20,0xe3,0x26,0x1b,0xef,0x68,0x64,0x99,0x0d,0xb6,0xce};
    { unsigned char ctr[16]; for(i=0;i<16;i++) ctr[i]=iv2[i];
      ctr_crypt(k2, ctr, p2, out, 1); int ok=beq(out,c2,16); showb("AES128-CTR(NIST)", out,16,ok); if(ok)pass++; }

    /* 3) CTR-Round-Trip ueber 4 Bloecke (64 Byte) */
    static const unsigned char p3[64]={
        0x6b,0xc1,0xbe,0xe2,0x2e,0x40,0x9f,0x96,0xe9,0x3d,0x7e,0x11,0x73,0x93,0x17,0x2a,
        0xae,0x2d,0x8a,0x57,0x1e,0x03,0xac,0x9c,0x9e,0xb7,0x6f,0xac,0x45,0xaf,0x8e,0x51,
        0x30,0xc8,0x1c,0x46,0xa3,0x5c,0xe4,0x11,0xe5,0xfb,0xc1,0x19,0x1a,0x0a,0x52,0xef,
        0xf6,0x9f,0x24,0x45,0xdf,0x4f,0x9b,0x17,0xad,0x2b,0x41,0x7b,0xe6,0x6c,0x37,0x10};
    { unsigned char ctr[16]; for(i=0;i<16;i++) ctr[i]=iv2[i];
      ctr_crypt(k2, ctr, p3, out, 4);              /* verschluesseln */
      for(i=0;i<16;i++) ctr[i]=iv2[i];
      ctr_crypt(k2, ctr, out, tmp, 4);             /* wieder entschluesseln */
      int ok=beq(tmp,p3,64); ps(ok?"AES128-CTR-RT     OK  (64B roundtrip)\r\n":"AES128-CTR-RT     FAIL\r\n"); if(ok)pass++; }

    ps("PASS "); ph(pass); pc('/'); ph(3u); ps("\r\n");
    pc('$');
    for(;;){}
    return 0;
}
