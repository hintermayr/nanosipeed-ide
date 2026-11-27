/* fat_demo.c – SD-Karte mounten (FAT12) und eine Datei lesen, auf dem eigenen
   RISC-V. Parst den Boot-Sektor (BPB), findet HELLO.TXT im Root-Verzeichnis und
   gibt den Inhalt über UART aus. Einstieg main(). */
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void pd(unsigned v){ char b[10]; int n=0; if(!v){pc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }

#define SD 0x02004000u
#define SD_CTRL (*(volatile unsigned*)(SD+0x00u))
#define SD_BLK  (*(volatile unsigned*)(SD+0x04u))
#define SD_PTR  (*(volatile unsigned*)(SD+0x08u))
#define SD_BUF  (*(volatile unsigned*)(SD+0x0Cu))

static int sd_init(void){ SD_CTRL=1u; while(SD_CTRL&1u){} return (SD_CTRL&2u)!=0; }
static void sd_read(unsigned blk, unsigned char*buf){
    SD_BLK=blk; SD_CTRL=2u; while(SD_CTRL&1u){}
    SD_PTR=0; for(int i=0;i<512;i++) buf[i]=SD_BUF;
}
static unsigned u16(unsigned char*p){ return p[0]|(p[1]<<8); }
static unsigned u32(unsigned char*p){ return p[0]|(p[1]<<8)|(p[2]<<16)|(p[3]<<24); }

unsigned char sec[512], dir[512], fbuf[512];
static int nmcmp(unsigned char*a, const char*b){ for(int i=0;i<11;i++) if(a[i]!=(unsigned char)b[i]) return 0; return 1; }

void main(void){
    ps("\n== SD mounten (FAT12) + Datei lesen ==\n");
    if (!sd_init()){ ps("SD-Init FEHLER\n"); for(;;){} }
    ps("Karte initialisiert.\n");

    sd_read(0, sec);
    if (sec[510]!=0x55 || sec[511]!=0xAA){ ps("Kein Boot-Signatur -> nicht mountbar\n"); pc('$'); for(;;){} }
    unsigned bps   = u16(sec+11);
    unsigned spc   = sec[13];
    unsigned resv  = u16(sec+14);
    unsigned nfat  = sec[16];
    unsigned rent  = u16(sec+17);
    unsigned spf   = u16(sec+22);
    ps("MOUNT OK: FS-Typ "); for(int i=54;i<62;i++) pc(sec[i]);
    ps(", bps="); pd(bps); ps(" spc="); pd(spc); ps(" rootEnt="); pd(rent); pc('\n');

    unsigned root_sec = resv + nfat*spf;
    unsigned root_secs = (rent*32 + bps-1)/bps;
    unsigned data_sec = root_sec + root_secs;

    sd_read(root_sec, dir);
    int found=-1;
    for (unsigned e=0; e<rent; e++){
        unsigned char*d = dir + e*32;
        if (d[0]==0x00) break;                 // Ende des Verzeichnisses
        if (d[0]==0xE5) continue;              // gelöscht
        if (nmcmp(d, "HELLO   TXT")){ found=e; break; }
    }
    if (found<0){ ps("HELLO.TXT nicht gefunden\n"); pc('$'); for(;;){} }

    unsigned char*d = dir + found*32;
    unsigned clus = u16(d+26);
    unsigned size = u32(d+28);
    ps("Datei HELLO.TXT gefunden: Cluster "); pd(clus); ps(", Groesse "); pd(size); ps(" Bytes\n");

    unsigned file_sec = data_sec + (clus-2)*spc;
    sd_read(file_sec, fbuf);
    ps("--- Inhalt ---\n");
    for (unsigned i=0;i<size && i<512;i++) pc(fbuf[i]);
    ps("--- Ende ---\n");
    ps("GEMOUNTET + DATEI GELESEN.\n");
    pc('$');
    for(;;){}
}
