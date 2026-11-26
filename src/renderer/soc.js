'use strict';
/*
 * RISC-V-SoC-Generator (PicoRV32, RV32I) für das Tang Nano 20K.
 *
 * Memory-Map:
 *   0x00000000  RAM (Programm + Daten, initialisiert aus firmware.hex)
 *   0x02000000  GPIO-Ausgang  -> 6 LEDs (aktiv-HIGH im Register, LED invertiert)
 *   0x02000004  GPIO-Eingang  <- 2 Taster (gedrückt = 1)
 *   0x02000008  UART-TX-Daten (Byte schreiben sendet)
 *   0x0200000C  UART-Status   (Bit0 = sende gerade / busy)
 *   0x02000010  Timer         (frei laufender 32-Bit-Zyklenzähler @27 MHz, read-only)
 */

const DEFAULT_WORDS = 4096; // 16 KiB RAM
const CLK_FREQ = 27000000;
const BAUD = 115200;

function exampleC() {
  return `// RISC-V Firmware-Beispiel für das Tang Nano 20K
// Lauflicht auf den LEDs + "Hello" über UART (115200 Baud).

#define GPIO_OUT  (*(volatile unsigned int*)0x02000000)
#define GPIO_IN   (*(volatile unsigned int*)0x02000004)
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)

static void uart_putc(char c) {
    while (UART_STAT & 1) { }   // warten bis Sender frei
    UART_DATA = (unsigned char)c;
}
static void uart_puts(const char *s) {
    while (*s) uart_putc(*s++);
}
static void delay(volatile unsigned int n) {
    while (n--) { }
}

int main(void) {
    unsigned int pattern = 1;
    while (1) {
        GPIO_OUT = pattern & 0x3f;        // 6 LEDs
        if (GPIO_IN & 1) GPIO_OUT = 0x3f; // Taster 1: alle an
        uart_puts("Hello RISC-V on Tang Nano 20K\\n");
        delay(1500000);
        pattern <<= 1;
        if (pattern & 0x40) pattern = 1;  // Lauflicht umlaufen
    }
    return 0;
}
`;
}

const FW_HEADER = `#define GPIO_OUT  (*(volatile unsigned int*)0x02000000)
#define GPIO_IN   (*(volatile unsigned int*)0x02000004)
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
#define TIMER     (*(volatile unsigned int*)0x02000010)   // 32-Bit-Zyklenzähler @27 MHz
#define SD_CTRL   (*(volatile unsigned int*)0x02000020)   // bit0 init,1 read,2 write / busy,ready,error
#define SD_BLK    (*(volatile unsigned int*)0x02000024)   // Blocknummer (LBA)
#define SD_DATA   (*(volatile unsigned int*)0x02000028)   // Pufferbyte (Zeiger auto-inkrement)
#define SD_IDX    (*(volatile unsigned int*)0x0200002C)   // Pufferzeiger setzen
#define UART_RX   (*(volatile unsigned int*)0x02000014)   // empfangenes Byte (RX)

static void uart_putc(char c) { while (UART_STAT & 1) { } UART_DATA = (unsigned char)c; }
static void uart_puts(const char *s) { while (*s) uart_putc(*s++); }
static void delay(volatile unsigned int n) { while (n--) { } }
static int uart_getc(void) { while (!((UART_STAT >> 1) & 1)) { } return UART_RX & 0xff; }
static int uart_getc_to(unsigned long to) { while (to--) { if ((UART_STAT >> 1) & 1) return UART_RX & 0xff; } return -1; }

// --- SD-Karten-Blocktreiber (nutzt den sd_spi-Controller) ---
static int sd_init(void) {              // 0 = Karte bereit, -1 = Fehler
    SD_CTRL = 1;                        // Init starten
    while (SD_CTRL & 1) { }             // warten bis busy = 0
    return (SD_CTRL & 2) ? 0 : -1;      // ready?
}
static int sd_read_block(unsigned int blk, unsigned char *buf) {
    int i;
    SD_BLK = blk; SD_CTRL = 2;          // Block lesen
    while (SD_CTRL & 1) { }
    if (SD_CTRL & 4) return -1;         // Fehler
    SD_IDX = 0;
    for (i = 0; i < 512; i++) buf[i] = (unsigned char)SD_DATA;
    return 0;
}
static int sd_write_block(unsigned int blk, const unsigned char *buf) {
    int i;
    SD_IDX = 0;
    for (i = 0; i < 512; i++) SD_DATA = buf[i];
    SD_BLK = blk; SD_CTRL = 4;          // Block schreiben
    while (SD_CTRL & 1) { }
    return (SD_CTRL & 4) ? -1 : 0;
}
`;

// Kompaktes FAT16/FAT32 (nur Wurzelverzeichnis): mounten, Datei lesen/anlegen/
// schreiben. Nutzt extern bereitgestellte Blockfunktionen disk_read/disk_write
// (512-Byte-Blöcke). Keine String-Literale (sauber als JS-String einbettbar).
const FAT_C = `
extern int disk_read(unsigned int lba, unsigned char *buf);
extern int disk_write(unsigned int lba, const unsigned char *buf);

static unsigned char fat_buf[512];
static unsigned f_part, f_fatbeg, f_clusbeg, f_rootbeg, f_rootclus;
static unsigned f_spc, f_nfats, f_fatsz, f_rootent;
static int f_type;              /* 16 oder 32 */

static unsigned frd16(const unsigned char *p){ return p[0] | (p[1]<<8); }
static unsigned frd32(const unsigned char *p){ return p[0] | (p[1]<<8) | (p[2]<<16) | ((unsigned)p[3]<<24); }
static void fwr16(unsigned char *p, unsigned v){ p[0]=v; p[1]=v>>8; }
static void fwr32(unsigned char *p, unsigned v){ p[0]=v; p[1]=v>>8; p[2]=v>>16; p[3]=v>>24; }

typedef struct { unsigned clus, size, dir_lba, dir_off; } FFILE;

int fat_mount(void){
    if (disk_read(0, fat_buf)) return -1;
    f_part = 0;
    if (frd16(fat_buf+11) != 512){                 /* kein VBR -> MBR */
        f_part = frd32(fat_buf + 0x1BE + 8);
        if (disk_read(f_part, fat_buf)) return -1;
    }
    if (frd16(fat_buf+11) != 512) return -2;        /* keine 512-Byte-Sektoren */
    f_spc    = fat_buf[13];
    unsigned rsvd = frd16(fat_buf+14);
    f_nfats  = fat_buf[16];
    f_rootent= frd16(fat_buf+17);
    unsigned tot16 = frd16(fat_buf+19);
    unsigned fsz16 = frd16(fat_buf+22);
    unsigned tot32 = frd32(fat_buf+32);
    unsigned fsz32 = frd32(fat_buf+36);
    f_rootclus = frd32(fat_buf+44);
    f_fatsz = fsz16 ? fsz16 : fsz32;
    unsigned tot = tot16 ? tot16 : tot32;
    f_fatbeg = f_part + rsvd;
    unsigned rootsec = ((f_rootent*32) + 511) / 512;
    f_rootbeg = f_fatbeg + f_nfats*f_fatsz;
    f_clusbeg = f_rootbeg + rootsec;
    unsigned datasec = tot - (rsvd + f_nfats*f_fatsz + rootsec);
    unsigned nclus = f_spc ? datasec / f_spc : 0;
    f_type = (nclus < 4085) ? 12 : (nclus < 65525) ? 16 : 32;
    if (f_type == 12) return -3;                   /* FAT12 nicht unterstützt */
    return 0;
}

static unsigned clus_lba(unsigned c){ return f_clusbeg + (c-2)*f_spc; }

static unsigned fat_get(unsigned c){
    if (f_type == 16){
        unsigned off = c*2;
        if (disk_read(f_fatbeg + off/512, fat_buf)) return 0x0FFFFFFF;
        return frd16(fat_buf + (off%512));
    } else {
        unsigned off = c*4;
        if (disk_read(f_fatbeg + off/512, fat_buf)) return 0x0FFFFFFF;
        return frd32(fat_buf + (off%512)) & 0x0FFFFFFF;
    }
}
static int fat_set(unsigned c, unsigned v){
    unsigned i, off = (f_type==16) ? c*2 : c*4;
    unsigned sec = off/512, o = off%512;
    for (i=0; i<f_nfats; i++){
        if (disk_read(f_fatbeg + i*f_fatsz + sec, fat_buf)) return -1;
        if (f_type==16) fwr16(fat_buf+o, v & 0xFFFF); else fwr32(fat_buf+o, v & 0x0FFFFFFF);
        if (disk_write(f_fatbeg + i*f_fatsz + sec, fat_buf)) return -1;
    }
    return 0;
}
static int is_eoc(unsigned c){ return (f_type==16) ? (c >= 0xFFF8) : (c >= 0x0FFFFFF8); }

/* Namen in 8.3-Form (11 Byte, Leerzeichen-gefüllt, Großbuchstaben) */
static void name83(const char *n, unsigned char *o){
    int i, j=0;
    for (i=0;i<11;i++) o[i]=' ';
    for (i=0; n[j] && n[j]!='.' && i<8; i++, j++){ char c=n[j]; if(c>='a'&&c<='z')c-=32; o[i]=c; }
    while (n[j] && n[j]!='.') j++;
    if (n[j]=='.') j++;
    for (i=8; n[j] && i<11; i++, j++){ char c=n[j]; if(c>='a'&&c<='z')c-=32; o[i]=c; }
}

/* Über alle Wurzelverzeichnis-Einträge iterieren; ruft cb(sector,offset) via
   Rückgabe: Treffer -> fülle *fp. Modus: 0=suchen name, 1=freien Eintrag suchen. */
static int root_scan(const unsigned char *want, FFILE *fp, int want_free){
    unsigned clus = f_rootclus, rootsec_i = 0;
    unsigned rootsec = ((f_rootent*32) + 511) / 512;
    for (;;){
        unsigned lba, nsec, s;
        if (f_type == 16){ lba = f_rootbeg + rootsec_i; nsec = 1; }
        else             { lba = clus_lba(clus);        nsec = f_spc; }
        for (s=0; s<nsec; s++){
            unsigned e;
            if (disk_read(lba+s, fat_buf)) return -1;
            for (e=0; e<512; e+=32){
                unsigned char *d = fat_buf + e;
                if (want_free){
                    if (d[0]==0x00 || d[0]==0xE5){ fp->dir_lba=lba+s; fp->dir_off=e; return 0; }
                } else {
                    if (d[0]==0x00) return 1;                 /* Ende */
                    if (d[0]==0xE5 || (d[0x0B]&0x0F)==0x0F) continue;
                    int k, ok=1;
                    for (k=0;k<11;k++) if (d[k]!=want[k]) { ok=0; break; }
                    if (ok){
                        fp->clus = (frd16(d+0x14)<<16) | frd16(d+0x1A);
                        fp->size = frd32(d+0x1C);
                        fp->dir_lba = lba+s; fp->dir_off = e;
                        return 0;
                    }
                }
            }
        }
        if (f_type == 16){ if (++rootsec_i >= rootsec) return want_free?1:1; }
        else { clus = fat_get(clus); if (is_eoc(clus)) return want_free?1:1; }
    }
}

int fat_open(const char *name, FFILE *fp){
    unsigned char w[11]; name83(name, w);
    return root_scan(w, fp, 0);        /* 0=gefunden, 1=nicht da, -1=Fehler */
}

int fat_read(FFILE *fp, unsigned char *out, unsigned maxlen){
    unsigned clus = fp->clus, got = 0, want = fp->size;
    if (want > maxlen) want = maxlen;
    while (got < want && !is_eoc(clus) && clus >= 2){
        unsigned s;
        for (s=0; s<f_spc && got<want; s++){
            unsigned i;
            if (disk_read(clus_lba(clus)+s, fat_buf)) return -1;
            for (i=0; i<512 && got<want; i++) out[got++] = fat_buf[i];
        }
        clus = fat_get(clus);
    }
    return (int)got;
}

static unsigned find_free_clus(void){
    unsigned c;
    for (c=2; c<0x0FFFFFF0; c++){ if (fat_get(c)==0) return c; }
    return 0;
}

static int write_dir(FFILE *fp, const unsigned char *name11){
    if (disk_read(fp->dir_lba, fat_buf)) return -1;
    unsigned char *d = fat_buf + fp->dir_off;
    int k; if (name11) for (k=0;k<11;k++) d[k]=name11[k];
    d[0x0B] = 0x20;                                 /* Archiv */
    fwr16(d+0x14, (fp->clus>>16)&0xFFFF);
    fwr16(d+0x1A, fp->clus&0xFFFF);
    fwr32(d+0x1C, fp->size);
    return disk_write(fp->dir_lba, fat_buf);
}

int fat_create(const char *name, FFILE *fp){
    unsigned char w[11]; name83(name, w);
    FFILE ex;
    if (fat_open(name, &ex) == 0){ *fp = ex; fp->size = 0; }   /* existiert: überschreiben */
    else {
        if (root_scan(0, fp, 1)) return -1;          /* freien Eintrag */
        fp->clus = 0; fp->size = 0;
    }
    unsigned c = find_free_clus();
    if (!c) return -1;
    if (fat_set(c, (f_type==16)?0xFFFF:0x0FFFFFFF)) return -1;  /* EOC */
    fp->clus = c;
    return write_dir(fp, w);
}

int fat_write(FFILE *fp, const unsigned char *data, unsigned len){
    unsigned clus = fp->clus, done = 0;
    unsigned cbytes = f_spc * 512;
    while (done < len){
        unsigned s;
        for (s=0; s<f_spc; s++){
            unsigned i;
            for (i=0; i<512; i++) fat_buf[i] = (done+i < len) ? data[done+i] : 0;
            if (disk_write(clus_lba(clus)+s, fat_buf)) return -1;
            done += 512;
            if (done >= len) break;
        }
        if (done < len){
            unsigned nc = find_free_clus();
            if (!nc) return -1;
            if (fat_set(clus, nc)) return -1;
            if (fat_set(nc, (f_type==16)?0xFFFF:0x0FFFFFFF)) return -1;
            clus = nc;
        }
    }
    fp->size = len;
    (void)cbytes;
    return write_dir(fp, 0);
}
`;

function fwLedCount() {
  return FW_HEADER + `
// Binär-Zähler auf den 6 LEDs
int main(void) {
    unsigned int c = 0;
    while (1) {
        GPIO_OUT = c & 0x3f;
        delay(800000);
        c++;
    }
    return 0;
}
`;
}

function fwButtons() {
  return FW_HEADER + `
// Taster spiegeln: S1 -> alle LEDs an, S2 -> Muster, sonst aus
int main(void) {
    while (1) {
        unsigned int b = GPIO_IN;        // Bit0 = S1, Bit1 = S2 (gedrückt = 1)
        if (b & 1)      GPIO_OUT = 0x3f;
        else if (b & 2) GPIO_OUT = 0x15;
        else            GPIO_OUT = 0x00;
    }
    return 0;
}
`;
}

function fwUartCount() {
  return FW_HEADER + `
// Zählt Ziffern 0-9 und sendet sie über UART (115200 Baud)
int main(void) {
    char c = '0';
    uart_puts("UART-Zaehler startet\\n");
    while (1) {
        uart_putc(c);
        uart_putc('\\n');
        if (++c > '9') c = '0';
        delay(3000000);
    }
    return 0;
}
`;
}

function fwSdBlock() {
  return FW_HEADER + `
// SD-Karte: Block 0 mit Muster schreiben, zurücklesen und prüfen.
// Ergebnis über UART; buffer[10] (= 0x0A bei Erfolg) auf die LEDs.
int main(void) {
    unsigned char buf[512];
    int i, ok = 1;
    uart_puts("SD-Test startet\\n");
    if (sd_init()) { uart_puts("Init fehlgeschlagen\\n"); GPIO_OUT = 0x20; while (1) { } }
    uart_puts("Karte bereit\\n");
    for (i = 0; i < 512; i++) buf[i] = (unsigned char)i;
    if (sd_write_block(0, buf)) { uart_puts("Schreiben fehlgeschlagen\\n"); GPIO_OUT = 0x21; while (1) { } }
    for (i = 0; i < 512; i++) buf[i] = 0;
    if (sd_read_block(0, buf)) { uart_puts("Lesen fehlgeschlagen\\n"); GPIO_OUT = 0x22; while (1) { } }
    for (i = 0; i < 512; i++) if (buf[i] != (unsigned char)i) ok = 0;
    uart_puts(ok ? "Roundtrip OK\\n" : "Daten falsch\\n");
    GPIO_OUT = buf[10] & 0x3f;     // = 0x0A bei Erfolg
    while (1) { }
    return 0;
}
`;
}

// Minimale Laufzeitroutinen: die PicoRV32 hat kein Hardware-Mul/Div und es wird
// keine libgcc gelinkt. Deckt die vom Compiler erzeugten Aufrufe im FAT-Code ab.
const RT_C = `
void *memcpy(void *d, const void *s, unsigned n){ unsigned char *a=d; const unsigned char *b=s; while(n--) *a++=*b++; return d; }
unsigned __mulsi3(unsigned a, unsigned b){ unsigned r=0; while(b){ if(b&1) r+=a; a<<=1; b>>=1; } return r; }
unsigned __udivsi3(unsigned a, unsigned b){ unsigned q=0,r=0; int i; if(!b) return 0; for(i=31;i>=0;i--){ r=(r<<1)|((a>>i)&1); if(r>=b){ r-=b; q|=1u<<i; } } return q; }
unsigned __umodsi3(unsigned a, unsigned b){ unsigned r=0; int i; if(!b) return 0; for(i=31;i>=0;i--){ r=(r<<1)|((a>>i)&1); if(r>=b) r-=b; } return r; }
`;

