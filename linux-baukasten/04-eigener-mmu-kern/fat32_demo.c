/* fat32_demo.c – echte microSD-Karte (FAT32) auf dem Board mounten und das
   Root-Verzeichnis listen. Ausgabe ueber UART (115200). Erkennt MBR-Partition
   (4-GB-Karten haben meist eine Partitionstabelle), liest dann den Volume-Boot-
   Record (BPB), folgt der Root-Cluster-Kette ueber die FAT32 und zeigt alle
   Eintraege (8.3-Namen, Groesse, <DIR>). Liest zusaetzlich die erste regulaere
   Datei an. Einstieg main(). */
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void pd(unsigned v){ char b[10]; int n=0; if(!v){pc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }
static void ph(unsigned v){ const char*h="0123456789ABCDEF"; int i; pc('0');pc('x'); for(i=28;i>=0;i-=4) pc(h[(v>>i)&0xF]); }

/* --- memory-mapped SD-Controller (sd_mac, Basis 0x02004000) --- */
#define SD 0x02004000u
#define SD_CTRL (*(volatile unsigned*)(SD+0x00u))
#define SD_BLK  (*(volatile unsigned*)(SD+0x04u))
#define SD_PTR  (*(volatile unsigned*)(SD+0x08u))
#define SD_BUF  (*(volatile unsigned*)(SD+0x0Cu))

/* Rueckgabe: 1=bereit, 0=Init fertig aber nicht bereit, -1=Timeout (Haenger vermieden) */
static int sd_init(void){
    SD_CTRL=1u; unsigned t=0;
    while(SD_CTRL&1u){ if(++t>8000000u) return -1; }
    return (SD_CTRL&2u)?1:0;
}
static void sd_read(unsigned blk, unsigned char*buf){
    SD_BLK=blk; SD_CTRL=2u; while(SD_CTRL&1u){}
    SD_PTR=0; for(int i=0;i<512;i++) buf[i]=SD_BUF;
}
static unsigned u16(unsigned char*p){ return p[0]|(p[1]<<8); }
static unsigned u32(unsigned char*p){ return p[0]|(p[1]<<8)|(p[2]<<16)|(p[3]<<24); }

unsigned char sec[512], fatbuf[512], fbuf[512];

/* BPB-Felder (nach dem Parsen) */
static unsigned bps, spc, rsvd, nfat, fatsz, rootclus, fat_start, data_start;

static unsigned next_cluster(unsigned c){
    unsigned fatsec = fat_start + (c*4u)/bps;
    unsigned off    = (c*4u)%bps;
    sd_read(fatsec, fatbuf);
    return u32(fatbuf+off) & 0x0FFFFFFFu;
}

static void print_name(unsigned char*d){
    int i, last=7; while(last>=0 && d[last]==' ') last--;      /* Name 8 */
    for(i=0;i<=last;i++) pc(d[i]);
    int e0=8, e2=10; while(e2>=8 && d[e2]==' ') e2--;          /* Ext 3 */
    if(e2>=8){ pc('.'); for(i=e0;i<=e2;i++) pc(d[i]); }
}

static void run(void){
    ps("\n== FAT32-Karte am Board mounten + Root listen ==\n");
    { int r=sd_init(); ps("sd_init r="); pd((unsigned)r); ps(" CTRL="); ph(SD_CTRL); pc('\n');
      if(r!=1){ ps("SD nicht bereit -> Abbruch (Karte? Pins? Timeout?)\n"); return; } }
    ps("Karte initialisiert.\n");

    /* Sektor 0 lesen: MBR (Partitionstabelle) oder direkt VBR? */
    sd_read(0, sec);
    unsigned part_start = 0;
    if(sec[0]==0xEBu || sec[0]==0xE9u){
        ps("Sektor 0 ist ein VBR (keine Partitionstabelle).\n");
        part_start = 0;
    } else if(sec[510]==0x55u && sec[511]==0xAAu){
        /* MBR: Partition 0 bei 0x1BE; Typ @+4, Start-LBA @+8 */
        unsigned char *p0 = sec+0x1BE;
        ps("MBR gefunden. Part0 Typ="); ph(p0[4]);
        part_start = u32(p0+8);
        ps(" Start-LBA="); pd(part_start); pc('\n');
        sd_read(part_start, sec);     /* VBR der Partition lesen */
    } else {
        ps("Weder VBR noch gueltige MBR-Signatur -> kein Dateisystem.\n"); return;
    }

    if(!(sec[510]==0x55u && sec[511]==0xAAu)){ ps("VBR ohne 55AA-Signatur.\n"); return; }
    /* FS-Typ-String bei 0x52 pruefen (FAT32) */
    ps("FS-Typ: "); for(int i=0x52;i<0x52+8;i++) pc(sec[i]); pc('\n');

    bps      = u16(sec+11);
    spc      = sec[13];
    rsvd     = u16(sec+14);
    nfat     = sec[16];
    fatsz    = u32(sec+36);    /* BPB_FATSz32  (0x24) */
    rootclus = u32(sec+44);    /* BPB_RootClus (0x2C) */
    fat_start  = part_start + rsvd;
    data_start = part_start + rsvd + nfat*fatsz;

    ps("bps=");  pd(bps);
    ps(" spc="); pd(spc);
    ps(" rsvd=");pd(rsvd);
    ps(" nFAT=");pd(nfat);
    ps(" FATsz=");pd(fatsz);
    ps(" rootClus="); pd(rootclus); pc('\n');
    if(bps!=512u){ ps("Nur 512-Byte-Sektoren unterstuetzt.\n"); return; }

    ps("--- Root-Verzeichnis ---\n");
    unsigned cluster = rootclus, guard = 0, files = 0;
    unsigned first_file_clus = 0, first_file_size = 0; int done = 0;
    while(cluster>=2u && cluster<0x0FFFFFF8u && guard<100000u && !done){
        unsigned first_sec = data_start + (cluster-2u)*spc;
        for(unsigned s=0; s<spc && !done; s++){
            sd_read(first_sec+s, sec);
            for(int e=0; e<512; e+=32){
                unsigned char *d = sec+e;
                if(d[0]==0x00u){ done=1; break; }        /* Ende des Verzeichnisses */
                if(d[0]==0xE5u) continue;                /* geloescht */
                unsigned attr = d[11];
                if((attr&0x0Fu)==0x0Fu) continue;        /* LFN-Teil -> ueberspringen */
                if(attr&0x08u){ ps("  [VOL] "); for(int i=0;i<11;i++) pc(d[i]); pc('\n'); continue; }
                files++;
                ps("  ");
                print_name(d);
                if(attr&0x10u){ ps("   <DIR>"); }
                else {
                    unsigned sz = u32(d+28);
                    ps("   "); pd(sz); ps(" B");
                    if(first_file_clus==0){
                        first_file_clus = (u16(d+20)<<16) | u16(d+26);
                        first_file_size = sz;
                    }
                }
                pc('\n');
            }
        }
        if(done) break;
        cluster = next_cluster(cluster);
        guard++;
    }
    ps("Eintraege: "); pd(files); pc('\n');

    /* Erste regulaere Datei anlesen */
    if(first_file_clus>=2u){
        ps("--- Inhalt der ersten Datei (erste 512 B) ---\n");
        unsigned fs = data_start + (first_file_clus-2u)*spc;
        sd_read(fs, fbuf);
        unsigned lim = first_file_size<512u ? first_file_size : 512u;
        for(unsigned i=0;i<lim;i++){
            unsigned char ch=fbuf[i];
            if(ch>=32u && ch<127u) pc(ch);
            else if(ch=='\n'||ch=='\r'||ch=='\t') pc(ch);
            else pc('.');
        }
        ps("\n--- Ende ---\n");
    }

    ps("FAT32 GEMOUNTET + GELISTET.\n");
    pc('$');
    return;
}

void main(void){
    unsigned round=0;
    for(;;){
        ps("\n== SD-Init-Monitor Runde "); pd(round++); ps(" ==\n");
        SD_CTRL = 1u;                       /* Init anstossen (nicht blockierend) */
        int ready=0, done=0;
        for(unsigned i=0; i<36u; i++){      /* ~36 x 0,35 s = ~12 s beobachten */
            unsigned c = SD_CTRL;
            ps("t"); pd(i); ps("=CTRL="); ph(c); pc('\n');
            if(!(c & 1u)){                   /* busy weg -> fertig */
                done=1; ready=(c&2u)?1:0;
                if(ready) ps("-> KARTE BEREIT\n");
                else { ps("-> Init fertig, NICHT bereit (error-Bit="); pd((c>>2)&1u); ps(")\n"); }
                break;
            }
            for(volatile unsigned d=0; d<2500000u; d++){}  /* ~0,35 s */
        }
        if(!done) ps("-> busy blieb 12 s gesetzt (ACMD41 haengt / Karte antwortet nicht)\n");
        if(ready) run();                      /* bereit -> mounten + listen */
        for(volatile unsigned d=0; d<25000000u; d++){}
    }
}
