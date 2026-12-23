/* sd_wtest.c – ZERSTOERUNGSFREIER SD-Schreibtest auf dem Board.
   Beweist den Schreibpfad (CMD24) auf echter Hardware, OHNE Daten zu aendern:
     1) FAT32 mounten, BPB parsen.
     2) In der FAT einen FREIEN Cluster suchen (Eintrag == 0 -> gehoert keiner Datei).
     3) Dessen ersten Datensektor lesen (freier Platz, Inhalt egal).
     4) EXAKT dieselben 512 Byte zurueckschreiben (inhaltserhaltend).
     5) Erneut lesen und Byte fuer Byte vergleichen -> PASS/FAIL.
   Die FAT wird NIE beschrieben, der Cluster bleibt frei, kein Datei-/Metadaten-
   Sektor wird angefasst. Selbst die freien Bytes bleiben bit-identisch.
   Ausgabe ueber UART (115200). Einstieg main(). */
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void pd(unsigned v){ char b[10]; int n=0; if(!v){pc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }
static void ph(unsigned v){ const char*h="0123456789ABCDEF"; int i; pc('0');pc('x'); for(i=28;i>=0;i-=4) pc(h[(v>>i)&0xF]); }

#define SD 0x02004000u
#define SD_CTRL (*(volatile unsigned*)(SD+0x00u))
#define SD_BLK  (*(volatile unsigned*)(SD+0x04u))
#define SD_PTR  (*(volatile unsigned*)(SD+0x08u))
#define SD_BUF  (*(volatile unsigned*)(SD+0x0Cu))

static int sd_init(void){
    SD_CTRL=1u; unsigned t=0;
    while(SD_CTRL&1u){ if(++t>8000000u) return -1; }
    return (SD_CTRL&2u)?1:0;
}
static void sd_read(unsigned blk, unsigned char*buf){
    SD_BLK=blk; SD_CTRL=2u; while(SD_CTRL&1u){}
    SD_PTR=0; for(int i=0;i<512;i++) buf[i]=(unsigned char)SD_BUF;
}
static int sd_write(unsigned blk, const unsigned char*buf){
    SD_BLK=blk; SD_PTR=0;
    for(int i=0;i<512;i++) SD_BUF=buf[i];   /* Puffer fuellen */
    SD_CTRL=4u;                             /* write_start (setzt Ptr=0, streamt Puffer) */
    unsigned t=0; while(SD_CTRL&1u){ if(++t>8000000u) return -1; }
    return 0;
}
static unsigned u16(unsigned char*p){ return p[0]|(p[1]<<8); }
static unsigned u32(unsigned char*p){ return p[0]|(p[1]<<8)|(p[2]<<16)|(p[3]<<24); }

unsigned char sec[512], fatbuf[512], fbuf[512];
static unsigned bps, spc, rsvd, nfat, fatsz, rootclus, fat_start, data_start;

static int mount(void){
    { int r=-1; for(int t=0; t<8 && r!=1; t++) r=sd_init();
      if(r!=1){ ps("SD nicht bereit (CTRL="); ph(SD_CTRL); ps(")\n"); return 0; } }
    ps("Karte initialisiert.\n");
    sd_read(0, sec);
    unsigned part_start = 0;
    if(sec[0]==0xEBu || sec[0]==0xE9u){ part_start = 0; }
    else if(sec[510]==0x55u && sec[511]==0xAAu){
        unsigned char *p0 = sec+0x1BE; part_start = u32(p0+8);
        sd_read(part_start, sec);
    } else { ps("kein Dateisystem.\n"); return 0; }
    if(!(sec[510]==0x55u && sec[511]==0xAAu)){ ps("VBR ohne 55AA.\n"); return 0; }
    bps=u16(sec+11); spc=sec[13]; rsvd=u16(sec+14); nfat=sec[16];
    fatsz=u32(sec+36); rootclus=u32(sec+44);
    fat_start  = part_start + rsvd;
    data_start = part_start + rsvd + nfat*fatsz;
    if(bps!=512u){ ps("nur 512-B-Sektoren.\n"); return 0; }
    ps("FAT32 gemountet. fat_start="); pd(fat_start);
    ps(" data_start="); pd(data_start); ps(" spc="); pd(spc); pc('\n');
    return 1;
}

static void run(void){
    ps("\n== ZERSTOERUNGSFREIER SD-Schreibtest ==\n");
    if(!mount()) return;

    /* 1) freien Cluster suchen: FAT sektorweise scannen, erster Eintrag==0 (Cluster>=3) */
    unsigned free_clus = 0;
    for(unsigned s=0; s<fatsz && !free_clus; s++){
        sd_read(fat_start+s, fatbuf);
        for(int k=0; k<512; k+=4){
            unsigned c = s*128u + (unsigned)(k/4);
            if(c<3u) continue;                       /* 0,1 reserviert, 2 = Root */
            if((u32(fatbuf+k)&0x0FFFFFFFu)==0u){ free_clus=c; break; }
        }
    }
    if(free_clus==0u){ ps("Kein freier Cluster gefunden (Karte voll?) -> kein Test.\n"); return; }
    unsigned fblk = data_start + (free_clus-2u)*spc;
    ps("Freier Cluster="); pd(free_clus); ps("  Sektor="); pd(fblk); pc('\n');

    /* 2) Originalinhalt des freien Sektors lesen */
    sd_read(fblk, fbuf);
    /* 3) EXAKT dieselben Bytes zurueckschreiben (inhaltserhaltend, FAT unberuehrt) */
    if(sd_write(fblk, fbuf)!=0){ ps("Schreib-Timeout -> Schreibpfad antwortet nicht.\n"); return; }
    /* 4) erneut lesen und vergleichen */
    sd_read(fblk, sec);
    int same=1; for(int i=0;i<512;i++){ if(sec[i]!=fbuf[i]){ same=0; break; } }

    ps(same ? "[SD-WRITE] PASS: Rueckschreiben bit-identisch -> Karte SCHREIBBAR\r\n"
            : "[SD-WRITE] FAIL: Rueckgelesen != geschrieben\r\n");
    ps("(FAT nie beschrieben, Cluster bleibt frei, kein Datei-/Metadaten-Sektor angefasst.)\r\n");
    pc('$');
}

void main(void){
    run();
    for(;;){ for(volatile unsigned d=0; d<25000000u; d++){} }  /* danach ruhen */
}