// RISC-V-Terminal: UART-Eingabe -> HDMI-Textbildschirm (Video-RAM 0x03000000),
// mit Cursor, Zeilenumbruch, Scrollen und Echo. Großbuchstaben-Font.
const TERM_C = `
#define UART_TX (*(volatile unsigned int*)0x02000008)
#define UART_ST (*(volatile unsigned int*)0x0200000C)
#define UART_RX (*(volatile unsigned int*)0x02000014)
#define PS2     (*(volatile unsigned int*)0x02000018)   /* bit8=Scancode da, [7:0]=Scancode */
#define LEDR    (*(volatile unsigned int*)0x02000000)
static volatile unsigned char *const VRAM = (volatile unsigned char*)0x03000000;
#define COLS 80
#define ROWS 60
static unsigned char scr[ROWS*COLS];
static int cr, cc;

static void uart_putc(char c){ while(UART_ST & 1){} UART_TX=(unsigned char)c; }
static void uart_puts(const char*s){ while(*s) uart_putc(*s++); }

/* PS/2-Scancode-Satz 2 -> ASCII (Großbuchstaben, da Font nur Großbuchstaben) */
static const unsigned char sctab[256] = {
  [0x1C]='A',[0x32]='B',[0x21]='C',[0x23]='D',[0x24]='E',[0x2B]='F',[0x34]='G',
  [0x33]='H',[0x43]='I',[0x3B]='J',[0x42]='K',[0x4B]='L',[0x3A]='M',[0x31]='N',
  [0x44]='O',[0x4D]='P',[0x15]='Q',[0x2D]='R',[0x1B]='S',[0x2C]='T',[0x3C]='U',
  [0x2A]='V',[0x1D]='W',[0x22]='X',[0x35]='Y',[0x1A]='Z',
  [0x16]='1',[0x1E]='2',[0x26]='3',[0x25]='4',[0x2E]='5',[0x36]='6',[0x3D]='7',
  [0x3E]='8',[0x46]='9',[0x45]='0',[0x29]=' ',[0x5A]='\\r',[0x66]=8,[0x4E]='-',[0x49]='.'
};
static int ps2_brk = 0;
static int ps2_getc(void){           /* ASCII oder -1 */
    unsigned v = PS2;
    if(!(v & 0x100)) return -1;
    unsigned sc = v & 0xFF;
    if(sc==0xF0){ ps2_brk=1; return -1; }     /* Break-Präfix */
    if(ps2_brk){ ps2_brk=0; return -1; }      /* Taste losgelassen -> ignorieren */
    return sctab[sc] ? sctab[sc] : -1;
}

static void cell(int r,int c,unsigned char ch){ scr[r*COLS+c]=ch; VRAM[r*COLS+c]=ch; }
static void clear(void){ int i; for(i=0;i<ROWS*COLS;i++){ scr[i]=' '; VRAM[i]=' '; } cr=0; cc=0; }
static void scroll(void){
    int i;
    for(i=0;i<(ROWS-1)*COLS;i++){ scr[i]=scr[i+COLS]; VRAM[i]=scr[i]; }
    for(i=(ROWS-1)*COLS;i<ROWS*COLS;i++){ scr[i]=' '; VRAM[i]=' '; }
}
static void newline(void){ cc=0; if(++cr>=ROWS){ cr=ROWS-1; scroll(); } }
static void putscreen(unsigned char ch){
    if(ch=='\\r'){ newline(); return; }
    if(ch=='\\n'){ return; }
    if(ch==8){ if(cc>0){ cc--; cell(cr,cc,' '); } return; }
    if(ch<32||ch>126) return;
    if(ch>='a'&&ch<='z') ch-=32;           /* Font nur Großbuchstaben */
    cell(cr,cc,ch);
    if(++cc>=COLS) newline();
}

int main(void){
    const char *banner="NANOSIPEED RISC-V TERMINAL";
    int i=0;
    clear();
    while(banner[i]){ putscreen((unsigned char)banner[i]); i++; }
    newline(); putscreen('>'); putscreen(' ');
    uart_puts("PS/2-Tastatur oder UART tippen\\r\\n");
    for(;;){
        int c = -1;
        if((UART_ST>>1)&1) c = UART_RX & 0xff;   /* UART-Eingabe */
        else c = ps2_getc();                     /* PS/2-Tastatur */
        if(c < 0) continue;
        LEDR = cr & 0x3f;
        uart_putc((char)c);                       /* Echo über UART */
        if(c=='\\r') uart_putc('\\n');
        putscreen((unsigned char)c);
        if(c=='\\r'){ putscreen('>'); putscreen(' '); }
    }
    return 0;
}
`;

function fwTerminal() { return RT_C + TERM_C; }

// Z80-Emulator (eigene Implementierung des offenen Z80-Befehlssatzes). Führt
// Z80-Code aus Z80-Speicher aus; der ZX80-Bildspeicher wird in den HDMI-Video-RAM
// kopiert. Breiter Kern (Hauptbefehle, ALU, Sprünge, Stack, CB-Präfix); IX/IY/ED
// nur teilweise. Das ZX80-ROM ist urheberrechtlich geschützt und NICHT enthalten
// – hier läuft ein eigenes Testprogramm; ersetze z80rom[] durch deinen Dump.
const Z80_C = `
/* Z80-Speicher: ROM-Bereich (4K beschreibbar, gespiegelt bis 0x3FFF) + RAM
   (16K ab 0x4000). z80rombuf füllt die Firmware – aus dem eingebauten Test-
   programm ODER aus dem virtuellen Datenspeicher (seriell/SD). */
static unsigned char z80ram[16384];
unsigned char z80rombuf[4096];

/* Port-IO (Tastatur usw.): von der jeweiligen Maschinen-Firmware definiert.
   z80_in/z80_out bekommen die volle 16-Bit-Portadresse (A auf A8..A15). */
unsigned z80_in(unsigned port);
void z80_out(unsigned port, unsigned v);

static unsigned char rd8(unsigned a){
    a &= 0xFFFF;
    if (a < 0x4000) return z80rombuf[a & 0x0FFF];
    return z80ram[(a - 0x4000) & 0x3FFF];
}
static void wr8(unsigned a, unsigned v){
    a &= 0xFFFF;
    if (a >= 0x4000) z80ram[(a - 0x4000) & 0x3FFF] = v & 0xFF;
}
static unsigned rd16(unsigned a){ return rd8(a) | (rd8(a+1)<<8); }
static void wr16(unsigned a, unsigned v){ wr8(a, v); wr8(a+1, v>>8); }

/* Register */
static unsigned RA,RF,RB,RC,RD,RE,RH,RL, RA2,RF2,RB2,RC2,RD2,RE2,RH2,RL2;
static unsigned RIX,RIY,RSP,RPC; static int Zhalt, Ziff;
#define FC 0x01
#define FN 0x02
#define FP 0x04
#define FH 0x10
#define FZ 0x40
#define FS 0x80
static unsigned HL(void){return (RH<<8)|RL;} static void sHL(unsigned v){RH=(v>>8)&0xFF;RL=v&0xFF;}
static unsigned DE(void){return (RD<<8)|RE;} static void sDE(unsigned v){RD=(v>>8)&0xFF;RE=v&0xFF;}
static unsigned BC(void){return (RB<<8)|RC;} static void sBC(unsigned v){RB=(v>>8)&0xFF;RC=v&0xFF;}
static int parity(unsigned v){ v&=0xFF; v^=v>>4; v^=v>>2; v^=v>>1; return (v&1)?0:FP; }
static void szp(unsigned r){ r&=0xFF; RF=(RF&FC)|(r?0:FZ)|(r&FS)|parity(r); }

static unsigned rrd(int i){ switch(i){case 0:return RB;case 1:return RC;case 2:return RD;case 3:return RE;
    case 4:return RH;case 5:return RL;case 6:return rd8(HL());default:return RA;} }
static void rwr(int i,unsigned v){ v&=0xFF; switch(i){case 0:RB=v;break;case 1:RC=v;break;case 2:RD=v;break;
    case 3:RE=v;break;case 4:RH=v;break;case 5:RL=v;break;case 6:wr8(HL(),v);break;default:RA=v;} }

static void alu(int op, unsigned v){
    unsigned a=RA, r; v&=0xFF;
    switch(op){
    case 0: r=a+v; RF=(r&0xFF?0:FZ)|(r&FS)|((r>>8)&FC)|(((a^v^r)&0x10)?FH:0)|((((a^v^0x80)&(a^r))&0x80)?FP:0); RA=r&0xFF; break; /* ADD */
    case 1: r=a+v+(RF&FC); RF=(r&0xFF?0:FZ)|(r&FS)|((r>>8)&FC)|(((a^v^r)&0x10)?FH:0)|((((a^v^0x80)&(a^r))&0x80)?FP:0); RA=r&0xFF; break; /* ADC */
    case 2: r=a-v; RF=FN|(r&0xFF?0:FZ)|(r&FS)|((r>>8)&FC?FC:0)|(((a^v^r)&0x10)?FH:0)|((((a^v)&(a^r))&0x80)?FP:0); RA=r&0xFF; break; /* SUB */
    case 3: r=a-v-(RF&FC); RF=FN|(r&0xFF?0:FZ)|(r&FS)|((r>>8)&0x100?FC:0)|(((a^v^r)&0x10)?FH:0)|((((a^v)&(a^r))&0x80)?FP:0); RA=r&0xFF; break; /* SBC */
    case 4: RA=a&v; RF=(RA?0:FZ)|(RA&FS)|FH|parity(RA); break; /* AND */
    case 5: RA=a^v; RF=(RA?0:FZ)|(RA&FS)|parity(RA); break; /* XOR */
    case 6: RA=a|v; RF=(RA?0:FZ)|(RA&FS)|parity(RA); break; /* OR */
    case 7: r=a-v; RF=FN|(r&0xFF?0:FZ)|(r&FS)|((r>>8)&0x100?FC:0)|(((a^v^r)&0x10)?FH:0)|((((a^v)&(a^r))&0x80)?FP:0); break; /* CP */
    }
}
static unsigned inc8(unsigned v){ v=(v+1)&0xFF; RF=(RF&FC)|(v?0:FZ)|(v&FS)|((v&0x0F)==0?FH:0)|(v==0x80?FP:0); return v; }
static unsigned dec8(unsigned v){ v=(v-1)&0xFF; RF=(RF&FC)|FN|(v?0:FZ)|(v&FS)|((v&0x0F)==0x0F?FH:0)|(v==0x7F?FP:0); return v; }
static void push(unsigned v){ RSP=(RSP-2)&0xFFFF; wr16(RSP,v); }
static unsigned pop(void){ unsigned v=rd16(RSP); RSP=(RSP+2)&0xFFFF; return v; }
static int cond(int c){ switch(c){case 0:return !(RF&FZ);case 1:return RF&FZ;case 2:return !(RF&FC);
    case 3:return RF&FC;case 4:return !(RF&FP);case 5:return RF&FP;case 6:return !(RF&FS);default:return RF&FS;} }

static void cb(void){
    unsigned op=rd8(RPC++); int r=op&7; unsigned v=rrd(r), res; int bit=(op>>3)&7;
    if(op<0x40){ /* Rotationen/Shifts */
        switch(op>>3){
        case 0: res=((v<<1)|(v>>7))&0xFF; RF=(v>>7)&FC; break;            /* RLC */
        case 1: res=((v>>1)|(v<<7))&0xFF; RF=v&FC; break;                 /* RRC */
        case 2: res=((v<<1)|(RF&FC))&0xFF; RF=(v>>7)&FC; break;           /* RL */
        case 3: res=((v>>1)|((RF&FC)<<7))&0xFF; RF=v&FC; break;           /* RR */
        case 4: res=(v<<1)&0xFF; RF=(v>>7)&FC; break;                     /* SLA */
        case 5: res=((v>>1)|(v&0x80))&0xFF; RF=v&FC; break;               /* SRA */
        case 6: res=((v<<1)|1)&0xFF; RF=(v>>7)&FC; break;                 /* SLL */
        default: res=(v>>1)&0xFF; RF=v&FC; break;                         /* SRL */
        }
        RF|=(res?0:FZ)|(res&FS)|parity(res); rwr(r,res);
    } else if(op<0x80){ /* BIT */
        RF=(RF&FC)|FH|((v&(1<<bit))?0:FZ);
    } else if(op<0xC0){ rwr(r, v&~(1<<bit)); }   /* RES */
    else { rwr(r, v|(1<<bit)); }                 /* SET */
}

/* Ein Befehl; liefert grob die Taktzahl (hier nicht genutzt). */
static void z80_step(void){
    unsigned op, t; int d;
    if(Zhalt) return;
    op=rd8(RPC++);
    if(op>=0x40 && op<0x80){ if(op==0x76){Zhalt=1;return;} rwr((op>>3)&7, rrd(op&7)); return; } /* LD r,r' / HALT */
    if(op>=0x80 && op<0xC0){ alu((op>>3)&7, rrd(op&7)); return; }                                /* ALU A,r */
    switch(op){
    case 0x00: break;                                           /* NOP */
    case 0x01: sBC(rd16(RPC)); RPC+=2; break;                   /* LD BC,nn */
    case 0x11: sDE(rd16(RPC)); RPC+=2; break;                   /* LD DE,nn */
    case 0x21: sHL(rd16(RPC)); RPC+=2; break;                   /* LD HL,nn */
    case 0x31: RSP=rd16(RPC); RPC+=2; break;                    /* LD SP,nn */
    case 0x02: wr8(BC(),RA); break;                             /* LD (BC),A */
    case 0x12: wr8(DE(),RA); break;                             /* LD (DE),A */
    case 0x0A: RA=rd8(BC()); break;                             /* LD A,(BC) */
    case 0x1A: RA=rd8(DE()); break;                             /* LD A,(DE) */
    case 0x22: wr16(rd16(RPC),HL()); RPC+=2; break;             /* LD (nn),HL */
    case 0x2A: sHL(rd16(rd16(RPC))); RPC+=2; break;             /* LD HL,(nn) */
    case 0x32: wr8(rd16(RPC),RA); RPC+=2; break;                /* LD (nn),A */
    case 0x3A: RA=rd8(rd16(RPC)); RPC+=2; break;                /* LD A,(nn) */
    case 0x06: RB=rd8(RPC++); break; case 0x0E: RC=rd8(RPC++); break;
    case 0x16: RD=rd8(RPC++); break; case 0x1E: RE=rd8(RPC++); break;
    case 0x26: RH=rd8(RPC++); break; case 0x2E: RL=rd8(RPC++); break;
    case 0x36: wr8(HL(),rd8(RPC++)); break; case 0x3E: RA=rd8(RPC++); break; /* LD r,n */
    case 0x03: sBC(BC()+1); break; case 0x13: sDE(DE()+1); break;
    case 0x23: sHL(HL()+1); break; case 0x33: RSP=(RSP+1)&0xFFFF; break;      /* INC rr */
    case 0x0B: sBC(BC()-1); break; case 0x1B: sDE(DE()-1); break;
    case 0x2B: sHL(HL()-1); break; case 0x3B: RSP=(RSP-1)&0xFFFF; break;      /* DEC rr */
    case 0x04: RB=inc8(RB); break; case 0x0C: RC=inc8(RC); break;
    case 0x14: RD=inc8(RD); break; case 0x1C: RE=inc8(RE); break;
    case 0x24: RH=inc8(RH); break; case 0x2C: RL=inc8(RL); break;
    case 0x34: wr8(HL(),inc8(rd8(HL()))); break; case 0x3C: RA=inc8(RA); break;
    case 0x05: RB=dec8(RB); break; case 0x0D: RC=dec8(RC); break;
    case 0x15: RD=dec8(RD); break; case 0x1D: RE=dec8(RE); break;
    case 0x25: RH=dec8(RH); break; case 0x2D: RL=dec8(RL); break;
    case 0x35: wr8(HL(),dec8(rd8(HL()))); break; case 0x3D: RA=dec8(RA); break;
    case 0x09: t=HL()+BC(); RF=(RF&~(FN|FC))|((t>>16)&FC); sHL(t); break;     /* ADD HL,rr */
    case 0x19: t=HL()+DE(); RF=(RF&~(FN|FC))|((t>>16)&FC); sHL(t); break;
    case 0x29: t=HL()+HL(); RF=(RF&~(FN|FC))|((t>>16)&FC); sHL(t); break;
    case 0x39: t=HL()+RSP; RF=(RF&~(FN|FC))|((t>>16)&FC); sHL(t); break;
    case 0x07: RA=((RA<<1)|(RA>>7))&0xFF; RF=(RF&~(FN|FH|FC))|(RA&FC); break; /* RLCA */
    case 0x0F: t=RA&1; RA=((RA>>1)|(t<<7))&0xFF; RF=(RF&~(FN|FH|FC))|t; break;/* RRCA */
    case 0x17: t=(RA>>7)&1; RA=((RA<<1)|(RF&FC))&0xFF; RF=(RF&~(FN|FH|FC))|t; break; /* RLA */
    case 0x1F: t=RA&1; RA=((RA>>1)|((RF&FC)<<7))&0xFF; RF=(RF&~(FN|FH|FC))|t; break; /* RRA */
    case 0x2F: RA^=0xFF; RF|=FN|FH; break;                      /* CPL */
    case 0x37: RF=(RF&~(FN|FH))|FC; break;                      /* SCF */
    case 0x3F: RF=(RF&~FN)|((RF&FC)?FH:0)^FC; RF^=FC; break;    /* CCF (grob) */
    case 0xC3: RPC=rd16(RPC); break;                            /* JP nn */
    case 0xE9: RPC=HL(); break;                                 /* JP (HL) */
    case 0xC2: case 0xCA: case 0xD2: case 0xDA: case 0xE2: case 0xEA: case 0xF2: case 0xFA:
        t=rd16(RPC); RPC+=2; if(cond((op>>3)&7)) RPC=t; break;  /* JP cc,nn */
    case 0x18: d=(signed char)rd8(RPC++); RPC=(RPC+d)&0xFFFF; break; /* JR e */
    case 0x20: case 0x28: case 0x30: case 0x38:
        d=(signed char)rd8(RPC++); if(cond((op>>3)&3)) RPC=(RPC+d)&0xFFFF; break; /* JR cc,e */
    case 0x10: d=(signed char)rd8(RPC++); RB=(RB-1)&0xFF; if(RB) RPC=(RPC+d)&0xFFFF; break; /* DJNZ */
    case 0xCD: t=rd16(RPC); RPC+=2; push(RPC); RPC=t; break;    /* CALL nn */
    case 0xC4: case 0xCC: case 0xD4: case 0xDC: case 0xE4: case 0xEC: case 0xF4: case 0xFC:
        t=rd16(RPC); RPC+=2; if(cond((op>>3)&7)){ push(RPC); RPC=t; } break; /* CALL cc,nn */
    case 0xC9: RPC=pop(); break;                                /* RET */
    case 0xC0: case 0xC8: case 0xD0: case 0xD8: case 0xE0: case 0xE8: case 0xF0: case 0xF8:
        if(cond((op>>3)&7)) RPC=pop(); break;                   /* RET cc */
    case 0xC5: push(BC()); break; case 0xD5: push(DE()); break;
    case 0xE5: push(HL()); break; case 0xF5: push((RA<<8)|RF); break; /* PUSH */
    case 0xC1: sBC(pop()); break; case 0xD1: sDE(pop()); break;
    case 0xE1: sHL(pop()); break; case 0xF1: t=pop(); RA=(t>>8)&0xFF; RF=t&0xFF; break; /* POP */
    case 0xEB: t=DE(); sDE(HL()); sHL(t); break;                /* EX DE,HL */
    case 0x08: t=RA;RA=RA2;RA2=t; t=RF;RF=RF2;RF2=t; break;     /* EX AF,AF' */
    case 0xD9: t=RB;RB=RB2;RB2=t;t=RC;RC=RC2;RC2=t;t=RD;RD=RD2;RD2=t;t=RE;RE=RE2;RE2=t;
               t=RH;RH=RH2;RH2=t;t=RL;RL=RL2;RL2=t; break;      /* EXX */
    case 0xE3: t=rd16(RSP); wr16(RSP,HL()); sHL(t); break;      /* EX (SP),HL */
    case 0xC6: alu(0,rd8(RPC++)); break; case 0xCE: alu(1,rd8(RPC++)); break;
    case 0xD6: alu(2,rd8(RPC++)); break; case 0xDE: alu(3,rd8(RPC++)); break;
    case 0xE6: alu(4,rd8(RPC++)); break; case 0xEE: alu(5,rd8(RPC++)); break;
    case 0xF6: alu(6,rd8(RPC++)); break; case 0xFE: alu(7,rd8(RPC++)); break; /* ALU A,n */
    case 0xC7: case 0xCF: case 0xD7: case 0xDF: case 0xE7: case 0xEF: case 0xF7: case 0xFF:
        push(RPC); RPC=op&0x38; break;                          /* RST */
    case 0xF3: Ziff=0; break; case 0xFB: Ziff=1; break;         /* DI/EI */
    case 0xF9: RSP=HL(); break;                                 /* LD SP,HL */
    case 0xCB: cb(); break;                                     /* CB-Präfix */
    case 0xD3: { unsigned n=rd8(RPC++); z80_out((RA<<8)|n, RA); break; }    /* OUT (n),A */
    case 0xDB: { unsigned n=rd8(RPC++); RA=z80_in((RA<<8)|n)&0xFF; break; } /* IN A,(n) */
    case 0xED: { unsigned e=rd8(RPC++);                         /* ED (teilweise) */
        if(e==0x43){ wr16(rd16(RPC),BC()); RPC+=2; }
        else if(e==0x53){ wr16(rd16(RPC),DE()); RPC+=2; }
        else if(e==0x4B){ sBC(rd16(rd16(RPC))); RPC+=2; }
        else if(e==0x5B){ sDE(rd16(rd16(RPC))); RPC+=2; }
        else if(e==0x44){ t=0-RA; RF=FN|((t&0xFF)?0:FZ)|(t&FS)|(RA?FC:0); RA=t&0xFF; } /* NEG */
        else if(e==0xB0){ do{ wr8(DE(),rd8(HL())); sHL(HL()+1); sDE(DE()+1); sBC(BC()-1);}while(BC()); } /* LDIR */
        else if((e&0xC7)==0x40){ int r=(e>>3)&7; unsigned val=z80_in(BC())&0xFF; szp(val); if(r!=6) rwr(r,val); } /* IN r,(C) */
        else if((e&0xC7)==0x41){ int r=(e>>3)&7; z80_out(BC(), (r==6)?0:rrd(r)); }                        /* OUT (C),r */
        else if(e==0x56||e==0x5E||e==0x46){ } /* IM x */
        break; }
    case 0xDD: case 0xFD: {                                     /* IX/IY (teilweise) */
        unsigned *IR=(op==0xDD)?&RIX:&RIY; unsigned e=rd8(RPC++);
        if(e==0x21){ *IR=rd16(RPC); RPC+=2; }
        else if(e==0x23){ *IR=(*IR+1)&0xFFFF; }
        else if(e==0x2B){ *IR=(*IR-1)&0xFFFF; }
        else if(e==0x36){ d=(signed char)rd8(RPC++); t=rd8(RPC++); wr8((*IR+d)&0xFFFF,t); }
        else if(e==0x7E){ d=(signed char)rd8(RPC++); RA=rd8((*IR+d)&0xFFFF); }
        else if(e==0x77){ d=(signed char)rd8(RPC++); wr8((*IR+d)&0xFFFF,RA); }
        else if(e==0xE5){ push(*IR); } else if(e==0xE1){ *IR=pop(); }
        break; }
    default: break;
    }
}
static void z80_reset(void){ RA=RF=RB=RC=RD=RE=RH=RL=0; RSP=0xFFFF; RPC=0; Zhalt=0; Ziff=0; }
static void z80_run(long n){ while(n-- > 0 && !Zhalt) z80_step(); }
`;

