/* boot_sdwrite.c – "Seriell -> SD"-Bootloader fuer den eigenen RISC-V-SoC
   (soc_sdram_sd_board / soc_sdlinux_top). Laeuft im Boot-BRAM, nutzt den
   SELBEN SD-Controller (sd_mac @ 0x02004000) und dieselbe Konsolen-UART wie
   boot_sd.c – bootet aber NICHT, sondern empfaengt Dateien ueber die serielle
   Konsole und schreibt sie in die VORHANDENE Cluster-Kette der Zieldatei auf
   der FAT32-microSD zurueck (Ueberschreiben an Ort und Stelle). Damit lassen
   sich IMAGE (Kernel) und BOARD.DTB aktualisieren, OHNE die Karte umzustecken.

   Warum "nur ueberschreiben, nicht neu anlegen": IMAGE und BOARD.DTB existieren
   bereits auf der Karte. Die bestehende Cluster-Kette (ggf. fragmentiert) wird
   via FAT verfolgt und blockweise beschrieben – es ist KEINE Cluster-Allokation
   und KEINE FAT-Manipulation noetig (robust + klein). Ist die neue Datei groesser
   als die vorhandene Belegung, wird abgelehnt (dann einmalig per Kartenleser
   groesser anlegen). Die Dateigroesse im Verzeichniseintrag wird mitgefuehrt.

   Flusskontrolle: Stop-and-Wait. Der Host sendet 512-Byte-Bloecke und wartet
   nach jedem Block auf 1 ACK-Byte der Firmware (kein UART-Overrun waehrend des
   SD-Schreibens, da der Host dann nicht sendet). march=rv32ima_zicsr. */

/* ---------- UART (Konsole, CON_DIV=27 -> 1 Mbaud @27 MHz) ---------- */
#define UART_TX   0x02000008u
#define UART_STAT 0x0200000Cu   /* bit0 = TX busy, bit1 = RX ready */
#define UART_RX   0x02000014u
static void putc_(unsigned c){
    volatile unsigned *s=(volatile unsigned*)UART_STAT;
    while((*s)&1u){}
    *(volatile unsigned*)UART_TX = c&0xFFu;
}
static void ps(const char*s){ while(*s) putc_((unsigned)*s++); }
static void pd(unsigned v){ char b[10]; int n=0; if(!v){putc_('0');return;}
    while(v){ b[n++]='0'+v%10u; v/=10u; } while(n) putc_((unsigned)b[--n]); }
/* blockierend ein Byte lesen */
static unsigned getb(void){
    volatile unsigned *s=(volatile unsigned*)UART_STAT;
    while(!((*s)&2u)){}
    return (*(volatile unsigned*)UART_RX)&0xFFu;
}

/* ---------- SD (sd_mac @ 0x02004000) ---------- */
#define SD 0x02004000u
#define SD_CTRL (*(volatile unsigned*)(SD+0x00u))   /* W: b0=init b1=read b2=write; R: b0=busy b1=ready b2=error */
#define SD_BLK  (*(volatile unsigned*)(SD+0x04u))
#define SD_PTR  (*(volatile unsigned*)(SD+0x08u))
#define SD_BUF  (*(volatile unsigned*)(SD+0x0Cu))
#define SD_DIV  (*(volatile unsigned*)(SD+0x14u))
#define SD_FAST_DIV 4u
static int sd_init(void){ SD_CTRL=1u; unsigned t=0; while(SD_CTRL&1u){ if(++t>8000000u) return -1; } return (SD_CTRL&2u)?1:0; }
static void sd_read(unsigned blk, unsigned char*buf){
    SD_BLK=blk; SD_CTRL=2u; while(SD_CTRL&1u){}
    SD_PTR=0; for(int i=0;i<512;i++) buf[i]=SD_BUF;
}
static int sd_write(unsigned blk, const unsigned char*buf){
    SD_BLK=blk; SD_PTR=0;
    for(int i=0;i<512;i++) SD_BUF=buf[i];   /* fuellt den Schreibpuffer, bufptr++ */
    SD_CTRL=4u; while(SD_CTRL&1u){}          /* Write starten, auf busy warten */
    return (SD_CTRL&4u)?-1:0;                 /* error-Bit */
}

/* ---------- FAT32 (wie boot_sd.c) ---------- */
static unsigned u16(unsigned char*p){ return p[0]|(p[1]<<8); }
static unsigned u32(unsigned char*p){ return p[0]|(p[1]<<8)|(p[2]<<16)|(p[3]<<24); }
unsigned char sec[512], fatbuf[512], dbuf[512];
static unsigned bps, spc, rsvd, nfat, fatsz, rootclus, fat_start, data_start;
static unsigned fat_cached = 0xFFFFFFFFu;
static unsigned next_cluster(unsigned c){
    unsigned fatsec = fat_start + (c*4u)/bps;
    if(fatsec != fat_cached){ sd_read(fatsec, fatbuf); fat_cached = fatsec; }
    return u32(fatbuf + (c*4u)%bps) & 0x0FFFFFFFu;
}
static int nm11(unsigned char*a, const unsigned char*b){ for(int i=0;i<11;i++) if(a[i]!=b[i]) return 0; return 1; }
static int fat_mount(void){
    sd_read(0, sec);
    unsigned part_start;
    if(sec[0]==0xEBu || sec[0]==0xE9u) part_start=0;
    else if(sec[510]==0x55u && sec[511]==0xAAu){ part_start = u32(sec + 446 + 8); sd_read(part_start, sec); }
    else { ps(" kein Dateisystem\r\n"); return 0; }
    if(!(sec[510]==0x55u && sec[511]==0xAAu)){ ps(" VBR ohne 55AA\r\n"); return 0; }
    bps=u16(sec+11); spc=sec[13]; rsvd=u16(sec+14); nfat=sec[16];
    fatsz=u32(sec+36); rootclus=u32(sec+44);
    fat_start  = part_start + rsvd;
    data_start = part_start + rsvd + nfat*fatsz;
    return (bps==512u);
}

