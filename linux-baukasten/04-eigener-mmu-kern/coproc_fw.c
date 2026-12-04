/* coproc_fw.c - Firmware des Co-Prozessors (zweiter rv32i-Kern), in C.
 *
 * Laeuft voellig eigenstaendig: pollt die Mailbox auf einen Auftrag, fuehrt den
 * Befehl (CMD) aus und meldet das Ergebnis. Zwei Befehle:
 *   CMD 0: Summe von N Woertern aus dem Eingabepuffer (zeigt Pufferuebergabe).
 *   CMD 1: SHA-256 ueber N Bytes aus dem Eingabepuffer -> 8-Wort-Digest in den
 *          Ausgabepuffer (echtes Offloading einer Krypto-Rechnung auf den 2. Kern).
 *
 * SHA-256 (FIPS 180-4) nutzt nur add/xor/and/not/shift/rotate - KEIN Multiplizieren
 * oder Dividieren -> laeuft auf dem reinen RV32I-Kern (ohne M-Extension, ohne libgcc).
 * Alle Arbeitsdaten liegen auf dem Stack im privaten Scratch-RAM; die K-Konstanten
 * im ROM (.rodata). Keine mutablen Globals -> kein .data/.bss noetig.
 *
 * Adressraum (siehe coproc.v):
 *   Mailbox 0x1000_0000: [0]=STATUS(go) [1]=ARG(N) [2]=RESULT(schreiben->done) [3]=CMD
 *   SH-IN   0x2000_0000: Eingabepuffer (Woerter, little-endian gepackt vom Host)
 *   SH-OUT  0x4000_0000: Ausgabepuffer (Woerter) - hier landet der Digest
 */
typedef unsigned int   u32;
typedef unsigned char  u8;

#define MBOX  ((volatile u32 *)0x10000000u)
#define SHIN  ((volatile u32 *)0x20000000u)
#define SHOUT ((volatile u32 *)0x40000000u)

static u32 ror(u32 x, int n) { return (x >> n) | (x << (32 - n)); }

static const u32 K[64] = {
    0x428a2f98u,0x71374491u,0xb5c0fbcfu,0xe9b5dba5u,0x3956c25bu,0x59f111f1u,0x923f82a4u,0xab1c5ed5u,
    0xd807aa98u,0x12835b01u,0x243185beu,0x550c7dc3u,0x72be5d74u,0x80deb1feu,0x9bdc06a7u,0xc19bf174u,
    0xe49b69c1u,0xefbe4786u,0x0fc19dc6u,0x240ca1ccu,0x2de92c6fu,0x4a7484aau,0x5cb0a9dcu,0x76f988dau,
    0x983e5152u,0xa831c66du,0xb00327c8u,0xbf597fc7u,0xc6e00bf3u,0xd5a79147u,0x06ca6351u,0x14292967u,
    0x27b70a85u,0x2e1b2138u,0x4d2c6dfcu,0x53380d13u,0x650a7354u,0x766a0abbu,0x81c2c92eu,0x92722c85u,
    0xa2bfe8a1u,0xa81a664bu,0xc24b8b70u,0xc76c51a3u,0xd192e819u,0xd6990624u,0xf40e3585u,0x106aa070u,
    0x19a4c116u,0x1e376c08u,0x2748774cu,0x34b0bcb5u,0x391c0cb3u,0x4ed8aa4au,0x5b9cca4fu,0x682e6ff3u,
    0x748f82eeu,0x78a5636fu,0x84c87814u,0x8cc70208u,0x90befffau,0xa4506cebu,0xbef9a3f7u,0xc67178f2u
};

/* Liefert das i-te Byte der GEPADDETEN Nachricht (FIPS-180-4-Padding on the fly):
 * echte Bytes, dann 0x80, dann Nullen, zuletzt die 64-Bit-Bitlaenge big-endian. */
static u8 padbyte(u32 i, u32 nbytes, u32 total) {
    if (i < nbytes)  return (SHIN[i >> 2] >> (8 * (i & 3))) & 0xffu;
    if (i == nbytes) return 0x80u;
    if (i >= total - 8) {
        u32 bitlo = nbytes << 3;        /* Bitlaenge, untere 32 Bit */
        u32 bithi = nbytes >> 29;       /* obere 32 Bit (bei N bis 1 KiB stets 0) */
        u32 j = i - (total - 8);        /* 0..7, MSB zuerst */
        if (j < 4) return (bithi >> (8 * (3 - j)))       & 0xffu;
        else       return (bitlo >> (8 * (3 - (j - 4)))) & 0xffu;
    }
    return 0u;
}

static void sha256(u32 nbytes) {
    u32 h[8] = {0x6a09e667u,0xbb67ae85u,0x3c6ef372u,0xa54ff53au,
                0x510e527fu,0x9b05688cu,0x1f83d9abu,0x5be0cd19u};
    u32 total = ((nbytes + 72u) >> 6) << 6;   /* auf Vielfaches von 64 aufrunden */
    u32 nb = total >> 6, blk, t;

    for (blk = 0; blk < nb; blk++) {
        u32 w[64];
        for (t = 0; t < 16; t++) {
            u32 base = (blk << 6) + (t << 2);
            w[t] = ((u32)padbyte(base,     nbytes, total) << 24)
                 | ((u32)padbyte(base + 1, nbytes, total) << 16)
                 | ((u32)padbyte(base + 2, nbytes, total) <<  8)
                 |  (u32)padbyte(base + 3, nbytes, total);
        }
        for (t = 16; t < 64; t++) {
            u32 s0 = ror(w[t-15], 7) ^ ror(w[t-15], 18) ^ (w[t-15] >> 3);
            u32 s1 = ror(w[t-2], 17) ^ ror(w[t-2], 19) ^ (w[t-2] >> 10);
            w[t] = w[t-16] + s0 + w[t-7] + s1;
        }
        u32 a=h[0],b=h[1],c=h[2],d=h[3],e=h[4],f=h[5],g=h[6],hh=h[7];
        for (t = 0; t < 64; t++) {
            u32 S1 = ror(e,6) ^ ror(e,11) ^ ror(e,25);
            u32 ch = (e & f) ^ ((~e) & g);
            u32 t1 = hh + S1 + ch + K[t] + w[t];
            u32 S0 = ror(a,2) ^ ror(a,13) ^ ror(a,22);
            u32 maj = (a & b) ^ (a & c) ^ (b & c);
            u32 t2 = S0 + maj;
            hh=g; g=f; f=e; e=d+t1; d=c; c=b; b=a; a=t1+t2;
        }
        h[0]+=a; h[1]+=b; h[2]+=c; h[3]+=d; h[4]+=e; h[5]+=f; h[6]+=g; h[7]+=hh;
    }
    for (blk = 0; blk < 8; blk++) SHOUT[blk] = h[blk];   /* Digest ausgeben */
}

void cmain(void) {
    for (;;) {
        while (!(MBOX[0] & 1u)) { }         /* auf go warten */
        u32 cmd = MBOX[3], arg = MBOX[1], res = 0u, i;
        if (cmd == 1u) {
            sha256(arg);                    /* SHA-256 ueber arg Bytes */
            res = arg;                      /* RESULT = Laenge (Digest steht in SH-OUT) */
        } else {
            for (i = 0; i < arg; i++) res += SHIN[i];   /* Summe von arg Woertern */
        }
        MBOX[2] = res;                      /* RESULT schreiben -> setzt done, loescht go */
    }
}