// 6502/6510-Emulator (eigene Implementierung des offenen Befehlssatzes) für den
// C64. Eigenes Testprogramm statt des geschützten C64-ROMs; ersetze c64prog[]
// und die Reset-Vektor-Behandlung durch deine KERNAL/BASIC-Dumps. Der
// C64-Bildspeicher (0x0400, Screen-Codes) wird in den HDMI-Video-RAM umgesetzt.
const M6502_C = `
#ifndef M6502_RAM
#define M6502_RAM 16384                 /* Arbeitsspeicher 0x0000.. (konfigurierbar) */
#endif
static unsigned char c64ram[M6502_RAM]; /* 0x0000.. (enthält Bildspeicher 0x0400) */
/* Programm/ROM ab 0xE000 (8 KiB, beschreibbar – für den virtuellen Datenspeicher
   ladbar). Die Firmware füllt m6502rombuf (aus eigenem Programm oder von Seriell/
   SD). Reset-Vektor 0xFFFC/FD -> 0xE000. */
unsigned char m6502rombuf[8192];

/* Maschinenspezifische IO (Tastatur usw.): von der jeweiligen Firmware definiert.
   mach_rd liefert 1 und *out, wenn die Adresse behandelt wird. */
int mach_rd(unsigned a, unsigned *out);
void mach_wr(unsigned a, unsigned v);

static unsigned m_rd(unsigned a){
    a&=0xFFFF;
    if(a<M6502_RAM) return c64ram[a];
    { unsigned o; if(mach_rd(a,&o)) return o&0xFF; }   /* IO (z. B. Tastatur) */
    if(a==0xFFFC) return 0x00;              /* Reset-Vektor -> 0xE000 */
    if(a==0xFFFD) return 0xE0;
    if(a>=0xE000) return m6502rombuf[a-0xE000];
    return 0x00;
}
static void m_wr(unsigned a, unsigned v){ a&=0xFFFF; if(a<M6502_RAM){ c64ram[a]=v&0xFF; return; } mach_wr(a,v); }
static unsigned m_rd16(unsigned a){ return m_rd(a)|(m_rd((a&0xFF00)|((a+1)&0xFF))<<8); }

static unsigned mA,mX,mY,mSP,mPC,mP;
#define PC_C 0x01
#define PC_Z 0x02
#define PC_I 0x04
#define PC_D 0x08
#define PC_B 0x10
#define PC_V 0x40
#define PC_N 0x80
static void setnz(unsigned v){ v&=0xFF; mP=(mP&~(PC_N|PC_Z))|(v?0:PC_Z)|(v&PC_N); }
static void mpush(unsigned v){ m_wr(0x100|mSP, v); mSP=(mSP-1)&0xFF; }
static unsigned mpull(void){ mSP=(mSP+1)&0xFF; return m_rd(0x100|mSP); }
/* Adressierungsarten (liefern effektive Adresse) */
static unsigned ea_imm(void){ return mPC++; }
static unsigned ea_zp(void){ return m_rd(mPC++); }
static unsigned ea_zpx(void){ return (m_rd(mPC++)+mX)&0xFF; }
static unsigned ea_zpy(void){ return (m_rd(mPC++)+mY)&0xFF; }
static unsigned ea_abs(void){ unsigned a=m_rd16(mPC); mPC+=2; return a; }
static unsigned ea_absx(void){ return (ea_abs()+mX)&0xFFFF; }
static unsigned ea_absy(void){ return (ea_abs()+mY)&0xFFFF; }
static unsigned ea_indx(void){ unsigned z=(m_rd(mPC++)+mX)&0xFF; return m_rd(z)|(m_rd((z+1)&0xFF)<<8); }
static unsigned ea_indy(void){ unsigned z=m_rd(mPC++); unsigned b=m_rd(z)|(m_rd((z+1)&0xFF)<<8); return (b+mY)&0xFFFF; }

static void adc(unsigned v){ unsigned r=mA+(v&0xFF)+(mP&PC_C);
    mP=(mP&~(PC_C|PC_V|PC_N|PC_Z))|((r>0xFF)?PC_C:0)
       |(((~(mA^v)&(mA^r))&0x80)?PC_V:0)|((r&0xFF)?0:PC_Z)|(r&PC_N); mA=r&0xFF; }
static void sbc(unsigned v){ adc((~v)&0xFF); }
static void cmp(unsigned reg, unsigned v){ unsigned r=reg-(v&0xFF);
    mP=(mP&~(PC_C|PC_N|PC_Z))|((reg>=(v&0xFF))?PC_C:0)|((r&0xFF)?0:PC_Z)|(r&PC_N); }
static unsigned asl(unsigned v){ mP=(mP&~PC_C)|((v>>7)&1); v=(v<<1)&0xFF; setnz(v); return v; }
static unsigned lsr(unsigned v){ mP=(mP&~PC_C)|(v&1); v=(v>>1)&0xFF; setnz(v); return v; }
static unsigned rol(unsigned v){ unsigned c=mP&PC_C; mP=(mP&~PC_C)|((v>>7)&1); v=((v<<1)|c)&0xFF; setnz(v); return v; }
static unsigned ror(unsigned v){ unsigned c=(mP&PC_C)<<7; mP=(mP&~PC_C)|(v&1); v=((v>>1)|c)&0xFF; setnz(v); return v; }
static void br(int t){ signed char d=(signed char)m_rd(mPC++); if(t) mPC=(mPC+d)&0xFFFF; }

static void m6502_reset(void){ mA=mX=mY=0; mSP=0xFD; mP=PC_I|0x20; mPC=m_rd16(0xFFFC); }

static void m6502_step(void){
    unsigned op=m_rd(mPC++), a, v;
    switch(op){
    case 0xA9: mA=m_rd(ea_imm()); setnz(mA); break;
    case 0xA5: mA=m_rd(ea_zp()); setnz(mA); break;
    case 0xB5: mA=m_rd(ea_zpx()); setnz(mA); break;
    case 0xAD: mA=m_rd(ea_abs()); setnz(mA); break;
    case 0xBD: mA=m_rd(ea_absx()); setnz(mA); break;
    case 0xB9: mA=m_rd(ea_absy()); setnz(mA); break;
    case 0xA1: mA=m_rd(ea_indx()); setnz(mA); break;
    case 0xB1: mA=m_rd(ea_indy()); setnz(mA); break;
    case 0xA2: mX=m_rd(ea_imm()); setnz(mX); break;
    case 0xA6: mX=m_rd(ea_zp()); setnz(mX); break;
    case 0xB6: mX=m_rd(ea_zpy()); setnz(mX); break;
    case 0xAE: mX=m_rd(ea_abs()); setnz(mX); break;
    case 0xBE: mX=m_rd(ea_absy()); setnz(mX); break;
    case 0xA0: mY=m_rd(ea_imm()); setnz(mY); break;
    case 0xA4: mY=m_rd(ea_zp()); setnz(mY); break;
    case 0xB4: mY=m_rd(ea_zpx()); setnz(mY); break;
    case 0xAC: mY=m_rd(ea_abs()); setnz(mY); break;
    case 0xBC: mY=m_rd(ea_absx()); setnz(mY); break;
    case 0x85: m_wr(ea_zp(),mA); break;   case 0x95: m_wr(ea_zpx(),mA); break;
    case 0x8D: m_wr(ea_abs(),mA); break;  case 0x9D: m_wr(ea_absx(),mA); break;
    case 0x99: m_wr(ea_absy(),mA); break; case 0x81: m_wr(ea_indx(),mA); break;
    case 0x91: m_wr(ea_indy(),mA); break;
    case 0x86: m_wr(ea_zp(),mX); break;   case 0x96: m_wr(ea_zpy(),mX); break;
    case 0x8E: m_wr(ea_abs(),mX); break;
    case 0x84: m_wr(ea_zp(),mY); break;   case 0x94: m_wr(ea_zpx(),mY); break;
    case 0x8C: m_wr(ea_abs(),mY); break;
    case 0xAA: mX=mA; setnz(mX); break;   case 0xA8: mY=mA; setnz(mY); break;
    case 0x8A: mA=mX; setnz(mA); break;   case 0x98: mA=mY; setnz(mA); break;
    case 0xBA: mX=mSP; setnz(mX); break;  case 0x9A: mSP=mX; break;
    case 0x48: mpush(mA); break;          case 0x68: mA=mpull(); setnz(mA); break;
    case 0x08: mpush(mP|PC_B); break;     case 0x28: mP=(mpull()&~PC_B)|0x20; break;
    case 0x29: mA&=m_rd(ea_imm()); setnz(mA); break;
    case 0x25: mA&=m_rd(ea_zp()); setnz(mA); break;
    case 0x35: mA&=m_rd(ea_zpx()); setnz(mA); break;
    case 0x2D: mA&=m_rd(ea_abs()); setnz(mA); break;
    case 0x3D: mA&=m_rd(ea_absx()); setnz(mA); break;
    case 0x39: mA&=m_rd(ea_absy()); setnz(mA); break;
    case 0x21: mA&=m_rd(ea_indx()); setnz(mA); break;
    case 0x31: mA&=m_rd(ea_indy()); setnz(mA); break;
    case 0x09: mA|=m_rd(ea_imm()); setnz(mA); break;
    case 0x05: mA|=m_rd(ea_zp()); setnz(mA); break;
    case 0x15: mA|=m_rd(ea_zpx()); setnz(mA); break;
    case 0x0D: mA|=m_rd(ea_abs()); setnz(mA); break;
    case 0x1D: mA|=m_rd(ea_absx()); setnz(mA); break;
    case 0x19: mA|=m_rd(ea_absy()); setnz(mA); break;
    case 0x01: mA|=m_rd(ea_indx()); setnz(mA); break;
    case 0x11: mA|=m_rd(ea_indy()); setnz(mA); break;
    case 0x49: mA^=m_rd(ea_imm()); setnz(mA); break;
    case 0x45: mA^=m_rd(ea_zp()); setnz(mA); break;
    case 0x55: mA^=m_rd(ea_zpx()); setnz(mA); break;
    case 0x4D: mA^=m_rd(ea_abs()); setnz(mA); break;
    case 0x5D: mA^=m_rd(ea_absx()); setnz(mA); break;
    case 0x59: mA^=m_rd(ea_absy()); setnz(mA); break;
    case 0x41: mA^=m_rd(ea_indx()); setnz(mA); break;
    case 0x51: mA^=m_rd(ea_indy()); setnz(mA); break;
    case 0x69: adc(m_rd(ea_imm())); break; case 0x65: adc(m_rd(ea_zp())); break;
    case 0x75: adc(m_rd(ea_zpx())); break; case 0x6D: adc(m_rd(ea_abs())); break;
    case 0x7D: adc(m_rd(ea_absx())); break; case 0x79: adc(m_rd(ea_absy())); break;
    case 0x61: adc(m_rd(ea_indx())); break; case 0x71: adc(m_rd(ea_indy())); break;
    case 0xE9: sbc(m_rd(ea_imm())); break; case 0xE5: sbc(m_rd(ea_zp())); break;
    case 0xF5: sbc(m_rd(ea_zpx())); break; case 0xED: sbc(m_rd(ea_abs())); break;
    case 0xFD: sbc(m_rd(ea_absx())); break; case 0xF9: sbc(m_rd(ea_absy())); break;
    case 0xE1: sbc(m_rd(ea_indx())); break; case 0xF1: sbc(m_rd(ea_indy())); break;
    case 0xC9: cmp(mA,m_rd(ea_imm())); break; case 0xC5: cmp(mA,m_rd(ea_zp())); break;
    case 0xD5: cmp(mA,m_rd(ea_zpx())); break; case 0xCD: cmp(mA,m_rd(ea_abs())); break;
    case 0xDD: cmp(mA,m_rd(ea_absx())); break; case 0xD9: cmp(mA,m_rd(ea_absy())); break;
    case 0xC1: cmp(mA,m_rd(ea_indx())); break; case 0xD1: cmp(mA,m_rd(ea_indy())); break;
    case 0xE0: cmp(mX,m_rd(ea_imm())); break; case 0xE4: cmp(mX,m_rd(ea_zp())); break;
    case 0xEC: cmp(mX,m_rd(ea_abs())); break;
    case 0xC0: cmp(mY,m_rd(ea_imm())); break; case 0xC4: cmp(mY,m_rd(ea_zp())); break;
    case 0xCC: cmp(mY,m_rd(ea_abs())); break;
    case 0xE6: a=ea_zp(); v=(m_rd(a)+1)&0xFF; m_wr(a,v); setnz(v); break;
    case 0xF6: a=ea_zpx(); v=(m_rd(a)+1)&0xFF; m_wr(a,v); setnz(v); break;
    case 0xEE: a=ea_abs(); v=(m_rd(a)+1)&0xFF; m_wr(a,v); setnz(v); break;
    case 0xFE: a=ea_absx(); v=(m_rd(a)+1)&0xFF; m_wr(a,v); setnz(v); break;
    case 0xC6: a=ea_zp(); v=(m_rd(a)-1)&0xFF; m_wr(a,v); setnz(v); break;
    case 0xD6: a=ea_zpx(); v=(m_rd(a)-1)&0xFF; m_wr(a,v); setnz(v); break;
    case 0xCE: a=ea_abs(); v=(m_rd(a)-1)&0xFF; m_wr(a,v); setnz(v); break;
    case 0xDE: a=ea_absx(); v=(m_rd(a)-1)&0xFF; m_wr(a,v); setnz(v); break;
    case 0xE8: mX=(mX+1)&0xFF; setnz(mX); break; case 0xC8: mY=(mY+1)&0xFF; setnz(mY); break;
    case 0xCA: mX=(mX-1)&0xFF; setnz(mX); break; case 0x88: mY=(mY-1)&0xFF; setnz(mY); break;
    case 0x0A: mA=asl(mA); break; case 0x06: a=ea_zp(); m_wr(a,asl(m_rd(a))); break;
    case 0x16: a=ea_zpx(); m_wr(a,asl(m_rd(a))); break; case 0x0E: a=ea_abs(); m_wr(a,asl(m_rd(a))); break;
    case 0x1E: a=ea_absx(); m_wr(a,asl(m_rd(a))); break;
    case 0x4A: mA=lsr(mA); break; case 0x46: a=ea_zp(); m_wr(a,lsr(m_rd(a))); break;
    case 0x56: a=ea_zpx(); m_wr(a,lsr(m_rd(a))); break; case 0x4E: a=ea_abs(); m_wr(a,lsr(m_rd(a))); break;
    case 0x5E: a=ea_absx(); m_wr(a,lsr(m_rd(a))); break;
    case 0x2A: mA=rol(mA); break; case 0x26: a=ea_zp(); m_wr(a,rol(m_rd(a))); break;
    case 0x36: a=ea_zpx(); m_wr(a,rol(m_rd(a))); break; case 0x2E: a=ea_abs(); m_wr(a,rol(m_rd(a))); break;
    case 0x3E: a=ea_absx(); m_wr(a,rol(m_rd(a))); break;
    case 0x6A: mA=ror(mA); break; case 0x66: a=ea_zp(); m_wr(a,ror(m_rd(a))); break;
    case 0x76: a=ea_zpx(); m_wr(a,ror(m_rd(a))); break; case 0x6E: a=ea_abs(); m_wr(a,ror(m_rd(a))); break;
    case 0x7E: a=ea_absx(); m_wr(a,ror(m_rd(a))); break;
    case 0x10: br(!(mP&PC_N)); break; case 0x30: br(mP&PC_N); break;
    case 0x50: br(!(mP&PC_V)); break; case 0x70: br(mP&PC_V); break;
    case 0x90: br(!(mP&PC_C)); break; case 0xB0: br(mP&PC_C); break;
    case 0xD0: br(!(mP&PC_Z)); break; case 0xF0: br(mP&PC_Z); break;
    case 0x4C: mPC=ea_abs(); break;
    case 0x6C: a=ea_abs(); mPC=m_rd(a)|(m_rd((a&0xFF00)|((a+1)&0xFF))<<8); break;
    case 0x20: a=ea_abs(); mpush((mPC-1)>>8); mpush((mPC-1)&0xFF); mPC=a; break;  /* JSR */
    case 0x60: a=mpull(); a|=mpull()<<8; mPC=(a+1)&0xFFFF; break;                 /* RTS */
    case 0x40: mP=(mpull()&~PC_B)|0x20; a=mpull(); a|=mpull()<<8; mPC=a; break;   /* RTI */
    case 0x24: a=ea_zp(); v=m_rd(a); mP=(mP&~(PC_N|PC_V|PC_Z))|(v&(PC_N|PC_V))|((mA&v)?0:PC_Z); break;
    case 0x2C: a=ea_abs(); v=m_rd(a); mP=(mP&~(PC_N|PC_V|PC_Z))|(v&(PC_N|PC_V))|((mA&v)?0:PC_Z); break;
    case 0x18: mP&=~PC_C; break; case 0x38: mP|=PC_C; break;
    case 0x58: mP&=~PC_I; break; case 0x78: mP|=PC_I; break;
    case 0xB8: mP&=~PC_V; break; case 0xD8: mP&=~PC_D; break; case 0xF8: mP|=PC_D; break;
    case 0xEA: break;                                   /* NOP */
    case 0x00: mPC++; mpush(mPC>>8); mpush(mPC&0xFF); mpush(mP|PC_B); mP|=PC_I; mPC=m_rd16(0xFFFE); break; /* BRK */
    default: break;
    }
}
static void m6502_run(long n){ while(n-- > 0) m6502_step(); }
`;