/* Zieldatei im Root suchen: liefert Startcluster, aktuelle Groesse und Ort des
   Verzeichniseintrags (Sektor + Offset), damit die Groesse danach aktualisiert
   werden kann. Rueckgabe 1=gefunden. */
static int find_file(const unsigned char*name11, unsigned*fclus, unsigned*size,
                     unsigned*dsec, unsigned*doff){
    unsigned cluster=rootclus, guard=0;
    while(cluster>=2u && cluster<0x0FFFFFF8u && guard<100000u){
        for(unsigned s=0; s<spc; s++){
            unsigned lba = data_start + (cluster-2u)*spc + s;
            sd_read(lba, sec);
            for(int e=0;e<512;e+=32){
                unsigned char*d=sec+e;
                if(d[0]==0x00u) return 0;           /* Verzeichnisende */
                if(d[0]==0xE5u) continue;           /* geloescht */
                if((d[11]&0x0Fu)==0x0Fu) continue;  /* LFN */
                if(d[11]&0x08u) continue;           /* Volume-Label */
                if(nm11(d, name11)){
                    *fclus = (u16(d+20)<<16) | u16(d+26);
                    *size  = u32(d+28);
                    *dsec  = lba; *doff = (unsigned)e;
                    return 1;
                }
            }
        }
        cluster = next_cluster(cluster); guard++;
    }
    return 0;
}

/* Belegte Bytes der Cluster-Kette (Kapazitaet) ab Startcluster. */
static unsigned chain_capacity(unsigned fclus){
    unsigned n=0, cl=fclus, guard=0;
    while(cl>=2u && cl<0x0FFFFFF8u && guard<2000000u){ n++; cl=next_cluster(cl); guard++; }
    return n * spc * 512u;
}

void main(void){
    /* SD initialisieren (ein paar Versuche, wie boot_sd.c) */
    int r=-1; for(int t=0;t<8 && r!=1;t++) r=sd_init();
    if(r!=1){ ps("\r\n SD-Init FEHLER\r\n"); for(;;){} }
    SD_DIV = SD_FAST_DIV;
    if(!fat_mount()){ ps("\r\n FAT32-Mount FEHLER\r\n"); for(;;){} }

    ps("\r\n== Seriell -> SD Writer (FAT32 gemountet, bps=512) ==\r\n");
    ps(" Bereit. Protokoll: 0x7E + Name(11) + Groesse(4 LE) + Bloecke(512, je ACK 0x06).\r\n");
    putc_(0x06);   /* Ready-Byte fuer den Host */

    for(;;){
        unsigned b = getb();
        if(b != 0x7Eu) continue;               /* auf Sync warten */
        unsigned char name[11];
        for(int i=0;i<11;i++) name[i]=(unsigned char)getb();
        unsigned sz = getb(); sz |= getb()<<8; sz |= getb()<<16; sz |= getb()<<24;

        unsigned fclus=0,fsz=0,dsec=0,doff=0;
        if(!find_file(name, &fclus, &fsz, &dsec, &doff)){
            putc_(0x15); ps("\r\n Datei nicht gefunden: "); for(int i=0;i<11;i++) putc_(name[i]); ps("\r\n");
            continue;
        }
        unsigned cap = chain_capacity(fclus);
        if(sz > cap){
            putc_(0x15);
            ps("\r\n Zu gross: "); pd(sz); ps(" > Belegung "); pd(cap); ps(" Byte\r\n");
            continue;
        }
        putc_(0x06);   /* Header akzeptiert. AB HIER bis EOT NUR Steuerbytes, KEIN Text
                          (Text wuerde sich im selben UART-Strom mit den ACKs mischen). */

        unsigned nblk = (sz + 511u) / 512u;
        unsigned cl = fclus, sic = 0;
        int ok = 1;
        for(unsigned bi=0; bi<nblk; bi++){
            for(int i=0;i<512;i++) dbuf[i]=(unsigned char)getb();
            unsigned lba = data_start + (cl-2u)*spc + sic;
            if(sd_write(lba, dbuf)){ putc_(0x15); ok=0; break; }
            putc_(0x06);                 /* Block-ACK -> Host sendet naechsten Block */
            sic++;
            if(sic>=spc){ cl=next_cluster(cl); sic=0; }
        }
        if(!ok){ ps("\r\n Schreibfehler (SD)\r\n"); continue; }

        /* Dateigroesse im Verzeichniseintrag aktualisieren, falls geaendert. */
        if(sz != fsz){
            sd_read(dsec, sec);
            sec[doff+28]= sz        & 0xFFu;
            sec[doff+29]=(sz>>8)    & 0xFFu;
            sec[doff+30]=(sz>>16)   & 0xFFu;
            sec[doff+31]=(sz>>24)   & 0xFFu;
            if(sd_write(dsec, sec)){ putc_(0x15); ps("\r\n Verzeichnis-Update FEHLER\r\n"); continue; }
        }
        putc_(0x04);   /* EOT: komplett + bestaetigt */
        ps("\r\n OK: "); pd(sz); ps(" Byte geschrieben.\r\n");
    }
}
