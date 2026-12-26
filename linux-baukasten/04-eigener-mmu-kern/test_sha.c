/* test_sha.c – verifiziert die SHA-256-Kryptoeinheit (sha256_accel) ueber ihre
   MMIO-Registerkarte gegen bekannte NIST-Testvektoren. Zeigt zugleich das
   Software-Muster, mit dem z.B. SSH die Einheit nutzt: beliebig lange Nachricht
   -> SHA-256-Padding -> Bloecke nacheinander, jeweils Vorergebnis als INIT
   (Midstate-Verkettung). Erwartet "PASS 3/3" + '$'. */
#define UART_TX    (*(volatile unsigned int*)0x02000008u)
#define UART_STAT  (*(volatile unsigned int*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; for(i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xFu; pc(d<10?('0'+d):('a'+d-10)); } }

/* --- SHA-256-Kryptoeinheit, Registerkarte bei 0x0200_8000 --- */
#define SHA         0x02008000u
#define SHA_BLK(i)  (*(volatile unsigned int*)(SHA + 4u*(i)))
#define SHA_INI(i)  (*(volatile unsigned int*)(SHA + 0x40u + 4u*(i)))
#define SHA_CTRL    (*(volatile unsigned int*)(SHA + 0x60u))
#define SHA_STAT    (*(volatile unsigned int*)(SHA + 0x64u))
#define SHA_HASH(i) (*(volatile unsigned int*)(SHA + 0x80u + 4u*(i)))

static const unsigned IV[8] = {
    0x6a09e667u,0xbb67ae85u,0x3c6ef372u,0xa54ff53au,
    0x510e527fu,0x9b05688cu,0x1f83d9abu,0x5be0cd19u };

/* eine 64-Byte-Blockrunde in Hardware, state (8 Worte) wird fortgeschrieben */
static void run_block(const unsigned char* b, unsigned state[8]){
    int i;
    for (i=0;i<16;i++)
        SHA_BLK(i) = ((unsigned)b[4*i]<<24)|((unsigned)b[4*i+1]<<16)
                   | ((unsigned)b[4*i+2]<<8)|((unsigned)b[4*i+3]);
    for (i=0;i<8;i++) SHA_INI(i) = state[i];
    SHA_CTRL = 1u;                       /* Runde starten */
    while (SHA_STAT & 1u){}              /* auf busy=0 (fertig) warten */
    for (i=0;i<8;i++) state[i] = SHA_HASH(i);
}

/* vollstaendiger SHA-256 ueber msg[len] via Hardware-Einheit */
static void sha256_hw(const unsigned char* msg, unsigned len, unsigned out[8]){
    unsigned state[8]; int i;
    unsigned char buf[64];
    unsigned off = 0, rem, total_bits = len*8u;
    for (i=0;i<8;i++) state[i]=IV[i];
    while (len - off >= 64u){ run_block(msg+off, state); off += 64u; }
    rem = len - off;
    for (i=0;i<64;i++) buf[i]=0;
    for (i=0;i<(int)rem;i++) buf[i]=msg[off+i];
    buf[rem]=0x80;                       /* Padding-1-Bit */
    if (rem >= 56u){ run_block(buf, state); for (i=0;i<64;i++) buf[i]=0; }
    buf[60]=(total_bits>>24)&0xff; buf[61]=(total_bits>>16)&0xff;
    buf[62]=(total_bits>>8)&0xff;  buf[63]= total_bits&0xff;   /* 64-Bit-Laenge (low 32) */
    run_block(buf, state);
    for (i=0;i<8;i++) out[i]=state[i];
}

static int eq(const unsigned a[8], const unsigned b[8]){ int i; for(i=0;i<8;i++) if(a[i]!=b[i]) return 0; return 1; }
static void show(const char*name, const unsigned h[8], int ok){
    ps(name); ps(ok?"  OK  ":"  FAIL "); { int i; for(i=0;i<8;i++) ph(h[i]); } ps("\r\n");
}

int main(void){
    unsigned h[8], pass=0;
    /* 1) "abc" (ein Block) */
    static const unsigned char m_abc[3] = {'a','b','c'};
    static const unsigned e_abc[8] = {0xba7816bfu,0x8f01cfeau,0x414140deu,0x5dae2223u,
                                      0xb00361a3u,0x96177a9cu,0xb410ff61u,0xf20015adu};
    sha256_hw(m_abc, 3, h);  { int ok=eq(h,e_abc); show("SHA256(\"abc\")   ", h, ok); if(ok)pass++; }

    /* 2) "" (leere Nachricht, ein Block) */
    static const unsigned e_empty[8] = {0xe3b0c442u,0x98fc1c14u,0x9afbf4c8u,0x996fb924u,
                                        0x27ae41e4u,0x649b934cu,0xa495991bu,0x7852b855u};
    sha256_hw((const unsigned char*)"", 0, h); { int ok=eq(h,e_empty); show("SHA256(\"\")      ", h, ok); if(ok)pass++; }

    /* 3) 56-Byte-Nachricht -> ZWEI Bloecke (beweist Midstate-Verkettung) */
    static const unsigned char m56[56] =
        "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq";
    static const unsigned e56[8] = {0x248d6a61u,0xd20638b8u,0xe5c02693u,0x0c3e6039u,
                                    0xa33ce459u,0x64ff2167u,0xf6ecedd4u,0x19db06c1u};
    sha256_hw(m56, 56, h);   { int ok=eq(h,e56); show("SHA256(56B 2Blk)", h, ok); if(ok)pass++; }

    ps("PASS "); ph(pass); pc('/'); ph(3u); ps("\r\n");
    pc('$');
    for(;;){}
    return 0;
}