// Gemeinsame PS/2-Tastaturschicht für die Emulatoren. Liest den Scancode-Port
// der SoC-Variante (soc_hdmi: 0x02000018, soc_gfx: 0x02000040) und liefert
// Make/Break-Ereignisse. Jede Maschine bildet die Scancodes auf ihre eigene
// Tastatur-Hardware ab (ZX80-/C64-/CPC-Matrix bzw. Apple-II-$C000).
function kbdLayer(addr) {
  return `
/* --- PS/2-Tastatur: Scancode-Ereignisse (Set 2) ---
   kb_event(): >0 = Make (Scancode), <0 = Break (-Scancode), 0 = nichts.
   Behandelt F0 (Break-Präfix) und E0 (Extended -> 0x100|sc). */
#define KBD_PORT (*(volatile unsigned int*)${addr})
static int kb_brk=0, kb_ext=0;
static int kb_event(void){
    unsigned v = KBD_PORT;
    if(!(v & 0x100)) return 0;
    unsigned sc = v & 0xFF;
    if(sc==0xF0){ kb_brk=1; return 0; }
    if(sc==0xE0){ kb_ext=1; return 0; }
    int code = kb_ext ? (0x100|(int)sc) : (int)sc;
    kb_ext=0;
    if(kb_brk){ kb_brk=0; return -code; }
    return code;
}
/* Scancode (Set 2) -> ASCII (Großbuchstaben); 0 = keine Zuordnung. Nur Codes
   < 0x80 belegt (immer mit kb_a() zugreifen). Dient dem Komfort-Port und als
   ASCII-Quelle. */
static const unsigned char kb_ascii[128] = {
  [0x1C]='A',[0x32]='B',[0x21]='C',[0x23]='D',[0x24]='E',[0x2B]='F',[0x34]='G',
  [0x33]='H',[0x43]='I',[0x3B]='J',[0x42]='K',[0x4B]='L',[0x3A]='M',[0x31]='N',
  [0x44]='O',[0x4D]='P',[0x15]='Q',[0x2D]='R',[0x1B]='S',[0x2C]='T',[0x3C]='U',
  [0x2A]='V',[0x1D]='W',[0x22]='X',[0x35]='Y',[0x1A]='Z',
  [0x16]='1',[0x1E]='2',[0x26]='3',[0x25]='4',[0x2E]='5',[0x36]='6',[0x3D]='7',
  [0x3E]='8',[0x46]='9',[0x45]='0',[0x29]=' ',[0x5A]=13,[0x66]=8,[0x4E]='-',
  [0x49]='.',[0x4C]=';',[0x41]=',',[0x4A]='/',[0x54]='[',[0x5B]=']',[0x55]='='
};
#define kb_a(sc)  ((unsigned)(sc)<0x80 ? kb_ascii[(sc)] : 0)
`;
}

function fwC64() {
  // 8-KiB-Arbeitsspeicher (statt 16): soc_hdmi hat nur 32 KiB RAM; mit dem
  // Tastatur-Code bliebe sonst zu wenig Stack. Bildspeicher 0x0400 liegt drin.
  return '#define M6502_RAM 8192\n' + RT_C + M6502_C + kbdLayer('0x02000018') + STORAGE_SER_C + `
/* Eingebautes 6502-Echo-Demo (ab 0xE000): liest den Komfort-Tastaturport $DF00
   (ASCII des zuletzt gedrückten Zeichens, 0 = keins), wandelt in einen C64-
   Screen-Code und schreibt ihn fortlaufend in den Bildspeicher ab 0x0400 –
   getippte Zeichen erscheinen also auf dem Bild. Ersetze dieses Demo durch
   deinen KERNAL/BASIC-Dump; der liest die Tastatur über die CIA1-Matrix
   ($DC00/$DC01), die diese Firmware ebenfalls bereitstellt. */
static const unsigned char c64prog[] = {
  0xA2,0x00,        /* E000 LDX #0            */
  0xAD,0x00,0xDF,   /* E002 loop: LDA $DF00   */
  0xF0,0xFB,        /* E005 BEQ loop          */
  0xC9,0x41,        /* E007 CMP #$41 ('A')    */
  0x90,0x02,        /* E009 BCC store         */
  0xE9,0x40,        /* E00B SBC #$40  ->1..26 */
  0x9D,0x00,0x04,   /* E00D store: STA $0400,X*/
  0xE8,             /* E010 INX               */
  0x4C,0x02,0xE0    /* E011 JMP loop          */
};

/* C64-Emulator mit Tastatur: CIA1-Matrix ($DC00 Zeilenwahl, $DC01 Spalten,
   0=gedrückt) plus Komfort-Port $DF00 (letztes Zeichen als ASCII). Der
   Bildspeicher (0x0400, Screen-Codes) wird fortlaufend in den HDMI-Video-RAM
   umgesetzt. VIC-II/Farb-RAM/CIA-Timer sind nicht nachgebildet. */
static volatile unsigned char *const VRAM = (volatile unsigned char*)0x03000000;
static volatile unsigned char *const CRAM = (volatile unsigned char*)0x03010000;
#define UART_ST (*(volatile unsigned int*)0x0200000C)
#define UART_TX (*(volatile unsigned int*)0x02000008)
#define LEDR    (*(volatile unsigned int*)0x02000000)
static void uputc(char c){ while(UART_ST&1){} UART_TX=(unsigned char)c; }
static void uputs(const char*s){ while(*s) uputc(*s++); }
/* C64-Screen-Code -> ASCII (für unseren Font): A-Z=1..26, Rest 0x20-0x3F wie ASCII */
static unsigned char sc2a(unsigned char c){
    if(c>=1 && c<=26) return 'A'+(c-1);
    if(c>=0x20 && c<=0x3F) return c;
    return ' ';
}
/* Festen Text direkt in den HDMI-Textspeicher schreiben (für Banner/Hinweise). */
static void vputs(int row, int col, const char*s, unsigned char color){
    int i=0; while(s[i]){ VRAM[row*80+col+i]=(unsigned char)s[i]; CRAM[row*80+col+i]=color; i++; }
}

/* PS/2-Scancode -> C64-Matrixposition: 0x40 | (Zeile<<3 | Spalte); 0 = keine.
   Nur Codes < 0x80 belegt. */
static const unsigned char c64map[128] = {
  [0x1C]=0x4A,[0x32]=0x5C,[0x21]=0x54,[0x23]=0x52,[0x24]=0x4E,[0x2B]=0x55,[0x34]=0x5A,
  [0x33]=0x5D,[0x43]=0x61,[0x3B]=0x62,[0x42]=0x65,[0x4B]=0x6A,[0x3A]=0x64,[0x31]=0x67,
  [0x44]=0x66,[0x4D]=0x69,[0x15]=0x7E,[0x2D]=0x51,[0x1B]=0x4D,[0x2C]=0x56,[0x3C]=0x5E,
  [0x2A]=0x5F,[0x1D]=0x49,[0x22]=0x57,[0x35]=0x59,[0x1A]=0x4C,
  [0x16]=0x78,[0x1E]=0x7B,[0x26]=0x48,[0x25]=0x4B,[0x2E]=0x50,[0x36]=0x53,[0x3D]=0x58,
  [0x3E]=0x5B,[0x46]=0x60,[0x45]=0x63,
  [0x29]=0x7C,[0x5A]=0x41,[0x66]=0x40,[0x4E]=0x6B,[0x49]=0x6C
};
static unsigned char cia_pra=0xFF;     /* CIA1 Port A: Zeilenauswahl (0=aktiv) */
static unsigned char kmat[8];          /* je Zeile 8 Spalten, 1=offen, 0=gedrückt */
static unsigned char ascii_last=0;     /* Komfort-Port $DF00 */

/* IO-Hooks für den 6502-Kern. */
int mach_rd(unsigned a, unsigned *out){
    if(a==0xDF00){ *out=ascii_last; ascii_last=0; return 1; }   /* letzter Tastencode (ASCII) */
    if((a&0xFF00)==0xDC00){
        unsigned r=a&0x0F;
        if(r==0x00){ *out=cia_pra; return 1; }
        if(r==0x01){ unsigned res=0xFF; int row; for(row=0;row<8;row++) if(!((cia_pra>>row)&1)) res&=kmat[row]; *out=res; return 1; }
        *out=0xFF; return 1;
    }
    return 0;
}
void mach_wr(unsigned a, unsigned v){ if((a&0xFF00)==0xDC00 && (a&0x0F)==0x00) cia_pra=v&0xFF; }

/* PS/2-Ereignisse einsammeln -> Matrix + Komfort-Port aktualisieren. */
static void kbd_tick(void){
    int e;
    while((e=kb_event())!=0){
        int make=e>0; int sc=(make?e:-e)&0xFF;
        unsigned char pos=(sc<0x80)?c64map[sc]:0;
        if(pos & 0x40){ int row=(pos>>3)&7, col=pos&7;
            if(make) kmat[row] &= ~(1<<col); else kmat[row] |= (1<<col); }
        if(make){ unsigned char aa=kb_a(sc); if(aa) ascii_last=aa; }
    }
}

int main(void){
    int i, n, r, c;
    for(i=0;i<80*60;i++) VRAM[i]=' ';
    for(i=0;i<8;i++) kmat[i]=0xFF;
    for(i=0;i<8192;i++) m6502rombuf[i]=0;
    for(i=0;i<M6502_RAM;i++) c64ram[i]=0x20;    /* Bildspeicher mit Space (Screen-Code 0x20) */
    /* Festes Banner, damit auch ohne Tastatur sofort etwas sichtbar ist. */
    vputs(0, 0, "C64 6502-EMULATOR", 0x0E);
    vputs(1, 0, "PS/2-TASTATUR AN PIN 71(CLK) 72(DATA) 5V GND", 0x0D);
    vputs(2, 0, "EINFACH TIPPEN:", 0x0A);
    uputs("C64-6502-Emulator startet\\r\\n");
    /* Virtueller Datenspeicher (seriell): 0x06 = bereit, dann 0x7E + Länge + Bytes.
       Kommt nichts (Timeout), läuft das eingebaute Echo-Demo. */
    uputc(6);
    n = stor_load_serial(m6502rombuf, 8192);
    if(n <= 0){ for(i=0;i<(int)sizeof(c64prog);i++) m6502rombuf[i]=c64prog[i]; uputs("Demo (tippen)\\r\\n"); }
    else uputs("geladen\\r\\n");
    m6502_reset();
    /* Dauerbetrieb: Tastatur pollen, CPU-Scheibe, getippten Text (ab Zeile 4) zeigen. */
    for(;;){
        kbd_tick();
        m6502_run(4000);
        for(r=0;r<6;r++) for(c=0;c<40;c++){
            VRAM[(r+4)*80+c] = sc2a(c64ram[0x0400 + r*40 + c]);
            CRAM[(r+4)*80+c] = 0x0E;
        }
        LEDR = ascii_last ? 0x3f : 0x01;
    }
    return 0;
}
`;
}

// --- Virtueller Datenspeicher: seriell + SD-Karte ---
// Seriell (Protokoll: Sync 0x7E, 2-Byte-Länge LE, dann die Bytes).
const STORAGE_SER_C = `
static void stor_sput(unsigned char c){ volatile unsigned int*s=(volatile unsigned int*)0x0200000C,*t=(volatile unsigned int*)0x02000008; while(*s&1){} *t=c; }
static int stor_sget(void){ volatile unsigned int*s=(volatile unsigned int*)0x0200000C,*r=(volatile unsigned int*)0x02000014; while(!((*s>>1)&1)){} return *r&0xff; }
static int stor_sget_to(unsigned long to){ volatile unsigned int*s=(volatile unsigned int*)0x0200000C,*r=(volatile unsigned int*)0x02000014; while(to--){ if((*s>>1)&1) return *r&0xff; } return -1; }
static int stor_load_serial(unsigned char *buf, int maxlen){
    if(stor_sget_to(40000000)!=0x7E) return -1;            /* kurz auf Angebot warten */
    int lo=stor_sget(), hi=stor_sget(); int n=lo|(hi<<8), i;
    if(n>maxlen) n=maxlen;
    for(i=0;i<n;i++) buf[i]=stor_sget();
    return n;
}
static void stor_save_serial(const unsigned char *buf, int n){
    int i; stor_sput(0x7E); stor_sput(n&0xff); stor_sput((n>>8)&0xff);
    for(i=0;i<n;i++) stor_sput(buf[i]);
}
`;
// SD-Blocktreiber (für die SD-Karten-Speicherung; dazu FAT_C).
const SD_DRV_C = `
static int sd_init(void){ volatile unsigned int*c=(volatile unsigned int*)0x02000020; *c=1; while(*c&1){} return (*c&2)?0:-1; }
static int sd_read_block(unsigned int blk, unsigned char*buf){ volatile unsigned int*c=(volatile unsigned int*)0x02000020,*b=(volatile unsigned int*)0x02000024,*d=(volatile unsigned int*)0x02000028,*ix=(volatile unsigned int*)0x0200002C; int i; *b=blk; *c=2; while(*c&1){} if(*c&4)return -1; *ix=0; for(i=0;i<512;i++) buf[i]=(unsigned char)*d; return 0; }
static int sd_write_block(unsigned int blk, const unsigned char*buf){ volatile unsigned int*c=(volatile unsigned int*)0x02000020,*b=(volatile unsigned int*)0x02000024,*d=(volatile unsigned int*)0x02000028,*ix=(volatile unsigned int*)0x0200002C; int i; *ix=0; for(i=0;i<512;i++) *d=buf[i]; *b=blk; *c=4; while(*c&1){} return (*c&4)?-1:0; }
int disk_read(unsigned int lba, unsigned char*buf){ return sd_read_block(lba,buf); }
int disk_write(unsigned int lba, const unsigned char*buf){ return sd_write_block(lba,buf); }
`;
// SD-Datei laden/speichern (benötigt SD_DRV_C + FAT_C).
const STORAGE_SD_C = `
static int stor_load_sd(const char*name, unsigned char*buf, int maxlen){
    FFILE f; if(sd_init()) return -1; if(fat_mount()) return -1; if(fat_open(name,&f)) return -1;
    return fat_read(&f,buf,maxlen);
}
static int stor_save_sd(const char*name, const unsigned char*buf, int n){
    FFILE f; if(sd_init()||fat_mount()) return -1; if(fat_create(name,&f)) return -1;
    return fat_write(&f,buf,n);
}
`;

