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

static void uart_putc(char c) { while (UART_STAT & 1) { } UART_DATA = (unsigned char)c; }
static void uart_puts(const char *s) { while (*s) uart_putc(*s++); }
static void delay(volatile unsigned int n) { while (n--) { } }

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

static unsigned rd16(const unsigned char *p){ return p[0] | (p[1]<<8); }
static unsigned rd32(const unsigned char *p){ return p[0] | (p[1]<<8) | (p[2]<<16) | ((unsigned)p[3]<<24); }
static void wr16(unsigned char *p, unsigned v){ p[0]=v; p[1]=v>>8; }
static void wr32(unsigned char *p, unsigned v){ p[0]=v; p[1]=v>>8; p[2]=v>>16; p[3]=v>>24; }

typedef struct { unsigned clus, size, dir_lba, dir_off; } FFILE;

int fat_mount(void){
    if (disk_read(0, fat_buf)) return -1;
    f_part = 0;
    if (rd16(fat_buf+11) != 512){                 /* kein VBR -> MBR */
        f_part = rd32(fat_buf + 0x1BE + 8);
        if (disk_read(f_part, fat_buf)) return -1;
    }
    if (rd16(fat_buf+11) != 512) return -2;        /* keine 512-Byte-Sektoren */
    f_spc    = fat_buf[13];
    unsigned rsvd = rd16(fat_buf+14);
    f_nfats  = fat_buf[16];
    f_rootent= rd16(fat_buf+17);
    unsigned tot16 = rd16(fat_buf+19);
    unsigned fsz16 = rd16(fat_buf+22);
    unsigned tot32 = rd32(fat_buf+32);
    unsigned fsz32 = rd32(fat_buf+36);
    f_rootclus = rd32(fat_buf+44);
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
        return rd16(fat_buf + (off%512));
    } else {
        unsigned off = c*4;
        if (disk_read(f_fatbeg + off/512, fat_buf)) return 0x0FFFFFFF;
        return rd32(fat_buf + (off%512)) & 0x0FFFFFFF;
    }
}
static int fat_set(unsigned c, unsigned v){
    unsigned i, off = (f_type==16) ? c*2 : c*4;
    unsigned sec = off/512, o = off%512;
    for (i=0; i<f_nfats; i++){
        if (disk_read(f_fatbeg + i*f_fatsz + sec, fat_buf)) return -1;
        if (f_type==16) wr16(fat_buf+o, v & 0xFFFF); else wr32(fat_buf+o, v & 0x0FFFFFFF);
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
                        fp->clus = (rd16(d+0x14)<<16) | rd16(d+0x1A);
                        fp->size = rd32(d+0x1C);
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
    wr16(d+0x14, (fp->clus>>16)&0xFFFF);
    wr16(d+0x1A, fp->clus&0xFFFF);
    wr32(d+0x1C, fp->size);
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
#define LEDR    (*(volatile unsigned int*)0x02000000)
static volatile unsigned char *const VRAM = (volatile unsigned char*)0x03000000;
#define COLS 80
#define ROWS 60
static unsigned char scr[ROWS*COLS];
static int cr, cc;

static void uart_putc(char c){ while(UART_ST & 1){} UART_TX=(unsigned char)c; }
static void uart_puts(const char*s){ while(*s) uart_putc(*s++); }
static int uart_getc(void){ while(!((UART_ST>>1)&1)){} return UART_RX & 0xff; }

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
    uart_puts("\\r\\n");
    for(;;){
        int c = uart_getc();
        LEDR = cr & 0x3f;
        uart_putc((char)c);                 /* Echo */
        if(c=='\\r') uart_putc('\\n');
        putscreen((unsigned char)c);
        if(c=='\\r'){ putscreen('>'); putscreen(' '); }
    }
    return 0;
}
`;

function fwTerminal() { return RT_C + TERM_C; }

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

const FIRMWARES = [
  { id: 'blink', name: 'Lauflicht + UART „Hello“', code: exampleC() },
  { id: 'ledcount', name: 'LED-Binärzähler', code: fwLedCount() },
  { id: 'buttons', name: 'Taster → LEDs', code: fwButtons() },
  { id: 'uartcount', name: 'UART-Zähler (0–9)', code: fwUartCount() },
  { id: 'sdblock', name: 'SD-Karte: Block schreiben + lesen', code: fwSdBlock() },
  { id: 'fat', name: 'SD-Karte: FAT – Datei schreiben + lesen', code: fwFat() },
  { id: 'terminal', name: 'HDMI-Terminal (UART → Bildschirm)', code: fwTerminal() },
];

function startS() {
  return `/* Startup für PicoRV32: Stackpointer setzen, main() aufrufen */
    .section .text.init
    .global _start
_start:
    la   sp, _stack_top
    call main
1:  j    1b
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
    .bss    : { *(.bss*) *(.sbss*) *(COMMON) } > RAM
    . = ALIGN(4);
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
    localparam [31:0] ADDR_SD_CTRL  = 32'h0200_0020;  // bit0=init bit1=read bit2=write / busy,ready,error
    localparam [31:0] ADDR_SD_BLK   = 32'h0200_0024;  // Blocknummer (LBA)
    localparam [31:0] ADDR_SD_DATA  = 32'h0200_0028;  // Pufferbyte, Zeiger auto-inkrement
    localparam [31:0] ADDR_SD_IDX   = 32'h0200_002C;  // Pufferzeiger setzen

    wire is_ram  = (mem_addr < 32'd${ramBytes});
    wire is_gout = (mem_addr == ADDR_GPIO_OUT);
    wire is_gin  = (mem_addr == ADDR_GPIO_IN);
    wire is_utx  = (mem_addr == ADDR_UART_TX);
    wire is_ust  = (mem_addr == ADDR_UART_ST);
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
                mem_rdata <= {31'b0, uart_busy};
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
    '  wire sd_sck, sd_mosi, sd_cs; wire sd_miso;',
    '  soc_top dut (.clk27(clk27), .led(led), .btn(btn), .uart_tx(uart_tx),',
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
  exampleC, startS, linker, socVerilog, socCst, socTestbench, FIRMWARES, FAT_C,
};