function fwZx80() {
  return RT_C + Z80_C + kbdLayer('0x02000018') + STORAGE_SER_C + `
/* Eingebautes Z80-Tipp-Demo (ab 0x0000): liest den Komfort-Tastaturport
   IN A,(0x1F) (ASCII, 0 = keins) und schreibt die getippten Zeichen fortlaufend
   in den Bildspeicher ab 0x4000 – so erscheinen sie auf dem HDMI-Bild. Ein
   echtes ZX80/ZX81-ROM liest stattdessen die Tastaturmatrix über IN A,(0xFE)
   mit Zeilenauswahl auf A8..A15, die diese Firmware ebenfalls bereitstellt. */
static const unsigned char zx80prog[] = {
  0x21,0x00,0x40,   /* 0000 LD HL,0x4000     */
  0xDB,0x1F,        /* 0003 loop: IN A,(0x1F)*/
  0xB7,             /* 0005 OR A             */
  0x28,0xFB,        /* 0006 JR Z,loop        */
  0x77,             /* 0008 LD (HL),A        */
  0x23,             /* 0009 INC HL           */
  0x18,0xF7         /* 000A JR loop          */
};

/* ZX80-Emulator mit Tastatur: ZX80/ZX81-Matrix über z80_in (IN A,(0xFE),
   Zeilenauswahl A8..A15, Bit=0 gedrückt) plus Komfort-Port IN A,(0x1F) (letztes
   Zeichen als ASCII). Der Bildspeicher (0x4000) wird fortlaufend in den
   HDMI-Video-RAM kopiert. */
static volatile unsigned char *const VRAM = (volatile unsigned char*)0x03000000;
static volatile unsigned char *const CRAM = (volatile unsigned char*)0x03010000;
#define UART_ST (*(volatile unsigned int*)0x0200000C)
#define UART_TX (*(volatile unsigned int*)0x02000008)
#define LEDR    (*(volatile unsigned int*)0x02000000)
static void uputc(char c){ while(UART_ST&1){} UART_TX=(unsigned char)c; }
static void uputs(const char*s){ while(*s) uputc(*s++); }
/* Festen Text in den HDMI-Textspeicher schreiben (Banner/Prompt). */
static void vputs(int row, int col, const char*s, unsigned char color){
    int i=0; while(s[i]){ VRAM[row*80+col+i]=(unsigned char)s[i]; CRAM[row*80+col+i]=color; i++; }
}

/* PS/2-Scancode -> ZX80-Matrix: 0x40 | (Halbzeile<<3 | Spalte 0..4); 0 = keine.
   Nur Codes < 0x80 belegt. */
static const unsigned char zxmap[128] = {
  [0x1C]=0x48,[0x32]=0x7C,[0x21]=0x43,[0x23]=0x4A,[0x24]=0x52,[0x2B]=0x4B,[0x34]=0x4C,
  [0x33]=0x74,[0x43]=0x6A,[0x3B]=0x73,[0x42]=0x72,[0x4B]=0x71,[0x3A]=0x7A,[0x31]=0x7B,
  [0x44]=0x69,[0x4D]=0x68,[0x15]=0x50,[0x2D]=0x53,[0x1B]=0x49,[0x2C]=0x54,[0x3C]=0x6B,
  [0x2A]=0x44,[0x1D]=0x51,[0x22]=0x42,[0x35]=0x6C,[0x1A]=0x41,
  [0x16]=0x58,[0x1E]=0x59,[0x26]=0x5A,[0x25]=0x5B,[0x2E]=0x5C,[0x36]=0x64,[0x3D]=0x63,
  [0x3E]=0x62,[0x46]=0x61,[0x45]=0x60,
  [0x29]=0x78,[0x5A]=0x70,[0x49]=0x79
};
static unsigned char zxrow[8];        /* 5 Bit je Halbzeile, 1=offen, 0=gedrückt */
static unsigned char ascii_last=0;    /* Komfort-Port IN A,(0x1F) */

/* Port-IO-Hooks für den Z80-Kern. */
unsigned z80_in(unsigned port){
    if((port&0xFF)==0x1F){ unsigned a=ascii_last; ascii_last=0; return a; }  /* Komfort-ASCII */
    if((port&0x01)==0){                      /* Tastaturmatrix: IN A,(0xFE) & Co. */
        unsigned hi=(port>>8)&0xFF, res=0x1F; int row;
        for(row=0;row<8;row++) if(!((hi>>row)&1)) res&=zxrow[row];
        return 0xE0|res;                     /* Bits 5..7 = 1 (unbenutzt/Cassette) */
    }
    return 0xFF;
}
void z80_out(unsigned port, unsigned v){ (void)port; (void)v; }

static void kbd_tick(void){
    int e;
    while((e=kb_event())!=0){
        int make=e>0; int sc=(make?e:-e)&0xFF;
        unsigned char pos=(sc<0x80)?zxmap[sc]:0;
        if(pos & 0x40){ int row=(pos>>3)&7, col=pos&7;
            if(make) zxrow[row] &= ~(1<<col); else zxrow[row] |= (1<<col); }
        if(make){ unsigned char aa=kb_a(sc); if(aa) ascii_last=aa; }
    }
}

int main(void){
    int i, n;
    for(i=0;i<80*60;i++) VRAM[i]=' ';
    for(i=0;i<8;i++) zxrow[i]=0x1F;
    for(i=0;i<4096;i++) z80rombuf[i]=0;
    for(i=0;i<16384;i++) z80ram[i]=0;
    /* Start-Banner/Prompt – auch ohne Tastatur sofort sichtbar. */
    vputs(0, 0, "ZX80  Z80-EMULATOR", 0x0E);
    vputs(1, 0, "PS/2-TASTATUR: PIN 71 CLK  72 DATA", 0x0D);
    vputs(2, 0, "BEREIT - PROGRAMM PER DATENSPEICHER", 0x0B);
    vputs(3, 0, "ODER TIPPEN:", 0x0A);
    uputs("ZX80-Z80-Emulator startet\\r\\n");
    /* Virtueller Datenspeicher (seriell): 0x06 = bereit, dann 0x7E + Länge + Bytes.
       Kommt nichts (Timeout), läuft das eingebaute Tipp-Demo. */
    uputc(6);
    n = stor_load_serial(z80rombuf, 4096);
    if(n <= 0){ for(i=0;i<(int)sizeof(zx80prog);i++) z80rombuf[i]=zx80prog[i]; uputs("Demo (tippen)\\r\\n"); }
    else uputs("geladen\\r\\n");
    z80_reset();
    /* Dauerbetrieb: Tastatur pollen, CPU-Scheibe, getippten Text (ab Zeile 5) -> HDMI. */
    for(;;){
        kbd_tick();
        z80_run(4000);
        for(i=0;i<64;i++){ unsigned char c=z80ram[i]; VRAM[80*5+i] = (c>=32&&c<127)?c:' '; CRAM[80*5+i]=0x0E; }
        LEDR = ascii_last ? 0x3f : 0x01;
    }
    return 0;
}
`;
}

// Gemeinsames 8x8-Font- und Zeichen-Rendering für die Grafik-SoC-Emulatoren
// (Apple II, CPC). Erwartet, dass die Firmware FB (Framebuffer 0x03000000,
// 320x200 2bpp) bereits definiert hat. Eigener Font (nur 0x20-0x5A belegt).
const GFXFONT_C = `
static const unsigned char font8[95][8] = {
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x20 */
  {0x20,0x20,0x20,0x20,0x20,0x00,0x20,0x00}, /* 0x21 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x22 */
  {0x50,0xf8,0x50,0x50,0xf8,0x50,0x00,0x00}, /* 0x23 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x24 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x25 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x26 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x27 */
  {0x10,0x20,0x40,0x40,0x40,0x20,0x10,0x00}, /* 0x28 */
  {0x40,0x20,0x10,0x10,0x10,0x20,0x40,0x00}, /* 0x29 */
  {0x00,0x88,0x50,0xf8,0x50,0x88,0x00,0x00}, /* 0x2a */
  {0x00,0x20,0x20,0x70,0x20,0x20,0x00,0x00}, /* 0x2b */
  {0x00,0x00,0x00,0x00,0x30,0x30,0x10,0x40}, /* 0x2c */
  {0x00,0x00,0x00,0x78,0x00,0x00,0x00,0x00}, /* 0x2d */
  {0x00,0x00,0x00,0x00,0x00,0x30,0x30,0x00}, /* 0x2e */
  {0x08,0x08,0x10,0x20,0x40,0x80,0x80,0x00}, /* 0x2f */
  {0x70,0x88,0x98,0xa8,0xc8,0x88,0x70,0x00}, /* 0x30 */
  {0x20,0x60,0x20,0x20,0x20,0x20,0x70,0x00}, /* 0x31 */
  {0x70,0x88,0x08,0x10,0x20,0x40,0xf8,0x00}, /* 0x32 */
  {0xf8,0x08,0x10,0x30,0x08,0x88,0x70,0x00}, /* 0x33 */
  {0x10,0x30,0x50,0x90,0xf8,0x10,0x10,0x00}, /* 0x34 */
  {0xf8,0x80,0xf0,0x08,0x08,0x88,0x70,0x00}, /* 0x35 */
  {0x30,0x40,0x80,0xf0,0x88,0x88,0x70,0x00}, /* 0x36 */
  {0xf8,0x08,0x10,0x20,0x40,0x40,0x40,0x00}, /* 0x37 */
  {0x70,0x88,0x88,0x70,0x88,0x88,0x70,0x00}, /* 0x38 */
  {0x70,0x88,0x88,0x78,0x08,0x10,0x60,0x00}, /* 0x39 */
  {0x00,0x30,0x30,0x00,0x30,0x30,0x00,0x00}, /* 0x3a */
  {0x00,0x30,0x30,0x00,0x30,0x30,0x10,0x40}, /* 0x3b */
  {0x10,0x20,0x40,0x80,0x40,0x20,0x10,0x00}, /* 0x3c */
  {0x00,0x00,0x78,0x00,0x78,0x00,0x00,0x00}, /* 0x3d */
  {0x40,0x20,0x10,0x08,0x10,0x20,0x40,0x00}, /* 0x3e */
  {0x70,0x88,0x08,0x10,0x20,0x00,0x20,0x00}, /* 0x3f */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x40 */
  {0x70,0x88,0x88,0xf8,0x88,0x88,0x88,0x00}, /* 0x41 */
  {0xf0,0x88,0x88,0xf0,0x88,0x88,0xf0,0x00}, /* 0x42 */
  {0x70,0x88,0x80,0x80,0x80,0x88,0x70,0x00}, /* 0x43 */
  {0xe0,0x90,0x88,0x88,0x88,0x90,0xe0,0x00}, /* 0x44 */
  {0xf8,0x80,0x80,0xf0,0x80,0x80,0xf8,0x00}, /* 0x45 */
  {0xf8,0x80,0x80,0xf0,0x80,0x80,0x80,0x00}, /* 0x46 */
  {0x70,0x88,0x80,0xb8,0x88,0x88,0x78,0x00}, /* 0x47 */
  {0x88,0x88,0x88,0xf8,0x88,0x88,0x88,0x00}, /* 0x48 */
  {0x70,0x20,0x20,0x20,0x20,0x20,0x70,0x00}, /* 0x49 */
  {0x38,0x10,0x10,0x10,0x90,0x90,0x60,0x00}, /* 0x4a */
  {0x88,0x90,0xa0,0xc0,0xa0,0x90,0x88,0x00}, /* 0x4b */
  {0x80,0x80,0x80,0x80,0x80,0x80,0xf8,0x00}, /* 0x4c */
  {0x88,0xd8,0xa8,0x88,0x88,0x88,0x88,0x00}, /* 0x4d */
  {0x88,0xc8,0xa8,0x98,0x88,0x88,0x88,0x00}, /* 0x4e */
  {0x70,0x88,0x88,0x88,0x88,0x88,0x70,0x00}, /* 0x4f */
  {0xf0,0x88,0x88,0xf0,0x80,0x80,0x80,0x00}, /* 0x50 */
  {0x70,0x88,0x88,0x88,0xa8,0x90,0x68,0x00}, /* 0x51 */
  {0xf0,0x88,0x88,0xf0,0xa0,0x90,0x88,0x00}, /* 0x52 */
  {0x78,0x80,0x80,0x70,0x08,0x08,0xf0,0x00}, /* 0x53 */
  {0xf8,0x20,0x20,0x20,0x20,0x20,0x20,0x00}, /* 0x54 */
  {0x88,0x88,0x88,0x88,0x88,0x88,0x70,0x00}, /* 0x55 */
  {0x88,0x88,0x88,0x88,0x88,0x50,0x20,0x00}, /* 0x56 */
  {0x88,0x88,0x88,0x88,0xa8,0xd8,0x88,0x00}, /* 0x57 */
  {0x88,0x88,0x50,0x20,0x50,0x88,0x88,0x00}, /* 0x58 */
  {0x88,0x88,0x50,0x20,0x20,0x20,0x20,0x00}, /* 0x59 */
  {0xf8,0x08,0x10,0x20,0x40,0x80,0xf8,0x00}, /* 0x5a */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x5b */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x5c */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x5d */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x5e */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x5f */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x60 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x61 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x62 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x63 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x64 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x65 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x66 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x67 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x68 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x69 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x6a */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x6b */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x6c */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x6d */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x6e */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x6f */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x70 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x71 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x72 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x73 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x74 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x75 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x76 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x77 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x78 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x79 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x7a */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x7b */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x7c */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x7d */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x7e */
};
/* draw_char: 8x8-Glyph byteausgerichtet (Spalte col*8 Pixel, 4 Pixel/Byte) in
   den 2bpp-Framebuffer. col 0..39, row 0..24. */
static void draw_char(int col, int row, int ch){
    int r,p,idx,by; const unsigned char *g;
    if(ch<0x20 || ch>0x7E) ch=' ';
    g = font8[ch-0x20]; by = col*2;
    for(r=0;r<8;r++){
        unsigned char bits=g[r], left=0, right=0;
        for(p=0;p<4;p++) if(bits & (0x80>>p)) left  |= (3 << ((3-p)*2));
        for(p=0;p<4;p++) if(bits & (0x08>>p)) right |= (3 << ((3-p)*2));
        idx = (row*8+r)*80 + by;
        FB[idx]=left; FB[idx+1]=right;
    }
}
/* Zeichenkette ab (col,row) in den Framebuffer (für Banner/Prompt). col 0..39. */
static void gputs(int col, int row, const char*s){
    int i=0; while(s[i]){ draw_char(col+i, row, (unsigned char)s[i]); i++; }
}
`;

// Amstrad/Schneider CPC 6128: Z80-Emulator -> HDMI-GRAFIK (Mode-1-Framebuffer).
// Eigenes Z80-Programm zeichnet ein Muster nach 0x4000; die Firmware kopiert es
// in den Grafik-Framebuffer. Das CPC-ROM (OS/BASIC) ist geschützt und nicht
// enthalten – ersetze z80rom[] durch deinen Dump; volle CPC-Treue (CRTC/Gate-
// Array/Banking) ist weiterer Aufwand.
function fwCpc() {
  return RT_C + Z80_C + kbdLayer('0x02000040') + SD_DRV_C + FAT_C + STORAGE_SER_C + STORAGE_SD_C + `
static volatile unsigned char *const FB = (volatile unsigned char*)0x03000000;
` + GFXFONT_C + `
/* Eingebautes Z80-Tipp-Demo (ab 0x0000): liest den Komfort-Tastaturport
   IN A,(0x1F) (ASCII, 0 = keins) und schreibt die getippten Zeichen fortlaufend
   in den Textpuffer ab 0x4000 – die Firmware rendert ihn über den 8x8-Font in
   den Grafik-Framebuffer. Ein echtes CPC-OS liest die Tastatur über den
   PSG-Register-14-/PPI-Port-C-Weg, den diese Firmware ebenfalls bereitstellt. */
static const unsigned char cpcdemo[] = {
  0x21,0x00,0x40,   /* 0000 LD HL,0x4000     */
  0xDB,0x1F,        /* 0003 loop: IN A,(0x1F)*/
  0xB7,             /* 0005 OR A             */
  0x28,0xFB,        /* 0006 JR Z,loop        */
  0x77,             /* 0008 LD (HL),A        */
  0x23,             /* 0009 INC HL           */
  0x18,0xF7         /* 000A JR loop          */
};

static void uputc2(char c){ volatile unsigned int*s=(volatile unsigned int*)0x0200000C,*t=(volatile unsigned int*)0x02000008; while(*s&1){} *t=(unsigned char)c; }
static void uputs2(const char*s){ while(*s) uputc2(*s++); }
#define LEDR (*(volatile unsigned int*)0x02000000)

/* PS/2-Scancode -> CPC-Matrix: 0x80 | (Zeile<<3 | Bit 0..7); 0 = keine.
   Nur Codes < 0x80 belegt. */
static const unsigned char cpcmap[128] = {
  [0x1C]=0xC5,[0x32]=0xB6,[0x21]=0xBE,[0x23]=0xBD,[0x24]=0xBA,[0x2B]=0xB5,[0x34]=0xB4,
  [0x33]=0xAC,[0x43]=0xA3,[0x3B]=0xAD,[0x42]=0xA5,[0x4B]=0xA4,[0x3A]=0xA6,[0x31]=0xAE,
  [0x44]=0xA2,[0x4D]=0x9B,[0x15]=0xC3,[0x2D]=0xB2,[0x1B]=0xBC,[0x2C]=0xB3,[0x3C]=0xAA,
  [0x2A]=0xB7,[0x1D]=0xBB,[0x22]=0xBF,[0x35]=0xAB,[0x1A]=0xC7,
  [0x16]=0xC0,[0x1E]=0xC1,[0x26]=0xB9,[0x25]=0xB8,[0x2E]=0xB1,[0x36]=0xB0,[0x3D]=0xA9,
  [0x3E]=0xA8,[0x46]=0xA1,[0x45]=0xA0,
  [0x29]=0xAF,[0x5A]=0x92,[0x66]=0xCF,[0x49]=0x9F
};
static unsigned char cpcrow[16];      /* 10 Zeilen genutzt, 0=gedrückt */
static unsigned char ppi_a=0, ppi_c=0, psg_addr=0;
static unsigned char ascii_last=0;    /* Komfort-Port IN A,(0x1F) */

/* Port-IO: PPI 8255 (A11=0): A9,A8 -> Port A/B/C/Ctrl. Tastatur = PSG-Register
   14, Zeilenauswahl über Port C Bits 0..3, PSG-Steuerung über Bits 7,6. */
unsigned z80_in(unsigned port){
    if((port&0xFF)==0x1F){ unsigned a=ascii_last; ascii_last=0; return a; }   /* Komfort */
    if((port&0x0800)==0){
        unsigned sel=(port>>8)&3;
        if(sel==0){                                   /* Port A (PSG-Daten) */
            if(((ppi_c>>6)&3)==1 && psg_addr==14) return cpcrow[ppi_c & 0x0F];
            return 0xFF;
        }
        if(sel==2) return ppi_c;                      /* Port C */
        return 0xFF;
    }
    return 0xFF;
}
void z80_out(unsigned port, unsigned v){
    if((port&0x0800)==0){
        unsigned sel=(port>>8)&3; v&=0xFF;
        if(sel==0){ ppi_a=v; if(((ppi_c>>6)&3)==3) psg_addr=v; }   /* Port A */
        else if(sel==2){ ppi_c=v; if(((v>>6)&3)==3) psg_addr=ppi_a; } /* Port C */
    }
}

static void kbd_tick(void){
    int e;
    while((e=kb_event())!=0){
        int make=e>0; int sc=(make?e:-e)&0xFF;
        unsigned char pos=(sc<0x80)?cpcmap[sc]:0;
        if(pos & 0x80){ int line=(pos>>3)&0x0F, bit=pos&7;
            if(make) cpcrow[line] &= ~(1<<bit); else cpcrow[line] |= (1<<bit); }
        if(make){ unsigned char aa=kb_a(sc); if(aa) ascii_last=aa; }
    }
}

int main(void){
    int i, n, col, row;
    for(i=0;i<16;i++) cpcrow[i]=0xFF;
    for(i=0;i<4096;i++) z80rombuf[i]=0;
    for(i=0;i<16384;i++) z80ram[i]=0;
    for(i=0;i<16000;i++) FB[i]=0;
    /* Start-Banner/Prompt – auch ohne Tastatur sofort sichtbar. */
    gputs(0, 0, "CPC 6128  Z80-EMULATOR");
    gputs(0, 1, "PS/2-TASTATUR: PIN 73 CLK  74 DATA");
    gputs(0, 2, "BEREIT - PROGRAMM PER DATENSPEICHER/SD");
    gputs(0, 3, "ODER TIPPEN:");
    uputs2("CPC6128\\r\\n");
    /* Virtueller Datenspeicher: Z80-Programm laden – erst seriell, dann SD, sonst Demo.
       0x06 signalisiert dem Host „bereit zum Empfang" (danach 0x7E + Länge + Bytes). */
    uputc2(6);
    n = stor_load_serial(z80rombuf, 4096);
    if(n <= 0) n = stor_load_sd("CPC.ROM", z80rombuf, 4096);
    if(n <= 0){
        for(i=0;i<(int)sizeof(cpcdemo);i++) z80rombuf[i]=cpcdemo[i];
        uputs2("Demo (tippen)\\r\\n");
    } else uputs2("geladen\\r\\n");
    z80_reset();
    /* Dauerbetrieb: Tastatur pollen, CPU-Scheibe, getippten Text (ab Zeile 5) rendern. */
    for(;;){
        kbd_tick();
        z80_run(4000);
        for(row=0;row<6;row++) for(col=0;col<40;col++){
            unsigned char ch=z80ram[row*40 + col];
            draw_char(col,row+5, (ch>=0x20 && ch<0x7F)?ch:' ');
        }
        LEDR = ascii_last ? 0x3f : 0x01;
    }
    return 0;
}
`;
}

// Apple II: 6502-Emulator -> HDMI-GRAFIK (Framebuffer). Lädt das 6502-Programm/ROM
// aus dem virtuellen Datenspeicher (erst seriell, dann SD „APPLE2.ROM"), sonst
// das eingebaute Demo (zeichnet ein Muster nach 0x2000). Das Apple-II-ROM
// (Monitor/Applesoft) ist geschützt und nicht enthalten – spiele deinen Dump ein.
function fwApple2() {
  return RT_C + M6502_C + kbdLayer('0x02000040') + SD_DRV_C + FAT_C + STORAGE_SER_C + STORAGE_SD_C + `
static volatile unsigned char *const FB = (volatile unsigned char*)0x03000000;
` + GFXFONT_C + `
/* Eingebautes 6502-Tipp-Demo (ab 0xE000): liest die Apple-II-Tastatur
   ($C000: Bit7=Taste bereit + 7-Bit-ASCII; $C010: Strobe löschen) und schreibt
   die getippten Zeichen fortlaufend in den Textpuffer ab $0400 – die Firmware
   rendert ihn über den 8x8-Font in den Grafik-Framebuffer. Ein echtes
   Monitor-/Applesoft-ROM liest dieselben Adressen $C000/$C010. */
static const unsigned char apple2demo[] = {
  0xA2,0x00,        /* E000 LDX #0           */
  0xAD,0x00,0xC0,   /* E002 loop: LDA $C000  */
  0x10,0xFB,        /* E005 BPL loop         */
  0x2C,0x10,0xC0,   /* E007 BIT $C010 (Strobe löschen) */
  0x29,0x7F,        /* E00A AND #$7F         */
  0x9D,0x00,0x04,   /* E00C STA $0400,X      */
  0xE8,             /* E00F INX              */
  0x4C,0x02,0xE0    /* E010 JMP loop         */
};

static void uputc2(char c){ volatile unsigned int*s=(volatile unsigned int*)0x0200000C,*t=(volatile unsigned int*)0x02000008; while(*s&1){} *t=(unsigned char)c; }
static void uputs2(const char*s){ while(*s) uputc2(*s++); }
#define LEDR (*(volatile unsigned int*)0x02000000)

/* Apple-II-Tastaturregister: a2key Bit7 = Strobe, [6:0] = ASCII. */
static unsigned char a2key=0;
int mach_rd(unsigned a, unsigned *out){
    if(a==0xC000){ *out=a2key; return 1; }          /* Tastaturdaten + Strobe */
    if(a==0xC010){ a2key&=0x7F; *out=0; return 1; } /* Strobe löschen */
    return 0;
}
void mach_wr(unsigned a, unsigned v){ if(a==0xC010) a2key&=0x7F; }
static void kbd_tick(void){
    int e;
    while((e=kb_event())!=0){
        if(e>0){ unsigned char aa=kb_a(e&0xFF); if(aa) a2key=0x80|(aa&0x7F); }
    }
}

int main(void){
    int i, n, col, row;
    for(i=0;i<8192;i++) m6502rombuf[i]=0;
    for(i=0;i<16384;i++) c64ram[i]=0;      /* Textpuffer leeren */
    for(i=0;i<16000;i++) FB[i]=0;
    /* Start-Banner/Prompt – auch ohne Tastatur sofort sichtbar. */
    gputs(0, 0, "APPLE II  6502-EMULATOR");
    gputs(0, 1, "PS/2-TASTATUR: PIN 73 CLK  74 DATA");
    gputs(0, 2, "BEREIT - PROGRAMM PER DATENSPEICHER/SD");
    gputs(0, 3, "ODER TIPPEN:");
    uputs2("Apple II (6502)\\r\\n");
    /* Virtueller Datenspeicher: 6502-Programm laden – erst seriell, dann SD, sonst Demo.
       0x06 signalisiert dem Host „bereit zum Empfang" (danach 0x7E + Länge + Bytes). */
    uputc2(6);
    n = stor_load_serial(m6502rombuf, 8192);
    if(n <= 0) n = stor_load_sd("APPLE2.ROM", m6502rombuf, 8192);
    if(n <= 0){
        for(i=0;i<(int)sizeof(apple2demo);i++) m6502rombuf[i]=apple2demo[i];
        uputs2("Demo (tippen)\\r\\n");
    } else uputs2("geladen\\r\\n");
    m6502_reset();
    /* Dauerbetrieb: Tastatur pollen, CPU-Scheibe, getippten Text (ab Zeile 5) rendern. */
    for(;;){
        kbd_tick();
        m6502_run(3000);
        for(row=0;row<6;row++) for(col=0;col<40;col++){
            unsigned char ch=c64ram[0x0400 + row*40 + col];
            draw_char(col,row+5, (ch>=0x20 && ch<0x7F)?ch:' ');
        }
        LEDR = a2key ? 0x3f : 0x01;
    }
    return 0;
}
`;
}

// PS/2-Maus auf dem Grafik-SoC (soc_gfx): initialisiert eine PS/2-Maus
// (Reset 0xFF, Enable 0xF4) über den bidirektionalen ps2_host, dekodiert die
// 3-Byte-Bewegungspakete und steuert den Hardware-Mauszeiger (weißer 8x8-Pfeil,
// in gfx_gen eingeblendet). Linke Taste stempelt einen gelben Block in den
// Framebuffer. Eigene Implementierung. Läuft auf dem soc_gfx-Bitstream.
function fwMaus() {
  return `
static volatile unsigned char *const FB = (volatile unsigned char*)0x03000000;
#define UART_ST (*(volatile unsigned int*)0x0200000C)
#define UART_TX (*(volatile unsigned int*)0x02000008)
#define LEDR    (*(volatile unsigned int*)0x02000000)
#define PS2M    (*(volatile unsigned int*)0x02000018)   /* Maus RX: bit8=da,[7:0]=Byte */
#define PS2MT   (*(volatile unsigned int*)0x0200001C)   /* Maus TX: schreiben=senden, bit0=busy */
#define CURX    (*(volatile unsigned int*)0x02000030)
#define CURY    (*(volatile unsigned int*)0x02000034)
#define CUREN   (*(volatile unsigned int*)0x02000038)
static void uputc(char c){ while(UART_ST&1){} UART_TX=(unsigned char)c; }
static void uputs(const char*s){ while(*s) uputc(*s++); }
static void put_hex(unsigned v){ const char*h="0123456789ABCDEF"; uputc(h[(v>>4)&0xf]); uputc(h[v&0xf]); }

static void ms_send(int b){
    while(PS2MT&1){}                 /* falls noch beschäftigt */
    PS2MT=b;
    while(!(PS2MT&1)){}              /* warten bis Sendung beginnt */
    while(PS2MT&1){}                 /* warten bis fertig */
}
static int ms_get_to(long to){ while(to-->0){ unsigned v=PS2M; if(v&0x100) return v&0xff; } return -1; }

static void fb_fill(unsigned char b){ int i; for(i=0;i<16000;i++) FB[i]=b; }
static void stamp(int x,int y){          /* 4x4-Block (byteausgerichtet), Farbe 2 = 0xAA */
    int bx=x>>2, dy, yy, a;
    if(bx<0||bx>=80) return;
    for(dy=0;dy<4;dy++){ yy=y+dy; if(yy<0||yy>199) continue; a=yy*80+bx; FB[a]=0xAA; }
}

int main(void){
    int b0,b1,b2,dx,dy; int mx=160,my=100; unsigned frame;
    fb_fill(0x00);                        /* dunkler Hintergrund */
    CURX=mx; CURY=my; CUREN=1;            /* Mauszeiger an */
    uputs("PS/2-Maus startet\\r\\n");
    ms_send(0xFF);                        /* Reset */
    ms_get_to(4000000); ms_get_to(4000000); ms_get_to(4000000);  /* 0xFA,0xAA,0x00 */
    ms_send(0xF4);                        /* Datenmeldung ein */
    ms_get_to(4000000);                   /* 0xFA */
    uputs("Maus bereit\\r\\n");

    for(;;){
        b0 = ms_get_to(20000000);
        if(b0<0) continue;
        if(!(b0&0x08)) continue;          /* Sync: Bit3 muss 1 sein */
        b1 = ms_get_to(2000000);
        b2 = ms_get_to(2000000);
        if(b1<0||b2<0) continue;
        dx = (b0&0x10)? (b1-256) : b1;    /* vorzeichenbehaftet */
        dy = (b0&0x20)? (b2-256) : b2;
        mx += dx; my -= dy;               /* Bildschirm-Y nach unten */
        if(mx<0)mx=0; if(mx>311)mx=311;
        if(my<0)my=0; if(my>191)my=191;
        CURX=mx; CURY=my;
        LEDR = b0&7;                      /* Tasten auf LEDs */
        if(b0&1) stamp(mx,my);            /* linke Taste: Block zeichnen */
        frame=((b0&0xff)<<16)|((b1&0xff)<<8)|(b2&0xff); (void)frame;
    }
    return 0;
}
`;
}


// PS/2-Maus UND -Tastatur gleichzeitig auf dem Grafik-SoC (soc_gfx): Maus ueber
// ps2_host (Zeiger), Tastatur ueber ps2_rx (eigenes Pin-Paar 73/74). Getippte
// Zeichen landen per eigenem 8x8-Font im Framebuffer + UART-Echo; die Maus
// bewegt den Hardware-Zeiger. Eigene Implementierung.
function fwMausTastatur() {
  return `
static volatile unsigned char *const FB = (volatile unsigned char*)0x03000000;
#define UART_ST (*(volatile unsigned int*)0x0200000C)
#define UART_TX (*(volatile unsigned int*)0x02000008)
#define LEDR    (*(volatile unsigned int*)0x02000000)
#define PS2M    (*(volatile unsigned int*)0x02000018)
#define PS2MT   (*(volatile unsigned int*)0x0200001C)
#define KBD     (*(volatile unsigned int*)0x02000040)
#define CURX    (*(volatile unsigned int*)0x02000030)
#define CURY    (*(volatile unsigned int*)0x02000034)
#define CUREN   (*(volatile unsigned int*)0x02000038)
static void uputc(char c){ while(UART_ST&1){} UART_TX=(unsigned char)c; }
static void uputs(const char*s){ while(*s) uputc(*s++); }
static void unl(void){ uputc(13); uputc(10); }

static const unsigned char font8[95][8] = {
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x20 */
  {0x20,0x20,0x20,0x20,0x20,0x00,0x20,0x00}, /* 0x21 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x22 */
  {0x50,0xf8,0x50,0x50,0xf8,0x50,0x00,0x00}, /* 0x23 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x24 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x25 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x26 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x27 */
  {0x10,0x20,0x40,0x40,0x40,0x20,0x10,0x00}, /* 0x28 */
  {0x40,0x20,0x10,0x10,0x10,0x20,0x40,0x00}, /* 0x29 */
  {0x00,0x88,0x50,0xf8,0x50,0x88,0x00,0x00}, /* 0x2a */
  {0x00,0x20,0x20,0x70,0x20,0x20,0x00,0x00}, /* 0x2b */
  {0x00,0x00,0x00,0x00,0x30,0x30,0x10,0x40}, /* 0x2c */
  {0x00,0x00,0x00,0x78,0x00,0x00,0x00,0x00}, /* 0x2d */
  {0x00,0x00,0x00,0x00,0x00,0x30,0x30,0x00}, /* 0x2e */
  {0x08,0x08,0x10,0x20,0x40,0x80,0x80,0x00}, /* 0x2f */
  {0x70,0x88,0x98,0xa8,0xc8,0x88,0x70,0x00}, /* 0x30 */
  {0x20,0x60,0x20,0x20,0x20,0x20,0x70,0x00}, /* 0x31 */
  {0x70,0x88,0x08,0x10,0x20,0x40,0xf8,0x00}, /* 0x32 */
  {0xf8,0x08,0x10,0x30,0x08,0x88,0x70,0x00}, /* 0x33 */
  {0x10,0x30,0x50,0x90,0xf8,0x10,0x10,0x00}, /* 0x34 */
  {0xf8,0x80,0xf0,0x08,0x08,0x88,0x70,0x00}, /* 0x35 */
  {0x30,0x40,0x80,0xf0,0x88,0x88,0x70,0x00}, /* 0x36 */
  {0xf8,0x08,0x10,0x20,0x40,0x40,0x40,0x00}, /* 0x37 */
  {0x70,0x88,0x88,0x70,0x88,0x88,0x70,0x00}, /* 0x38 */
  {0x70,0x88,0x88,0x78,0x08,0x10,0x60,0x00}, /* 0x39 */
  {0x00,0x30,0x30,0x00,0x30,0x30,0x00,0x00}, /* 0x3a */
  {0x00,0x30,0x30,0x00,0x30,0x30,0x10,0x40}, /* 0x3b */
  {0x10,0x20,0x40,0x80,0x40,0x20,0x10,0x00}, /* 0x3c */
  {0x00,0x00,0x78,0x00,0x78,0x00,0x00,0x00}, /* 0x3d */
  {0x40,0x20,0x10,0x08,0x10,0x20,0x40,0x00}, /* 0x3e */
  {0x70,0x88,0x08,0x10,0x20,0x00,0x20,0x00}, /* 0x3f */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x40 */
  {0x70,0x88,0x88,0xf8,0x88,0x88,0x88,0x00}, /* 0x41 */
  {0xf0,0x88,0x88,0xf0,0x88,0x88,0xf0,0x00}, /* 0x42 */
  {0x70,0x88,0x80,0x80,0x80,0x88,0x70,0x00}, /* 0x43 */
  {0xe0,0x90,0x88,0x88,0x88,0x90,0xe0,0x00}, /* 0x44 */
  {0xf8,0x80,0x80,0xf0,0x80,0x80,0xf8,0x00}, /* 0x45 */
  {0xf8,0x80,0x80,0xf0,0x80,0x80,0x80,0x00}, /* 0x46 */
  {0x70,0x88,0x80,0xb8,0x88,0x88,0x78,0x00}, /* 0x47 */
  {0x88,0x88,0x88,0xf8,0x88,0x88,0x88,0x00}, /* 0x48 */
  {0x70,0x20,0x20,0x20,0x20,0x20,0x70,0x00}, /* 0x49 */
  {0x38,0x10,0x10,0x10,0x90,0x90,0x60,0x00}, /* 0x4a */
  {0x88,0x90,0xa0,0xc0,0xa0,0x90,0x88,0x00}, /* 0x4b */
  {0x80,0x80,0x80,0x80,0x80,0x80,0xf8,0x00}, /* 0x4c */
  {0x88,0xd8,0xa8,0x88,0x88,0x88,0x88,0x00}, /* 0x4d */
  {0x88,0xc8,0xa8,0x98,0x88,0x88,0x88,0x00}, /* 0x4e */
  {0x70,0x88,0x88,0x88,0x88,0x88,0x70,0x00}, /* 0x4f */
  {0xf0,0x88,0x88,0xf0,0x80,0x80,0x80,0x00}, /* 0x50 */
  {0x70,0x88,0x88,0x88,0xa8,0x90,0x68,0x00}, /* 0x51 */
  {0xf0,0x88,0x88,0xf0,0xa0,0x90,0x88,0x00}, /* 0x52 */
  {0x78,0x80,0x80,0x70,0x08,0x08,0xf0,0x00}, /* 0x53 */
  {0xf8,0x20,0x20,0x20,0x20,0x20,0x20,0x00}, /* 0x54 */
  {0x88,0x88,0x88,0x88,0x88,0x88,0x70,0x00}, /* 0x55 */
  {0x88,0x88,0x88,0x88,0x88,0x50,0x20,0x00}, /* 0x56 */
  {0x88,0x88,0x88,0x88,0xa8,0xd8,0x88,0x00}, /* 0x57 */
  {0x88,0x88,0x50,0x20,0x50,0x88,0x88,0x00}, /* 0x58 */
  {0x88,0x88,0x50,0x20,0x20,0x20,0x20,0x00}, /* 0x59 */
  {0xf8,0x08,0x10,0x20,0x40,0x80,0xf8,0x00}, /* 0x5a */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x5b */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x5c */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x5d */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x5e */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x5f */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x60 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x61 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x62 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x63 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x64 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x65 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x66 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x67 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x68 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x69 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x6a */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x6b */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x6c */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x6d */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x6e */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x6f */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x70 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x71 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x72 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x73 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x74 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x75 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x76 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x77 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x78 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x79 */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x7a */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x7b */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x7c */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x7d */
  {0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, /* 0x7e */
};

static const unsigned char sctab[256] = {
  [0x1C]='A',[0x32]='B',[0x21]='C',[0x23]='D',[0x24]='E',[0x2B]='F',[0x34]='G',
  [0x33]='H',[0x43]='I',[0x3B]='J',[0x42]='K',[0x4B]='L',[0x3A]='M',[0x31]='N',
  [0x44]='O',[0x4D]='P',[0x15]='Q',[0x2D]='R',[0x1B]='S',[0x2C]='T',[0x3C]='U',
  [0x2A]='V',[0x1D]='W',[0x22]='X',[0x35]='Y',[0x1A]='Z',
  [0x16]='1',[0x1E]='2',[0x26]='3',[0x25]='4',[0x2E]='5',[0x36]='6',[0x3D]='7',
  [0x3E]='8',[0x46]='9',[0x45]='0',[0x29]=' ',[0x5A]=13,[0x66]=8,[0x4E]='-',[0x49]='.'
};
static int kb_brk = 0;
static int kb_getc(void){
    unsigned v = KBD;
    if(!(v & 0x100)) return -1;
    unsigned sc = v & 0xFF;
    if(sc==0xF0){ kb_brk=1; return -1; }
    if(kb_brk){ kb_brk=0; return -1; }
    return sctab[sc] ? sctab[sc] : -1;
}

static void draw_char(int col, int row, int ch){
    int r,p,idx,by; const unsigned char *g;
    if(ch<0x20 || ch>0x7E) ch=' ';
    g = font8[ch-0x20]; by = col*2;
    for(r=0;r<8;r++){
        unsigned char bits=g[r], left=0, right=0;
        for(p=0;p<4;p++) if(bits & (0x80>>p)) left  |= (3 << ((3-p)*2));
        for(p=0;p<4;p++) if(bits & (0x08>>p)) right |= (3 << ((3-p)*2));
        idx = (row*8+r)*80 + by;
        FB[idx]=left; FB[idx+1]=right;
    }
}

/* ms_send mit Timeout: liefert 1, wenn das Gerät getaktet hat (busy fiel),
   sonst 0 (keine Maus angeschlossen) – so hängt die Firmware ohne Maus nicht. */
static int ms_send(int b){ long t;
    for(t=0;t<100000 && (PS2MT&1);t++){}
    PS2MT=b;
    for(t=0;t<100000 && !(PS2MT&1);t++){}
    for(t=0;t<3000000 && (PS2MT&1);t++){}
    return (PS2MT&1)?0:1; }
static int  ms_get_to(long to){ while(to-->0){ unsigned v=PS2M; if(v&0x100) return v&0xff; } return -1; }
static void fb_fill(unsigned char b){ int i; for(i=0;i<16000;i++) FB[i]=b; }
static void stamp(int x,int y){ int bx=x>>2,dy,yy,a; if(bx<0||bx>=80) return;
    for(dy=0;dy<4;dy++){ yy=y+dy; if(yy<0||yy>199) continue; a=yy*80+bx; FB[a]=0xAA; } }

int main(void){
    int b0,b1,b2,dx,dy,c; int mx=160,my=100; int tc=0,tr=0; int mouse;
    fb_fill(0x00);
    CURX=mx; CURY=my; CUREN=1;
    uputs("Maus + Tastatur"); unl();
    mouse = ms_send(0xFF);                       /* Maus zuruecksetzen (mit Timeout) */
    if(mouse){ ms_get_to(4000000); ms_get_to(4000000); ms_get_to(4000000);
               ms_send(0xF4); ms_get_to(4000000); uputs("Maus + Tastatur bereit"); }
    else       uputs("Nur Tastatur (keine Maus erkannt)");
    unl();
    for(;;){
        c = kb_getc();
        if(c > 0){
            uputc((char)c);
            if(c==13){ tc=0; if(++tr>=24) tr=0; }
            else if(c==8){ if(tc>0){ tc--; draw_char(tc,tr,' '); } }
            else { draw_char(tc,tr,c); if(++tc>=40){ tc=0; if(++tr>=24) tr=0; } }
        }
        b0 = mouse ? ms_get_to(2000) : -1;
        if(b0>=0 && (b0&0x08)){
            b1 = ms_get_to(2000000); b2 = ms_get_to(2000000);
            if(b1>=0 && b2>=0){
                dx = (b0&0x10)? (b1-256) : b1;
                dy = (b0&0x20)? (b2-256) : b2;
                mx += dx; my -= dy;
                if(mx<0)mx=0; if(mx>311)mx=311;
                if(my<0)my=0; if(my>191)my=191;
                CURX=mx; CURY=my; LEDR=b0&7;
                if(b0&1) stamp(mx,my);
            }
        }
    }
    return 0;
}
`;
}

function fwFat() {
  return FW_HEADER + RT_C + FAT_C + `
// Blockgerät für FAT = SD-Karte
int disk_read(unsigned int lba, unsigned char *buf){ return sd_read_block(lba, buf); }
int disk_write(unsigned int lba, const unsigned char *buf){ return sd_write_block(lba, buf); }

// FAT-Demo: Karte mounten, Datei HALLO.TXT schreiben und zurücklesen.
int main(void){
    unsigned char buf[80]; FFILE f; int n, i;
    const char *msg = "Hallo von RISC-V auf SD-Karte!\\n";
    unsigned len = 0; while (msg[len]) len++;
    uart_puts("FAT-Test startet\\n");
    if (sd_init())    { uart_puts("SD-Init fehlgeschlagen\\n");  GPIO_OUT=0x20; while(1){} }
    if (fat_mount())  { uart_puts("Mount fehlgeschlagen\\n");    GPIO_OUT=0x21; while(1){} }
    uart_puts("Dateisystem gemountet\\n");
    if (fat_create("HALLO.TXT", &f)) { uart_puts("Anlegen fehlgeschlagen\\n"); GPIO_OUT=0x22; while(1){} }
    if (fat_write(&f, (const unsigned char*)msg, len)) { uart_puts("Schreiben fehlgeschlagen\\n"); GPIO_OUT=0x23; while(1){} }
    uart_puts("HALLO.TXT geschrieben\\n");
    if (fat_open("HALLO.TXT", &f)) { uart_puts("Oeffnen fehlgeschlagen\\n"); GPIO_OUT=0x24; while(1){} }
    n = fat_read(&f, buf, sizeof(buf));
    uart_puts("Inhalt: ");
    for (i=0;i<n;i++) uart_putc(buf[i]);
    GPIO_OUT = (n > 0 && buf[0]=='H') ? 0x0A : 0x30;   // Erfolg -> 0x0A
    while(1){}
    return 0;
}
`;
}

// Seriell -> SD-Karte: empfängt über UART Dateien und legt sie per FAT auf der
// SD-Karte ab. Protokoll (Host -> Board): das Board sendet das Bereit-Byte 0x06,
// dann sendet der Host  0x7E (Sync) + 1 Byte Namenslänge + Name (8.3, z. B.
// "PROG.BIN") + 4-Byte-Länge (LE) + Daten. Das Board schreibt die Datei und
// antwortet mit 0x06 (ok) bzw. 0x15 (Fehler). Läuft in einer Schleife – es
// lassen sich mehrere Dateien nacheinander übertragen. Passend zum IDE-Plugin
// „Datei auf SD-Karte (seriell)". RAM auf >= 12288 Wörter stellen (16-KiB-Puffer).
function fwSer2Sd() {
  return FW_HEADER + RT_C + FAT_C + `
// Blockgerät für FAT = SD-Karte
int disk_read(unsigned int lba, unsigned char *buf){ return sd_read_block(lba, buf); }
int disk_write(unsigned int lba, const unsigned char *buf){ return sd_write_block(lba, buf); }

#define MAXF (16*1024)                 /* max. Dateigröße pro Übertragung */
static unsigned char fbuf[MAXF];
static char fname[16];

static void put_hex(unsigned v){ const char*h="0123456789ABCDEF"; uart_putc(h[(v>>4)&0xf]); uart_putc(h[v&0xf]); }

int main(void){
    FFILE f; int i, c, nl; unsigned len;
    uart_puts("Seriell->SD bereit\\r\\n");
    if (sd_init())   { uart_puts("SD-Init fehlgeschlagen\\r\\n"); GPIO_OUT=0x20; }
    else if (fat_mount()){ uart_puts("Mount fehlgeschlagen\\r\\n"); GPIO_OUT=0x21; }
    else uart_puts("SD gemountet - sende Datei vom PC\\r\\n");

    for(;;){
        uart_putc(0x06);                              /* Bereit-Byte */
        c = uart_getc_to(8000000);                    /* auf Sync warten */
        if (c != 0x7E) continue;                      /* nichts -> erneut 0x06 */

        nl = uart_getc();                             /* Namenslänge */
        if (nl < 1) nl = 1; if (nl > 12) nl = 12;
        for (i=0;i<nl;i++) fname[i] = (char)uart_getc();
        fname[nl] = 0;

        { int l0=uart_getc(), l1=uart_getc(), l2=uart_getc(), l3=uart_getc();
          len = (unsigned)l0 | ((unsigned)l1<<8) | ((unsigned)l2<<16) | ((unsigned)l3<<24); }

        for (i=0;i<(int)len;i++){ int b=uart_getc(); if (i<MAXF) fbuf[i]=(unsigned char)b; }
        if (len > MAXF) len = MAXF;                   /* Rest verworfen */

        GPIO_OUT = 0x04;
        if (fat_create(fname, &f) || fat_write(&f, fbuf, len)){
            uart_putc(0x15);                          /* NAK = Fehler */
            uart_puts("\\r\\nFehler beim Schreiben von "); uart_puts(fname); uart_puts("\\r\\n");
            GPIO_OUT = 0x22;
        } else {
            uart_putc(0x06);                          /* ACK = ok */
            uart_puts("\\r\\nGeschrieben: "); uart_puts(fname);
            uart_puts(" ("); put_hex((len>>8)&0xff); put_hex(len&0xff); uart_puts(" Byte)\\r\\n");
            GPIO_OUT = 0x0A;
        }
    }
    return 0;
}
`;
}

// Mini-Kernel: winziges kooperatives Multitasking auf dem generischen SoC.
// Einstieg main() (startS() ruft main); ctx_switch als top-level asm-Block.
// Auf echtem PicoRV32 (iverilog-SoC-Sim) verifiziert. Siehe linux-baukasten/.
function fwMiniKernel() {
  return `/* NanoSipeed Mini-Kernel – kooperatives Multitasking auf PicoRV32 (RV32I).
   Drei Tasks laufen unabhaengig: A=LED-Blinken, B=Lauflicht, C=UART-Zaehler.
   Kontextwechsel in ctx_switch (unten als asm). Kein Linux – ein eigener,
   kleiner Kernel, der in die BRAM passt. Details: linux-baukasten/01-minikernel. */
${FW_HEADER}

/* --- Kontextwechsel (RV32I): sichert ra+s0..s11, tauscht sp --- */
asm(
".global ctx_switch\\n"
"ctx_switch:\\n"
"  addi sp,sp,-52\\n"
"  sw ra,0(sp)\\n  sw s0,4(sp)\\n  sw s1,8(sp)\\n  sw s2,12(sp)\\n"
"  sw s3,16(sp)\\n sw s4,20(sp)\\n sw s5,24(sp)\\n sw s6,28(sp)\\n"
"  sw s7,32(sp)\\n sw s8,36(sp)\\n sw s9,40(sp)\\n sw s10,44(sp)\\n sw s11,48(sp)\\n"
"  sw sp,0(a0)\\n"
"  mv sp,a1\\n"
"  lw ra,0(sp)\\n  lw s0,4(sp)\\n  lw s1,8(sp)\\n  lw s2,12(sp)\\n"
"  lw s3,16(sp)\\n lw s4,20(sp)\\n lw s5,24(sp)\\n lw s6,28(sp)\\n"
"  lw s7,32(sp)\\n lw s8,36(sp)\\n lw s9,40(sp)\\n lw s10,44(sp)\\n lw s11,48(sp)\\n"
"  addi sp,sp,52\\n"
"  ret\\n"
);
extern void ctx_switch(unsigned **old_sp, unsigned *new_sp);

#define CLK_HZ   27000000u
#ifndef MS_TICKS
#define MS_TICKS (CLK_HZ / 1000u)
#endif

static void uart_dec(unsigned v) {
    static const unsigned pow10[10] = {
        1000000000u,100000000u,10000000u,1000000u,100000u,10000u,1000u,100u,10u,1u };
    int started = 0;
    for (int i = 0; i < 10; i++) {
        unsigned d = 0;
        while (v >= pow10[i]) { v -= pow10[i]; d++; }
        if (d || started || i == 9) { uart_putc('0' + d); started = 1; }
    }
}

#define MAXTASKS 4
#define STACKW   256
typedef void (*taskfn)(void);
static unsigned task_stack[MAXTASKS][STACKW];
static unsigned *task_sp[MAXTASKS];
static int ntasks = 0;
static int cur = 0;
static unsigned *boot_sp;

static void task_create(taskfn entry) {
    int i = ntasks++;
    unsigned *sp = &task_stack[i][STACKW];
    sp -= 13;
    sp[0] = (unsigned)entry;
    for (int k = 1; k < 13; k++) sp[k] = 0;
    task_sp[i] = sp;
}
void yield(void) {
    int prev = cur;
    cur = cur + 1;
    if (cur >= ntasks) cur = 0;
    if (cur == prev) return;
    ctx_switch(&task_sp[prev], task_sp[cur]);
}
void k_sleep_ms(unsigned ms) {
    while (ms--) { unsigned t0 = TIMER; while ((TIMER - t0) < MS_TICKS) yield(); }
}
static void sched_start(void) { cur = 0; ctx_switch(&boot_sp, task_sp[0]); }

static volatile unsigned leds = 0;
static void set_led(int bit, int on) {
    if (on) leds |= (1u << bit); else leds &= ~(1u << bit);
    GPIO_OUT = leds & 0x3f;
}
static void task_a(void) { int on=0; for(;;){ on=!on; set_led(0,on); uart_puts("[A] blink\\n"); k_sleep_ms(200);} }
static void task_b(void) { int p=1; for(;;){ set_led(1,p==1); set_led(2,p==2); set_led(3,p==3); p=(p==3)?1:p+1; uart_puts("[B] run\\n"); k_sleep_ms(120);} }
static void task_c(void) { unsigned n=0; for(;;){ uart_puts("[C] tick "); uart_dec(n++); uart_putc('\\n'); k_sleep_ms(300);} }

void main(void) {
    uart_puts("\\nNanoSipeed Mini-Kernel (kooperativ) auf PicoRV32\\n");
    uart_puts("Tasks: A=blink B=lauflicht C=zaehler\\n\\n");
    task_create(task_a);
    task_create(task_b);
    task_create(task_c);
    sched_start();
    for (;;) { }
}
`;
}

// SoC-Varianten: generic (nur Logik, UI-RAM) / hdmi (Textbildschirm) / gfx (Grafik).
// Die HDMI-/Grafik-Tops sind feste Core-Dateien mit fester RAM-Größe (WORDS).
const SOC_VARIANTS = {
  generic: { top: 'soc_top',  words: null, cst: 'generic',
    label: 'Generisch (LED/UART/SD, RAM einstellbar)' },
  hdmi:    { top: 'soc_hdmi', words: 8192, cst: 'soc_hdmi.cst',
    label: 'HDMI-Text (Terminal/ZX80/C64)' },
  gfx:     { top: 'soc_gfx',  words: 12288, cst: 'soc_gfx.cst',
    label: 'HDMI-Grafik (CPC/Apple II/Maus)' },
};

const FIRMWARES = [
  { id: 'blink', name: 'Lauflicht + UART „Hello“', soc: 'generic', code: exampleC() },
  { id: 'ledcount', name: 'LED-Binärzähler', soc: 'generic', code: fwLedCount() },
  { id: 'buttons', name: 'Taster → LEDs', soc: 'generic', code: fwButtons() },
  { id: 'uartcount', name: 'UART-Zähler (0–9)', soc: 'generic', code: fwUartCount() },
  { id: 'sdblock', name: 'SD-Karte: Block schreiben + lesen', soc: 'generic', code: fwSdBlock() },
  { id: 'fat', name: 'SD-Karte: FAT – Datei schreiben + lesen', soc: 'generic', code: fwFat() },
  { id: 'ser2sd', name: 'Seriell → SD-Karte (Datei vom PC empfangen)', soc: 'generic', code: fwSer2Sd() },
  { id: 'minikernel', name: 'Mini-Kernel (Multitasking, kooperativ)', soc: 'generic', code: fwMiniKernel() },
  { id: 'terminal', name: 'HDMI-Terminal (UART → Bildschirm)', soc: 'hdmi', code: fwTerminal() },
  { id: 'zx80', name: 'ZX80-Z80-Emulator → HDMI', soc: 'hdmi', code: fwZx80() },
  { id: 'c64', name: 'C64-6502-Emulator → HDMI', soc: 'hdmi', code: fwC64() },
  { id: 'cpc', name: 'CPC 6128 (Z80) → HDMI-Grafik', soc: 'gfx', code: fwCpc() },
  { id: 'apple2', name: 'Apple II (6502) → HDMI-Grafik', soc: 'gfx', code: fwApple2() },
  { id: 'maus', name: 'PS/2-Maus → HDMI-Grafik (Mauszeiger)', soc: 'gfx', code: fwMaus() },
  { id: 'maustast', name: 'PS/2-Maus + Tastatur → HDMI-Grafik', soc: 'gfx', code: fwMausTastatur() },
];

function startS() {
  return `/* Startup für PicoRV32: Stackpointer setzen, .bss nullen, main() aufrufen.
   Das Nullen ist nötig, weil firmware.hex nur die geladenen Abschnitte abdeckt –
   uninitialisierte C-Globals (z. B. Tastaturzustand) wären sonst undefiniert. */
    .section .text.init
    .global _start
_start:
    la   sp, _stack_top
    la   t0, _sbss
    la   t1, _ebss
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  call main
3:  j    3b
`;
}

function linker(words) {
  const len = (words * 4);
  return `/* Linker-Script: alles ins RAM ab Adresse 0 */
MEMORY {
    RAM (rwx) : ORIGIN = 0x00000000, LENGTH = ${len}
}
ENTRY(_start)
SECTIONS {
    . = 0x00000000;
    .text   : { *(.text.init) *(.text*) } > RAM
    .rodata : { *(.rodata*) *(.srodata*) } > RAM
    .data   : { *(.data*) *(.sdata*) } > RAM
    .bss (NOLOAD) : {
        . = ALIGN(4);
        _sbss = .;
        *(.bss*) *(.sbss*) *(COMMON)
        . = ALIGN(4);
        _ebss = .;
    } > RAM
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
`;
}

function socVerilog(words) {
  words = Math.max(256, parseInt(words || DEFAULT_WORDS, 10));
  const aw = Math.ceil(Math.log2(words));        // Adressbits für Wortindex
  const hi = aw + 1;                             // oberes Bit in mem_addr[hi:2]
  const ramBytes = words * 4;
  const stackHex = (ramBytes >>> 0).toString(16).toUpperCase().padStart(8, '0');
  const divisor = Math.round(CLK_FREQ / BAUD);

  return `// Automatisch erzeugt von NanoSipeed IDE
// RISC-V-SoC (PicoRV32) für Tang Nano 20K  (GW2AR-18C)
// RAM: ${words} Wörter (${ramBytes} Bytes). Benötigt picorv32.v + firmware.hex.
\`default_nettype none

module soc_top (
    input  wire        clk27,
    output wire [5:0]  led,
    input  wire [1:0]  btn,
    output wire        uart_tx,
    input  wire        uart_rx,
    output wire        sd_sck,
    output wire        sd_mosi,
    input  wire        sd_miso,
    output wire        sd_cs
);
    // ---- Reset: nach 256 Takten freigeben ----
    reg [7:0] rstcnt = 8'd0;
    wire resetn = rstcnt[7];
    always @(posedge clk27) if (!resetn) rstcnt <= rstcnt + 8'd1;

    // ---- CPU-Speicherbus ----
    wire        mem_valid, mem_instr, mem_ready;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    reg  [31:0] mem_rdata;

    picorv32 #(
        .PROGADDR_RESET(32'h0000_0000),
        .STACKADDR     (32'h${stackHex}),
        .BARREL_SHIFTER(1),
        .COMPRESSED_ISA(0),
        .ENABLE_MUL(0),
        .ENABLE_DIV(0),
        .ENABLE_IRQ(0)
    ) cpu (
        .clk        (clk27),
        .resetn     (resetn),
        .trap       (),
        .mem_valid  (mem_valid),
        .mem_instr  (mem_instr),
        .mem_ready  (mem_ready),
        .mem_addr   (mem_addr),
        .mem_wdata  (mem_wdata),
        .mem_wstrb  (mem_wstrb),
        .mem_rdata  (mem_rdata),
        .mem_la_read(), .mem_la_write(), .mem_la_addr(), .mem_la_wdata(), .mem_la_wstrb(),
        .pcpi_valid(), .pcpi_insn(), .pcpi_rs1(), .pcpi_rs2(),
        .pcpi_wr(1'b0), .pcpi_rd(32'b0), .pcpi_wait(1'b0), .pcpi_ready(1'b0),
        .irq(32'b0), .eoi(),
        .trace_valid(), .trace_data()
    );

    // ---- Adressdekodierung ----
    localparam [31:0] ADDR_GPIO_OUT = 32'h0200_0000;
    localparam [31:0] ADDR_GPIO_IN  = 32'h0200_0004;
    localparam [31:0] ADDR_UART_TX  = 32'h0200_0008;
    localparam [31:0] ADDR_UART_ST  = 32'h0200_000C;
    localparam [31:0] ADDR_CYCLES   = 32'h0200_0010;
    localparam [31:0] ADDR_UART_RX  = 32'h0200_0014;  // gelesenes Byte (RX)
    localparam [31:0] ADDR_SD_CTRL  = 32'h0200_0020;  // bit0=init bit1=read bit2=write / busy,ready,error
    localparam [31:0] ADDR_SD_BLK   = 32'h0200_0024;  // Blocknummer (LBA)
    localparam [31:0] ADDR_SD_DATA  = 32'h0200_0028;  // Pufferbyte, Zeiger auto-inkrement
    localparam [31:0] ADDR_SD_IDX   = 32'h0200_002C;  // Pufferzeiger setzen

    wire is_ram  = (mem_addr < 32'd${ramBytes});
    wire is_gout = (mem_addr == ADDR_GPIO_OUT);
    wire is_gin  = (mem_addr == ADDR_GPIO_IN);
    wire is_utx  = (mem_addr == ADDR_UART_TX);
    wire is_ust  = (mem_addr == ADDR_UART_ST);
    wire is_urx  = (mem_addr == ADDR_UART_RX);
    wire is_cyc  = (mem_addr == ADDR_CYCLES);
    wire is_sdctrl = (mem_addr == ADDR_SD_CTRL);
    wire is_sdblk  = (mem_addr == ADDR_SD_BLK);
    wire is_sddata = (mem_addr == ADDR_SD_DATA);
    wire is_sdidx  = (mem_addr == ADDR_SD_IDX);

    // ---- RAM (wird als BSRAM synthetisiert, init aus firmware.hex) ----
    reg [31:0] ram [0:${words - 1}];
    initial $readmemh("firmware.hex", ram);
    wire [${aw - 1}:0] widx = mem_addr[${hi}:2];

    // ---- Peripherie ----
    reg  [5:0] gpio_out = 6'd0;
    reg [31:0] cycles = 32'd0;          // frei laufender Zyklenzähler (Timer)
    always @(posedge clk27) cycles <= cycles + 32'd1;
    wire [1:0] btn_lvl  = ~btn;        // Taster aktiv-LOW -> gedrückt = 1
    assign led = ~gpio_out;            // LEDs aktiv-LOW -> Register-1 = LED an

    reg        uart_start;
    reg  [7:0] uart_byte;
    wire       uart_busy;
    uart_tx #(.DIVISOR(${divisor})) utx (
        .clk(clk27), .start(uart_start), .data(uart_byte),
        .tx(uart_tx), .busy(uart_busy)
    );

    // ---- UART-Empfänger (für Seriell -> SD-Karte usw.) ----
    wire [7:0] urx_data; wire urx_ready;
    uart_rx #(.DIVISOR(${divisor})) urx (
        .clk(clk27), .rx(uart_rx), .data(urx_data), .ready(urx_ready)
    );
    reg [7:0] rx_byte = 8'd0; reg rx_have = 1'b0;

    // ---- SD-Karte (SPI-Blockcontroller) ----
    reg         sd_init = 0, sd_read = 0, sd_write = 0;
    reg  [31:0] sd_blk = 0;
    reg  [8:0]  sd_ptr = 0, sd_waddr = 0;
    reg  [7:0]  sd_wdata = 0;
    reg         sd_we = 0;
    wire [7:0]  sd_rdata;
    wire        sd_busy, sd_ready, sd_error;
    sd_spi #(.DIV(34)) u_sd (
        .clk(clk27), .rst(!resetn), .init_start(sd_init), .read_start(sd_read),
        .write_start(sd_write), .blk(sd_blk), .host_we(sd_we), .host_waddr(sd_waddr),
        .host_wdata(sd_wdata), .host_raddr(sd_ptr), .host_rdata(sd_rdata),
        .busy(sd_busy), .ready(sd_ready), .error(sd_error),
        .sck(sd_sck), .mosi(sd_mosi), .miso(sd_miso), .cs(sd_cs)
    );

    // ---- Bus-Handshake (1 Takt Latenz) ----
    reg ready;
    assign mem_ready = ready;

    always @(posedge clk27) begin
        ready      <= 1'b0;
        uart_start <= 1'b0;
        sd_init    <= 1'b0;
        sd_read    <= 1'b0;
        sd_write   <= 1'b0;
        sd_we      <= 1'b0;
        if (urx_ready) begin rx_byte <= urx_data; rx_have <= 1'b1; end
        if (mem_valid && !ready) begin
            ready    <= 1'b1;
            mem_rdata <= 32'h0000_0000;
            if (is_ram) begin
                mem_rdata <= ram[widx];
                if (mem_wstrb[0]) ram[widx][ 7: 0] <= mem_wdata[ 7: 0];
                if (mem_wstrb[1]) ram[widx][15: 8] <= mem_wdata[15: 8];
                if (mem_wstrb[2]) ram[widx][23:16] <= mem_wdata[23:16];
                if (mem_wstrb[3]) ram[widx][31:24] <= mem_wdata[31:24];
            end else if (is_gout) begin
                if (mem_wstrb[0]) gpio_out <= mem_wdata[5:0];
                mem_rdata <= {26'b0, gpio_out};
            end else if (is_gin) begin
                mem_rdata <= {30'b0, btn_lvl};
            end else if (is_utx) begin
                if (|mem_wstrb) begin
                    uart_byte  <= mem_wdata[7:0];
                    uart_start <= 1'b1;
                end
            end else if (is_ust) begin
                mem_rdata <= {30'b0, rx_have, uart_busy};
            end else if (is_urx) begin
                mem_rdata <= {24'b0, rx_byte}; rx_have <= 1'b0;
            end else if (is_cyc) begin
                mem_rdata <= cycles;
            end else if (is_sdctrl) begin
                if (|mem_wstrb) begin
                    sd_init  <= mem_wdata[0];
                    sd_read  <= mem_wdata[1];
                    sd_write <= mem_wdata[2];
                end
                mem_rdata <= {29'b0, sd_error, sd_ready, sd_busy};
            end else if (is_sdblk) begin
                if (|mem_wstrb) sd_blk <= mem_wdata;
                mem_rdata <= sd_blk;
            end else if (is_sdidx) begin
                if (|mem_wstrb) sd_ptr <= mem_wdata[8:0];
                mem_rdata <= {23'b0, sd_ptr};
            end else if (is_sddata) begin
                if (|mem_wstrb) begin
                    sd_waddr <= sd_ptr; sd_wdata <= mem_wdata[7:0]; sd_we <= 1'b1;
                end
                mem_rdata <= {24'b0, sd_rdata};
                sd_ptr <= sd_ptr + 9'd1;         // Zeiger nach jedem Zugriff weiter
            end
        end
    end
endmodule

// -------- Einfacher UART-Sender (8N1) --------
module uart_tx #(
    parameter DIVISOR = 234
) (
    input  wire       clk,
    input  wire       start,
    input  wire [7:0] data,
    output reg        tx,
    output wire       busy
);
    reg [31:0] clkcnt  = 0;
    reg [3:0]  bitidx  = 0;
    reg [9:0]  frame   = 10'b11_1111_1111;
    reg        sending = 1'b0;
    assign busy = sending;
    initial tx = 1'b1;

    always @(posedge clk) begin
        if (!sending) begin
            tx <= 1'b1;
            if (start) begin
                frame   <= {1'b1, data, 1'b0}; // [0]=Start(0) ... [9]=Stop(1)
                bitidx  <= 4'd0;
                clkcnt  <= 0;
                sending <= 1'b1;
            end
        end else begin
            tx <= frame[bitidx];
            if (clkcnt == DIVISOR - 1) begin
                clkcnt <= 0;
                if (bitidx == 4'd9) sending <= 1'b0;
                else bitidx <= bitidx + 4'd1;
            end else begin
                clkcnt <= clkcnt + 1;
            end
        end
    end
endmodule
`;
}

function socCst() {
  const C = [];
  C.push('// RISC-V-SoC Constraints – Tang Nano 20K (NanoSipeed IDE)');
  C.push('IO_LOC  "clk27" 4;');
  C.push('IO_PORT "clk27" IO_TYPE=LVCMOS33;');
  const ledPins = ['15', '16', '17', '18', '19', '20'];
  ledPins.forEach((p, i) => {
    C.push(`IO_LOC  "led[${i}]" ${p};`);
    C.push(`IO_PORT "led[${i}]" IO_TYPE=LVCMOS33 DRIVE=8;`);
  });
  C.push('IO_LOC  "btn[0]" 88;');
  C.push('IO_PORT "btn[0]" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "btn[1]" 87;');
  C.push('IO_PORT "btn[1]" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "uart_tx" 69;');
  C.push('IO_PORT "uart_tx" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "uart_rx" 70;');
  C.push('IO_PORT "uart_rx" IO_TYPE=LVCMOS33 PULL_MODE=UP;');
  // microSD-Slot (SPI-Modus)
  C.push('IO_LOC  "sd_sck" 83;\nIO_PORT "sd_sck" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "sd_mosi" 82;\nIO_PORT "sd_mosi" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "sd_miso" 84;\nIO_PORT "sd_miso" IO_TYPE=LVCMOS33 PULL_MODE=UP;');
  C.push('IO_LOC  "sd_cs" 81;\nIO_PORT "sd_cs" IO_TYPE=LVCMOS33;');
  return C.join('\n') + '\n';
}

/* Testbench für die SoC-Simulation (Icarus Verilog). Taktet die CPU und gibt
 * die Top-Signale + SoC-internen Signale (gpio_out, mem_*, uart) als VCD aus. */
function socTestbench(cycles) {
  cycles = Math.max(100, parseInt(cycles || 20000, 10));
  return [
    '`timescale 1ns/1ps',
    'module tb;',
    '  reg clk27 = 0;',
    "  reg [1:0] btn = 2'b11;   // Taster losgelassen (aktiv LOW)",
    '  wire [5:0] led;',
    '  wire uart_tx;',
    "  reg  uart_rx = 1'b1;   // Ruhepegel high (kein Empfang in dieser Testbench)",
    '  wire sd_sck, sd_mosi, sd_cs; wire sd_miso;',
    '  soc_top dut (.clk27(clk27), .led(led), .btn(btn), .uart_tx(uart_tx), .uart_rx(uart_rx),',
    '    .sd_sck(sd_sck), .sd_mosi(sd_mosi), .sd_miso(sd_miso), .sd_cs(sd_cs));',
    '  sd_model sdcard (.clk(clk27), .cs(sd_cs), .sck(sd_sck), .mosi(sd_mosi), .miso(sd_miso));',
    '  always #18.5 clk27 = ~clk27;   // ~27 MHz',
    '  initial begin',
    '    $dumpfile("sim.vcd");',
    '    $dumpvars(1, tb);',
    '    $dumpvars(1, dut);',
    `    repeat (${cycles}) @(posedge clk27);`,
    '    $finish;',
    '  end',
    'endmodule',
    '',
  ].join('\n');
}

window.Soc = {
  DEFAULT_WORDS, CLK_FREQ, BAUD,
  exampleC, startS, linker, socVerilog, socCst, socTestbench, FIRMWARES, SOC_VARIANTS, FAT_C,
};
