/* nsh.c - "NanoSipeed Shell": eine winzige INTERAKTIVE Shell als /init,
   komplett ohne libc (freistehend, rohe Linux-RISC-V-Syscalls per ecall).
   Laeuft als PID 1 im User-Mode auf dem selbst gebauten RV32IMA+Sv32-Kern.

   Eingabe kommt ueber hvc0 (SBI-Legacy console_getchar, eid=2 -> unsere SBI liest
   UART-RX). Die Konsole steht im kanonischen Modus (ICANON+ECHO), d.h. der Kernel
   zeilen-puffert und echo't selbst - read(0,..) liefert eine ganze Zeile.

   Vor der Shell steht ein Login (Benutzer "root", Passwort gegen djb2-Hash
   geprueft; Passwort ohne Echo per termios-ioctl). 'exit' meldet ab -> zurueck
   zum Login. PID 1 endet nie.

   Builtins: help, echo, ls, cat, uname, free, uptime, ps, pwd, peek, poke,
   mount, umount, sync, sleep, clear, reboot, poweroff, exit. Beim Start werden
   /proc gemountet und die microSD (VFAT) unter /mnt eingehaengt ->
   `cat /proc/cpuinfo` zeigt den eigenen Kern, `ls /mnt` die Karte. peek/poke
   greifen ueber /dev/mem direkt auf physischen Speicher zu. Ausgabe laesst sich
   mit "BEFEHL > DATEI" umleiten (echtes Schreiben auf die Karte, bleibt erhalten).
   Syscall-Nummern = asm-generic unistd (RISC-V). */

/* ---- Syscall-Nummern (asm-generic / RISC-V) ---- */
#define SYS_mount      40
#define SYS_umount2    39
#define SYS_llseek     62         /* rv32: __NR3264_lseek = sys_llseek (5 Args) */
#define SYS_openat     56
#define SYS_close      57
#define SYS_getdents64 61
#define SYS_read       63
#define SYS_write      64
#define SYS_clock_nanosleep 407   /* rv32: clock_nanosleep_time64 (115 = time32 ist auf rv32 NICHT in der
                                     Syscall-Tabelle -> -ENOSYS -> sleep_s wuerde gar nicht warten).
                                     407 erwartet 64-bit timespec - genau unser long long ts[2]. */
#define SYS_uname     160
#define SYS_reboot    142
#define SYS_sysinfo   179
#define SYS_exit_group 94
#define SYS_ioctl      29
#define SYS_sync       81
#define SYS_fdatasync  83          /* periodischer Flush in rx, haelt Dirty-Pages klein (8 MB RAM) */
#define SYS_dup        23
#define SYS_dup3       24
#define SYS_mknodat    33
#define SYS_mkdirat    34
#define SYS_unlinkat   35
#define SYS_renameat   38
#define SYS_statfs     43
#define SYS_clock_gettime 403   /* rv32: clock_gettime64 (gettimeofday 169 ist time32 -> auf rv32 -ENOSYS) */
#define SYS_clock_settime 404   /* rv32: clock_settime64 (settimeofday 170 ebenso) */
#define SYS_chdir      49
#define SYS_getcwd     17
#define SYS_mmap      222   /* rv32: __NR3264_mmap == sys_mmap2 -> Offset in 4-KiB-SEITEN (s. map_phys) */
#define SYS_munmap    215
#define SYS_clone     220   /* fork-artig via clone(SIGCHLD, stack=0) -> COW-Kind (s. cmd_run) */
#define SYS_execve    221
#define SYS_wait4     260
#define PROT_RW         3   /* PROT_READ|PROT_WRITE */
#define MAP_SHARED      1
#define AT_REMOVEDIR   0x200
#define S_IFBLK        0x6000u

#define TCGETS   0x5401
#define TCSETS   0x5402
#define ECHO_BIT 0x00000008u      /* termios c_lflag: ECHO */
#define ICANON_BIT 0x00000002u    /* termios c_lflag: ICANON */

#define AT_FDCWD      (-100)
#define O_RDONLY      0
#define O_WRONLY      1
#define O_RDWR        2
#define O_CREAT       0x40
#define O_TRUNC       0x200
#define O_DIRECTORY   0x10000
#define MODE_644      0x1A4           /* 0644 */

/* microSD-Mountpunkt (echtes Dateisystem, nanosd_blk.c -> /dev/nsd1, VFAT). */
#define SD_DEV  "/dev/nsd1"
#define SD_MNT  "/mnt"

static long sc(long n, long a, long b, long c, long d, long e, long f){
    register long r7 __asm__("a7")=n;
    register long r0 __asm__("a0")=a;
    register long r1 __asm__("a1")=b;
    register long r2 __asm__("a2")=c;
    register long r3 __asm__("a3")=d;
    register long r4 __asm__("a4")=e;
    register long r5 __asm__("a5")=f;
    __asm__ volatile("ecall":"+r"(r0):"r"(r1),"r"(r2),"r"(r3),"r"(r4),"r"(r5),"r"(r7):"memory");
    return r0;
}
#define SC0(n)              sc((n),0,0,0,0,0,0)
#define SC1(n,a)            sc((n),(long)(a),0,0,0,0,0)
#define SC2(n,a,b)          sc((n),(long)(a),(long)(b),0,0,0,0)
#define SC3(n,a,b,c)        sc((n),(long)(a),(long)(b),(long)(c),0,0,0)
#define SC4(n,a,b,c,d)      sc((n),(long)(a),(long)(b),(long)(c),(long)(d),0,0)
#define SC5(n,a,b,c,d,e)    sc((n),(long)(a),(long)(b),(long)(c),(long)(d),(long)(e),0)
#define SC6(n,a,b,c,d,e,f)  sc((n),(long)(a),(long)(b),(long)(c),(long)(d),(long)(e),(long)(f))

/* ---- Mini-libc ---- */
static unsigned slen(const char*s){ unsigned n=0; while(s[n]) n++; return n; }
/* Ausgabe-Weiche: im Netz-Modus (telnetd) geht stdout in einen Socket-Puffer
   statt auf fd 1. g_net ist sonst 0 -> Konsolenpfad voellig unveraendert. */
static int g_net = 0;
static void net_out(const char*s,unsigned n);      /* unten definiert (W5500) */
static void w(int fd,const char*s,unsigned n){
    if(g_net && fd==1){ net_out(s,n); return; }
    SC3(SYS_write,fd,s,n);
}
static void put(const char*s){ w(1,s,slen(s)); }
static void putc1(char c){ w(1,&c,1); }
static int streq(const char*a,const char*b){ while(*a&&*a==*b){a++;b++;} return *a==*b; }

static void putu(unsigned long v){            /* Dezimal ohne libc */
    char b[16]; int n=0;
    if(!v){ putc1('0'); return; }
    while(v){ b[n++]='0'+(v%10u); v/=10u; }
    while(n) putc1(b[--n]);
}
static int atou(const char*s){ int v=0; while(*s>='0'&&*s<='9'){ v=v*10+(*s-'0'); s++; } return v; }
static unsigned atoh(const char*s){            /* Hex, optionales 0x-Praefix */
    unsigned v=0; char c;
    if(s[0]=='0'&&(s[1]=='x'||s[1]=='X')) s+=2;
    while((c=*s++)){
        if(c>='0'&&c<='9')      v=(v<<4)|(unsigned)(c-'0');
        else if(c>='a'&&c<='f') v=(v<<4)|(unsigned)(c-'a'+10);
        else if(c>='A'&&c<='F') v=(v<<4)|(unsigned)(c-'A'+10);
        else break;
    }
    return v;
}
static void puthex(unsigned v){ int i; put("0x"); for(i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xf; putc1(d<10?('0'+d):('a'+d-10)); } }
static int isnum(const char*s){ if(!*s) return 0; while(*s){ if(*s<'0'||*s>'9') return 0; s++; } return 1; }
static void sleep_s(int s){ long long ts[2]={ s, 0 };   /* {tv_sec,tv_nsec} 64-bit */
    SC4(SYS_clock_nanosleep,0,0,ts,0); }                /* CLOCK_REALTIME, kein flag */

/* ---- Builtins ---- */
static void cmd_cat(const char*path){
    long fd=SC4(SYS_openat,AT_FDCWD,path,O_RDONLY,0);
    if(fd<0){ put("nsh: "); put(path); put(": kann nicht geoeffnet werden\n"); return; }
    char buf[256]; long r;
    while((r=SC3(SYS_read,fd,buf,sizeof buf))>0) w(1,buf,(unsigned)r);
    SC1(SYS_close,fd);
}
static void cmd_ls(const char*path){
    if(!path||!*path) path=".";
    long fd=SC4(SYS_openat,AT_FDCWD,path,O_RDONLY|O_DIRECTORY,0);
    if(fd<0){ put("nsh: "); put(path); put(": kein Verzeichnis\n"); return; }
    char buf[1024]; long r;
    while((r=SC3(SYS_getdents64,fd,buf,sizeof buf))>0){
        long off=0;
        while(off<r){
            /* struct linux_dirent64: d_ino(8) d_off(8) d_reclen(2)@16 d_type(1)@18 name@19 */
            unsigned short reclen=*(unsigned short*)(buf+off+16);
            const char*name=buf+off+19;
            if(!streq(name,".")&&!streq(name,"..")){ put(name); put("  "); }
            off+=reclen;
        }
    }
    put("\n");
    SC1(SYS_close,fd);
}
static void cmd_uname(void){
    char u[6*65]; int i;
    for(i=0;i<6*65;i++) u[i]=0;
    if(SC1(SYS_uname,u)<0){ put("uname: Fehler\n"); return; }
    put(u);        put(" ");   /* sysname  */
    put(u+65);     put(" ");   /* nodename */
    put(u+2*65);   put(" ");   /* release  */
    put(u+4*65);   put("\n");  /* machine  */
}
static void cmd_sysinfo(int want_uptime){
    /* struct sysinfo (rv32 ilp32): uptime@0, loads[3]@4, totalram@16, freeram@20,
       ... mem_unit@52. Wir brauchen uptime, totalram, freeram, mem_unit. */
    unsigned long s[16]; int i; for(i=0;i<16;i++) s[i]=0;
    if(SC1(SYS_sysinfo,s)<0){ put("sysinfo: Fehler\n"); return; }
    unsigned long uptime=s[0], total=s[4], freer=s[5], unit=s[13];
    if(!unit) unit=1;
    if(want_uptime){ put("Laufzeit: "); putu(uptime); put(" s\n"); return; }
    put("RAM gesamt: "); putu((total/1024u)*unit); put(" KiB   frei: ");
    putu((freer/1024u)*unit); put(" KiB\n");
}

static void cmd_ps(void){
    long fd=SC4(SYS_openat,AT_FDCWD,"/proc",O_RDONLY|O_DIRECTORY,0);
    if(fd<0){ put("ps: /proc nicht gemountet\n"); return; }
    put("  PID  BEFEHL\n");
    char buf[1024]; long r;
    while((r=SC3(SYS_getdents64,fd,buf,sizeof buf))>0){
        long off=0;
        while(off<r){
            unsigned short reclen=*(unsigned short*)(buf+off+16);
            const char*name=buf+off+19;
            if(isnum(name)){                                 /* nur PID-Verzeichnisse */
                char path[64]; int k=0; const char*p;
                for(p="/proc/";*p;) path[k++]=*p++;
                for(p=name;    *p;) path[k++]=*p++;
                for(p="/comm"; *p;) path[k++]=*p++;
                path[k]=0;
                long cf=SC4(SYS_openat,AT_FDCWD,path,O_RDONLY,0);
                char cm[64]; long cl=0;
                if(cf>=0){ cl=SC3(SYS_read,cf,cm,sizeof cm-1); SC1(SYS_close,cf); }
                while(cl>0&&(cm[cl-1]=='\n'||cm[cl-1]=='\r')) cl--;
                cm[cl>0?cl:0]=0;
                put("  "); put(name); put("  "); put(cm); putc1('\n');
            }
            off+=reclen;
        }
    }
    SC1(SYS_close,fd);
}
/* MMIO/Phys-Zugriff MUSS ueber mmap gehen: read()/write() auf /dev/mem laufen im
   Kernel ueber __va()+copy -> fuer Nicht-RAM (MMIO ausserhalb der linearen Map)
   gibt das einen Oops (__memset auf ungemappte Adresse). mmap (remap_pfn_range)
   legt dagegen eine echte Seiten-Tabelle auf die physische Seite -> funktioniert
   fuer MMIO und RAM. STRICT_DEVMEM ist aus -> erlaubt. */
static long g_memfd = -1;
static volatile unsigned* map_phys(unsigned phys){     /* mappt die 4K-Seite von phys */
    if(g_memfd<0) g_memfd=SC4(SYS_openat,AT_FDCWD,"/dev/mem",O_RDWR,0);
    if(g_memfd<0) return 0;
    /* ACHTUNG rv32: Syscall 222 ist hier sys_mmap2 (__SC_3264 waehlt auf 32-Bit
       sys_mmap2, nicht sys_mmap). mmap2 erwartet das Offset-Argument als SEITEN-
       Offset (in 4-KiB-Einheiten), NICHT in Bytes. Daher phys>>12 uebergeben;
       mit dem Byte-Offset wuerde der Kernel phys als Seitennummer deuten
       (-> physadr = phys<<12, Overflow) und mmap mit -EINVAL abweisen. */
    long r=SC6(SYS_mmap, 0, 0x1000, PROT_RW, MAP_SHARED, g_memfd, phys >> 12);
    if(r<0 && r>-4096) return 0;                        /* -errno */
    return (volatile unsigned*)r;
}
static void unmap_phys(volatile unsigned* p){ if(p) SC2(SYS_munmap,(long)p,0x1000); }
static void cmd_peek(const char*as, int n){            /* peek ADR [N]  -> N Woerter lesen */
    unsigned addr=atoh(as); int i;
    for(i=0;i<n;i++){
        volatile unsigned* m=map_phys(addr);
        if(!m){ put("peek: mmap-Fehler (/dev/mem?)\n"); break; }
        unsigned val=m[(addr & 0xFFFu)>>2];
        unmap_phys(m);
        puthex(addr); put(": "); puthex(val); putc1('\n');
        addr+=4;
    }
}
static void cmd_poke(const char*as,const char*vs){     /* poke ADR WERT -> 32-bit schreiben */
    unsigned addr=atoh(as), val=atoh(vs);
    volatile unsigned* m=map_phys(addr);
    if(!m){ put("poke: mmap-Fehler (/dev/mem?)\n"); return; }
    m[(addr & 0xFFFu)>>2]=val;
    unmap_phys(m);
    put("poke "); puthex(addr); put(" <- "); puthex(val); putc1('\n');
}

/* ---- Peripherie-Selbsttest der eigenen MMIO-Module 0x0200A..0x0200D ----
   Prueft Registerlogik/Readback OHNE externe Bauteile. Mit angeschlossener
   Hardware zeigen NeoPixel/DS18B20/Encoder/IR zusaetzlich echtes Verhalten. */
static void cmd_periph(void){
    /* Alle vier Module liegen in getrennten 4K-Seiten 0x0200A..0x0200D -> je eine
       mmap-Seite. R()/W() greifen ueber den gemappten Zeiger zu (MMIO-sicher). */
    volatile unsigned *WS=map_phys(0x0200A000u), *OW=map_phys(0x0200B000u),
                      *QD=map_phys(0x0200C000u), *IR=map_phys(0x0200D000u);
    if(!WS||!OW||!QD||!IR){ put("periph: mmap-Fehler (/dev/mem?)\n");
        unmap_phys(WS);unmap_phys(OW);unmap_phys(QD);unmap_phys(IR); return; }
    int allok=1, ok; unsigned s;
    put("Peripherie-Selbsttest (Registerebene, ueber /dev/mem-mmap):\n");

    /* WS2812: COUNT beschreiben und zuruecklesen */
    WS[0x10>>2]=7; ok=((WS[0x14>>2]&0xF)==7); allok&=ok;
    put(ok?"  [OK]   ":"  [FAIL] "); put("WS2812  @0x0200A  COUNT-Readback=7  STAT=");
    puthex(WS[0x0C>>2]); put(" (bit0=busy)\n");
    /* sichtbares Muster, falls ein NeoPixel an Pin 79 haengt */
    WS[0x04>>2]=0; WS[0x00>>2]=0x00001000u; WS[0x10>>2]=1; WS[0x08>>2]=1; /* Pixel0 schwaches Gruen (GRB), START */

    /* Quadratur-Encoder: Reset -> POS muss 0 sein */
    QD[0x08>>2]=1; ok=(QD[0x00>>2]==0); allok&=ok;
    put(ok?"  [OK]   ":"  [FAIL] "); put("Encoder @0x0200C  POS nach Reset=0  STAT=");
    puthex(QD[0x04>>2]); put(" (bit0=A,bit1=B,bit2=Richtung)\n");

    /* IR-NEC: ohne Signal kein Frame -> ready=0 und err=0 */
    s=IR[0x04>>2]; ok=((s&1)==0)&&((s&4)==0); allok&=ok;
    put(ok?"  [OK]   ":"  [FAIL] "); put("IR-NEC  @0x0200D  ready=0/err=0   STAT=");
    puthex(s); putc1('\n');

    /* 1-Wire: RESET ausloesen, kurz warten, busy muss wieder 0 sein */
    OW[0x00>>2]=0; sleep_s(1);                /* op=RESET */
    s=OW[0x04>>2]; ok=((s&1)==0); allok&=ok;
    put(ok?"  [OK]   ":"  [FAIL] "); put("1-Wire  @0x0200B  busy=0 nach RESET STAT=");
    puthex(s); put(" (bit1=presence)\n");

    put(allok?"Ergebnis: ALLE Registertests OK.\n":"Ergebnis: mindestens ein Test FEHLER.\n");
    put("Externe Bauteile: NeoPixel=Pin79, DS18B20=Pin80(+4,7k-Pullup), Encoder A/B=85/86, IR-RX=75\n");
    unmap_phys(WS); unmap_phys(OW); unmap_phys(QD); unmap_phys(IR);
}

/* ---- Deploy-Empfang: Binaerdatei ueber die KONSOLEN-UART empfangen (rx PFAD) ----
   Holt z.B. ein neues Kernel-IMAGE ueber die schon vorhandene Konsolenleitung
   aufs Board - ganz OHNE Zusatzhardware und ohne Karten-Umstecken. Danach
   'sync' + 'reboot' -> boot_sd laedt beim Neustart das neue IMAGE von der SD.
   Gegenstelle: linux/nsh_rx.py. Protokoll:
     Board->Host: Startmarke "NSH-RX-READY\n"
     Host->Board: Header 8 Byte little-endian: [groesse:4][datei_crc32:4]
     je Block:    [len:2 LE][payload:len (<=4096)][block_crc32:4 LE]
                  Board prueft block_crc32 -> ACK 0x06 (ok) / 0x15 (NAK, Host
                  sendet den Block erneut). Nicht-ASCII-ACK, damit evtl.
                  Kernel-printk-Text vom Host uebersprungen werden kann.
     Board->Host: "\nNSH-RX-OK ..." bzw. "\nNSH-RX-FAIL ..."
   Waehrend des Transfers VOLLER Raw-Termios (ICRNL/IXON/ISIG/ECHO aus, sonst
   verfaelscht die Konsole Binaerbytes 0x0d/0x11/0x13/0x03), CRC32 = zlib. */
static unsigned g_crctab[256]; static int g_crcok=0;
static void crc_init(void){ unsigned i,k,c; for(i=0;i<256;i++){ c=i;
    for(k=0;k<8;k++) c=(c&1u)?(0xEDB88320u^(c>>1)):(c>>1); g_crctab[i]=c; } g_crcok=1; }
static unsigned crc_upd(unsigned crc,const unsigned char*b,unsigned n){
    unsigned i; crc=~crc; for(i=0;i<n;i++) crc=g_crctab[(crc^b[i])&0xFFu]^(crc>>8); return ~crc; }
/* Konsolen-UART-RX direkt aus der 256-Byte-FIFO per MMIO lesen (0x0200000C STAT
   bit1=rx_has, 0x02000014 Daten - Lesen popt ein Byte). Umgeht den langsamen
   hvc/SBI-Kernelpfad (~1 KiB/s) -> volle Leitungsrate. g_con wird in cmd_rx
   gemappt. Spin-Timeout erkennt verlorene Bytes (vom parallelen khvcd stibitzt,
   bis der tty-Puffer voll ist und der Kernel drosselt). */
static volatile unsigned* g_con = 0;
#define RX_SPIN 5000u            /* ~45ms: MMIO-Read misst real ~9us/Iteration. Muss groesser sein
                                    als die groesste echte Byte-Luecke: mid-frame ein 10ms-Timer-IRQ,
                                    beim 1. Byte der USB-Serial-Latenztimer (~16ms). 5000 (~45ms) deckt
                                    das mit Reserve, haelt aber die Verlust-Erkennung kurz. Ein per
                                    Timer-IRQ ueberlaufenes 256-B-FIFO verliert bei 1 Mbaud ein Byte. */
static int con_getb(void){                 /* 1 Byte aus der RX-FIFO; -1 = Timeout */
    unsigned s=0; while(!(g_con[0x0C>>2]&2u)){ if(++s>=RX_SPIN) return -1; }
    return (int)(g_con[0x14>>2]&0xFFu); }
static void con_putb(unsigned char b){      /* 1 Byte direkt per MMIO-TX (schneller als hvc) */
    unsigned s=0; while((g_con[0x0C>>2]&1u) && ++s<RX_SPIN){} g_con[0x08>>2]=b; }
static void rx_drain(void){                 /* FIFO leeren (Resync nach Verlust) */
    /* Nach einem Verlust wartet der Host (blockiert auf ACK) -> er sendet NICHTS mehr,
       die FIFO leert sich in <5ms. 3000 Idle-Iterationen (~27ms bei ~9us/MMIO-Read)
       bestaetigen die Ruhe sicher; die alten 30000 (~270ms) dominierten die NAK-Latenz. */
    unsigned idle=0; while(idle<3000u){ if(g_con[0x0C>>2]&2u){ (void)g_con[0x14>>2]; idle=0; } else idle++; } }
static int rx_read_full(unsigned char*buf,unsigned n){   /* genau n Byte per MMIO; Timeout->-1 */
    unsigned i; for(i=0;i<n;i++){ int c=con_getb(); if(c<0) return -1; buf[i]=(unsigned char)c; } return 0; }
static void cmd_rx(const char*path){
    if(!g_crcok) crc_init();
    g_con=map_phys(0x02000000u);
    if(!g_con){ put("rx: /dev/mem-mmap (Konsolen-UART) fehlgeschlagen\n"); return; }
    long fd=SC4(SYS_openat,AT_FDCWD,path,O_WRONLY|O_CREAT|O_TRUNC,MODE_644);
    if(fd<0){ put("rx: kann "); put(path); put(" nicht anlegen (Karte gemountet & rw?)\n"); unmap_phys(g_con); g_con=0; return; }
    /* Konsolen-printk stumm, damit kein Kernel-Text in den TX-Kanal faellt */
    long pk=SC4(SYS_openat,AT_FDCWD,"/proc/sys/kernel/printk",O_WRONLY|O_TRUNC,0);
    if(pk>=0){ SC3(SYS_write,pk,(long)"0\n",2); SC1(SYS_close,pk); }
    /* Raw-Termios: KEINE Datenverarbeitung ueber fd0 (wir lesen per MMIO), aber
       ISIG/IXON aus, damit vom Kernel abgefangene Steuerbytes (0x03/0x13) weder
       nsh killen noch die TX-Acks anhalten; fd0 wird waehrend rx NICHT gelesen,
       der tty-Puffer laeuft voll -> Kernel drosselt -> stibitzt dann nicht mehr. */
    unsigned char saved[64], rawt[64]; int i;
    int have_t=(SC3(SYS_ioctl,0,TCGETS,(long)saved)==0);
    for(i=0;i<64;i++) rawt[i]=saved[i];
    if(have_t){ unsigned*f=(unsigned*)rawt;
        f[0]&=~0x5EBu;    /* c_iflag: IGNBRK BRKINT PARMRK ISTRIP INLCR IGNCR ICRNL IXON */
        f[1]&=~0x1u;      /* c_oflag: OPOST */
        f[3]&=~0x804Bu;   /* c_lflag: ISIG ICANON ECHO ECHONL IEXTEN */
        SC3(SYS_ioctl,0,TCSETS,(long)rawt); }
    /* Konsolen-Capture AN: ab jetzt poppt die Firmware-con_getchar die UART-RX-FIFO
       nicht mehr -> der Kernel (hvc0/khvcd) stiehlt keine Bytes, cmd_rx liest alle.
       Das eliminiert die ~1 Resend/Block und gibt die volle Leitungsrate frei. */
    g_con[0x18>>2]=1u;
    SC3(SYS_write,1,(long)"NSH-RX-READY\n",13);
    unsigned size=0,fcrc=0,running=0,done=0; int ok=1; const char*err=""; unsigned tries;
    /* Header [size:4][fcrc:4][hcrc:4] mit eigener CRC + ACK (verlustrobust) */
    for(tries=0;;tries++){
        if(tries>=400){ ok=0; err="Header"; break; }
        unsigned char h[12];
        if(rx_read_full(h,12)<0){ rx_drain(); con_putb(0x15); continue; }
        unsigned hc=h[8]|((unsigned)h[9]<<8)|((unsigned)h[10]<<16)|((unsigned)h[11]<<24);
        if(crc_upd(0,h,8)!=hc){ rx_drain(); con_putb(0x15); continue; }
        size=h[0]|((unsigned)h[1]<<8)|((unsigned)h[2]<<16)|((unsigned)h[3]<<24);
        fcrc=h[4]|((unsigned)h[5]<<8)|((unsigned)h[6]<<16)|((unsigned)h[7]<<24);
        con_putb(0x06); break;
    }
    static unsigned char blk[4096];
    tries=0;
    while(ok && done<size){
        unsigned char lb[2]; unsigned len; unsigned char cb[4]; unsigned bc;
        if(tries>=1000){ ok=0; err="zu viele NAK"; break; }
        if(rx_read_full(lb,2)<0){ rx_drain(); con_putb(0x15); tries++; continue; }
        len=lb[0]|((unsigned)lb[1]<<8);
        if(len==0||len>sizeof blk){ rx_drain(); con_putb(0x15); tries++; continue; }
        if(rx_read_full(blk,len)<0){ rx_drain(); con_putb(0x15); tries++; continue; }
        if(rx_read_full(cb,4)<0){ rx_drain(); con_putb(0x15); tries++; continue; }
        bc=cb[0]|((unsigned)cb[1]<<8)|((unsigned)cb[2]<<16)|((unsigned)cb[3]<<24);
        if(crc_upd(0,blk,len)!=bc){ rx_drain(); con_putb(0x15); tries++; continue; }
        unsigned off=0; while(off<len){ long wr=SC3(SYS_write,fd,(long)(blk+off),len-off);
            if(wr<=0){ ok=0; err="Schreibfehler"; break; } off+=(unsigned)wr; }
        if(!ok) break;
        running=crc_upd(running,blk,len); done+=len; tries=0;
        /* Periodisch flushen: bei 8 MB RAM wuerden sich sonst die Dirty-Pages bis
           zur Writeback-Schwelle stapeln -> ein grosser synchroner SD-Writeback
           (langsames SPI) blockiert write() >15s -> Host-Ack-Timeout. Alle 32 KiB
           (8 Bloecke a 4 KiB) fdatasync -> viele kurze statt einem langen Stall.
           (128 KiB getestet -> groessere 2,5s-Spitzen, mehr Wall-Time, mehr Verluste
            -> schlechter; 32 KiB bleibt die beste Balance.) */
        if((done & 0x7FFFu) < len) SC1(SYS_fdatasync,fd);
        con_putb(0x06);
    }
    SC0(SYS_sync); SC1(SYS_close,fd);
    g_con[0x18>>2]=0u;                       /* Konsolen-Capture AUS: Kernel-Konsole wieder normal */
    SC3(SYS_ioctl,0,0x540Bu,2);              /* TCFLSH/TCIOFLUSH: gestohlene Bytes im tty verwerfen */
    /* Nachlauf absaugen: Der Kernel-tty hat waehrend rx eine KOPIE der empfangenen
       Bytes gepuffert und spielt sie nach dem Capture-Aus nach. Lesen wir sie HIER
       (raw, nicht-blockierend) selbst ab, landen sie nicht als "Tastatureingabe" in
       der nsh-Zeilenbearbeitung -> sonst erschiene ein direkt danach per
       'run /micropython /prog.py' gestartetes Programm als lauter 'nicht gefunden'
       (der TCIOFLUSH oben erwischt nur den Moment, nicht die noch einlaufenden
       Bytes). VMIN=0/VTIME=0,2s; fertig nach ~0,6 s Stille. */
    if(have_t){ rawt[23]=0; rawt[22]=2; SC3(SYS_ioctl,0,TCSETS,(long)rawt);
        int quiet=0; while(quiet<3){ long n=SC3(SYS_read,0,(long)blk,sizeof blk);
            if(n>0) quiet=0; else quiet++; }
        SC3(SYS_ioctl,0,0x540Bu,2); }   /* nochmal flushen, dann Original-Termios zurueck */
    if(have_t) SC3(SYS_ioctl,0,TCSETS,(long)saved);
    unmap_phys(g_con); g_con=0;
    pk=SC4(SYS_openat,AT_FDCWD,"/proc/sys/kernel/printk",O_WRONLY|O_TRUNC,0);
    if(pk>=0){ SC3(SYS_write,pk,(long)"7\n",2); SC1(SYS_close,pk); }   /* Konsolen-printk zurueck */
    if(ok && done==size && running==fcrc){
        put("\nNSH-RX-OK bytes="); putu(size); put(" crc="); puthex(running);
        put("  -> 'sync' (automatisch) ok. 'reboot' fuer Uebernahme.\n");
    } else {
        put("\nNSH-RX-FAIL "); put(err[0]?err:"CRC/Groesse");
        put(" done="); putu(done); put("/"); putu(size);
        put(" crc="); puthex(running); put(" soll="); puthex(fcrc); putc1('\n');
    }
}

/* ---- microSD mounten (echtes VFAT-Dateisystem) ---- */
/* devtmpfs legt /dev/nsd1 beim Boot selbst an (seit CONFIG_LEGACY_PTYS=n wieder
   genug freie Inodes). Dieser mknod bleibt als Guertel-und-Hosentraeger: liest
   major:minor aus /proc/partitions und legt /dev/nsd1 an, falls devtmpfs einmal
   voll sein sollte. Existiert der Knoten schon, gibt mknod -EEXIST -> ignoriert. */
static long make_nsd_node(void){            /* Rueckgabe: mknod-Ergebnis, oder -999 */
    long fd=SC4(SYS_openat,AT_FDCWD,"/proc/partitions",O_RDONLY,0);
    if(fd<0) return -998;
    char buf[1024]; long r=SC3(SYS_read,fd,buf,sizeof buf-1); SC1(SYS_close,fd);
    if(r<=0) return -997; buf[r]=0;
    char*p=buf;
    while(*p){
        char*line=p; while(*p && *p!='\n') p++; if(*p) *p++=0;
        char*tok[4]; int nt=0; char*q=line;     /* Felder: major minor #blocks name */
        for(;;){ while(*q==' '||*q=='\t') q++; if(!*q) break;
                 if(nt<4) tok[nt++]=q; while(*q&&*q!=' '&&*q!='\t') q++; if(*q) *q++=0; }
        if(nt>=4 && streq(tok[3],"nsd1")){
            unsigned maj=(unsigned)atou(tok[0]), min=(unsigned)atou(tok[1]);
            unsigned dev=(maj<<8)|(min&0xffu)|((min&0xfff00u)<<12);   /* new_encode_dev */
            return SC4(SYS_mknodat,AT_FDCWD,SD_DEV,S_IFBLK|0600u,dev);/* -EEXIST egal */
        }
    }
    return -999;
}
static long mount_sd(void){
    make_nsd_node();
    return SC5(SYS_mount, SD_DEV, SD_MNT, "vfat", 0, 0);
}
static void cmd_mount(void){
    make_nsd_node();                 /* Knoten sicherstellen (meist schon da) */
    long r = SC5(SYS_mount, SD_DEV, SD_MNT, "vfat", 0, 0);
    if(r==0)           put("SD-Karte unter "SD_MNT" gemountet (VFAT).\n");
    else if(r==-16)    put("SD-Karte ist bereits unter "SD_MNT" gemountet.\n"); /* -EBUSY */
    else { put("mount: SD nicht verfuegbar (keine Karte / kein "SD_DEV"?)\n"); }
}
static void cmd_umount(void){
    long r = SC2(SYS_umount2, SD_MNT, 0);
    if(r==0) put(SD_MNT" ausgehaengt.\n");
    else     put("umount: "SD_MNT" ist nicht gemountet.\n");
}

/* ---- Datei-Verwaltung (echtes Schreiben auf die SD) ---- */
static void perr(const char*cmd,const char*arg,long e){
    put("nsh: "); put(cmd); put(": "); put(arg);
    put(" (Fehler "); putu((unsigned)(-e)); put(")\n");
}
static void cmd_mkdir(const char*p){
    long r=SC3(SYS_mkdirat,AT_FDCWD,p,0x1FFu);        /* 0777 */
    if(r<0) perr("mkdir",p,r);
}
static void cmd_rmdir(const char*p){
    long r=SC3(SYS_unlinkat,AT_FDCWD,p,AT_REMOVEDIR);
    if(r<0) perr("rmdir",p,r);
}
static void cmd_rm(const char*p){
    long r=SC3(SYS_unlinkat,AT_FDCWD,p,0);
    if(r<0) perr("rm",p,r);
}
static void cmd_mv(const char*a,const char*b){
    long r=SC5(SYS_renameat,AT_FDCWD,a,AT_FDCWD,b,0);  /* renameat: 4 Args */
    if(r<0) perr("mv",a,r);
}
static void cmd_touch(const char*p){
    long fd=SC4(SYS_openat,AT_FDCWD,p,O_WRONLY|O_CREAT,MODE_644);
    if(fd<0){ perr("touch",p,fd); return; }
    SC1(SYS_close,fd);
}
static void cmd_cp(const char*a,const char*b){
    long in=SC4(SYS_openat,AT_FDCWD,a,O_RDONLY,0);
    if(in<0){ perr("cp",a,in); return; }
    long out=SC4(SYS_openat,AT_FDCWD,b,O_WRONLY|O_CREAT|O_TRUNC,MODE_644);
    if(out<0){ perr("cp",b,out); SC1(SYS_close,in); return; }
    char buf[256]; long r;
    while((r=SC3(SYS_read,in,buf,sizeof buf))>0){
        long off=0; while(off<r){ long w2=SC3(SYS_write,out,buf+off,(unsigned)(r-off));
            if(w2<=0){ put("cp: Schreibfehler\n"); break; } off+=w2; }
    }
    SC1(SYS_close,in); SC1(SYS_close,out);
}

/* ---- Datei-Inspektion ---- */
static void cmd_wc(const char*p){                     /* Zeilen / Woerter / Bytes */
    long fd=SC4(SYS_openat,AT_FDCWD,p,O_RDONLY,0);
    if(fd<0){ perr("wc",p,fd); return; }
    unsigned lines=0,words=0,bytes=0; int inword=0; char buf[256]; long r;
    while((r=SC3(SYS_read,fd,buf,sizeof buf))>0){
        for(long i=0;i<r;i++){ char c=buf[i]; bytes++;
            if(c=='\n') lines++;
            if(c==' '||c=='\t'||c=='\n'||c=='\r'){ inword=0; }
            else if(!inword){ inword=1; words++; } }
    }
    SC1(SYS_close,fd);
    put("  "); putu(lines); put("  "); putu(words); put("  "); putu(bytes);
    put("  "); put(p); putc1('\n');
}
static void cmd_head(const char*p,int n){             /* erste N Zeilen (Default 10) */
    long fd=SC4(SYS_openat,AT_FDCWD,p,O_RDONLY,0);
    if(fd<0){ perr("head",p,fd); return; }
    int seen=0; char buf[256]; long r;
    while(seen<n && (r=SC3(SYS_read,fd,buf,sizeof buf))>0){
        for(long i=0;i<r;i++){ putc1(buf[i]); if(buf[i]=='\n'){ if(++seen>=n) break; } }
    }
    SC1(SYS_close,fd);
}
static void cmd_grep(const char*pat,const char*p){    /* Zeilen, die pat enthalten */
    long fd=SC4(SYS_openat,AT_FDCWD,p,O_RDONLY,0);
    if(fd<0){ perr("grep",p,fd); return; }
    char line[256]; int ll=0; char buf[256]; long r;
    for(;;){ r=SC3(SYS_read,fd,buf,sizeof buf); if(r<=0) break;
        for(long i=0;i<r;i++){ char c=buf[i];
            if(c=='\n'||ll>=(int)sizeof line-1){ line[ll]=0;
                /* Teilstring-Suche */
                const char*h=line; int hit=0;
                for(;*h;h++){ const char*a=h,*b=pat; while(*b&&*a==*b){a++;b++;} if(!*b){hit=1;break;} }
                if(hit){ put(line); putc1('\n'); } ll=0;
            } else line[ll++]=c; } }
    SC1(SYS_close,fd);
}
static void cmd_hexdump(const char*p){
    long fd=SC4(SYS_openat,AT_FDCWD,p,O_RDONLY,0);
    if(fd<0){ perr("hexdump",p,fd); return; }
    unsigned addr=0; unsigned char buf[16]; long r;
    while((r=SC3(SYS_read,fd,buf,sizeof buf))>0){
        puthex(addr); put(": ");
        for(int i=0;i<16;i++){ if(i<r){ unsigned b=buf[i];
            putc1("0123456789abcdef"[b>>4]); putc1("0123456789abcdef"[b&0xf]); } else put("  ");
            putc1(' '); }
        put(" |");
        for(int i=0;i<r;i++){ char c=(char)buf[i]; putc1((c>=0x20&&c<0x7f)?c:'.'); }
        put("|\n"); addr+=(unsigned)r;
    }
    SC1(SYS_close,fd);
}

/* ---- System ---- */
static void cmd_df(const char*p){
    if(!p||!*p) p=SD_MNT;
    unsigned s[64]; for(int i=0;i<64;i++) s[i]=0;
    if(SC2(SYS_statfs,p,s)<0){ put("df: "); put(p); put(": nicht gemountet\n"); return; }
    /* struct statfs (rv32, __kernel_long_t=32bit): f_type@0 f_bsize@1 f_blocks@2
       f_bfree@3 f_bavail@4 (Wortindizes). KiB = blocks*(bsize/1024). */
    unsigned bsize=s[1], blocks=s[2], bavail=s[4];
    unsigned k=bsize/1024u; if(!k) k=1;
    put("Dateisystem  "); put(p); putc1('\n');
    put("  gesamt: "); putu((unsigned long)blocks*k); put(" KiB   frei: ");
    putu((unsigned long)bavail*k); put(" KiB\n");
}
static void civil(long days,int*Y,int*M,int*D){        /* Tage seit 1970 -> Y/M/D (UTC) */
    days += 719468; long era=(days>=0?days:days-146096)/146097;
    long doe=days-era*146097; long yoe=(doe-doe/1460+doe/36524-doe/146096)/365;
    long y=yoe+era*400; long doy=doe-(365*yoe+yoe/4-yoe/100);
    long mp=(5*doy+2)/153; long d=doy-(153*mp+2)/5+1; long m=mp<10?mp+3:mp-9;
    *Y=(int)(y+(m<=2)); *M=(int)m; *D=(int)d;
}
static void p2(unsigned v){ putc1('0'+(v/10)%10); putc1('0'+v%10); }
static void cmd_date(const char*arg){
    long long ts[2];                                   /* time64-Timespec: {tv_sec:64, tv_nsec:64} */
    if(arg&&*arg){                                     /* date EPOCH -> Uhr stellen */
        ts[0]=(long long)(unsigned)atou(arg); ts[1]=0;
        if(SC2(SYS_clock_settime,0,(long)ts)<0){ put("date: Stellen fehlgeschlagen\n"); return; }
    }
    ts[0]=0; ts[1]=0;
    if(SC2(SYS_clock_gettime,0,(long)ts)<0){ put("date: Fehler\n"); return; }
    unsigned long sec=(unsigned long)ts[0]; long days=(long)(sec/86400u); unsigned rem=(unsigned)(sec%86400u);
    int Y,M,D; civil(days,&Y,&M,&D);
    putu((unsigned)Y); putc1('-'); p2((unsigned)M); putc1('-'); p2((unsigned)D);
    put(" "); p2(rem/3600); putc1(':'); p2((rem/60)%60); putc1(':'); p2(rem%60);
    put(" UTC   ("); putu(sec); put(" s seit 1970)\n");
}
static void cmd_hostname(void){
    char u[6*65]; for(int i=0;i<6*65;i++) u[i]=0;
    if(SC1(SYS_uname,u)<0){ put("hostname: Fehler\n"); return; }
    put(u+65); putc1('\n');                             /* nodename */
}

/* ---- Ethernet-Hardware-Check (W5500 ueber eth_mac @ phys 0x02005000) ----
   Liest das VERSIONR-Register (Common 0x0039, muss 0x04 sein). Faehrt die
   SPI-Byte-Engine per /dev/mem von Hand: CS aktiv, 3 Frame-Bytes + 1 Lesebyte,
   CS inaktiv. Beweist Modul + Verdrahtung, ohne Linux-Netzwerktreiber. */
#define ETH_BASE 0x02005000u
/* MMIO ueber mmap (read()/write() auf /dev/mem wuerde den Kernel paniken, s.o.).
   g_eth zeigt auf die gemappte eth_mac-Seite; eth_w/eth_r indizieren wortweise.
   Der in den Aufrufern gehaltene fd bleibt fuer die close()-Aufrufe gueltig. */
static volatile unsigned* g_eth = 0;
static int eth_map(void){ if(!g_eth) g_eth=map_phys(ETH_BASE); return g_eth?0:-1; }
static void eth_w(long fd,unsigned off,unsigned v){ (void)fd; g_eth[off>>2]=v; }
static unsigned eth_r(long fd,unsigned off){ (void)fd; return g_eth[off>>2]; }
static unsigned eth_xfer(long fd,unsigned b){
    eth_w(fd,0x00,b);                                   /* DATA-Schreiben startet 8-Bit-Transfer */
    unsigned g=0; while(eth_r(fd,0x08)&1u){ if(++g>200000u) break; }   /* auf !busy warten */
    return eth_r(fd,0x00)&0xFFu;                        /* zuletzt empfangenes Byte */
}
static void cmd_eth(void){
    long fd=SC4(SYS_openat,AT_FDCWD,"/dev/mem",O_RDWR,0);
    if(fd<0||eth_map()<0){ put("eth: /dev/mem nicht verfuegbar\n"); if(fd>=0) SC1(SYS_close,fd); return; }
    eth_w(fd,0x04,1);                                   /* CS aktiv (low) */
    eth_xfer(fd,0x00);                                  /* Adresse high */
    eth_xfer(fd,0x39);                                  /* Adresse low = VERSIONR */
    eth_xfer(fd,0x00);                                  /* Kontrollbyte: Common-Block, Lesen */
    unsigned ver=eth_xfer(fd,0x00);                     /* Datenphase: Version einlesen */
    eth_w(fd,0x04,0);                                   /* CS inaktiv */
    SC1(SYS_close,fd);
    put("W5500 VERSIONR = "); puthex(ver);
    if(ver==0x04) put("   OK - Chip erkannt.\n");
    else          put("   (erwartet 0x04 - Modul/Verkabelung pruefen: SCK=76 MOSI=77 MISO=48 CS=49)\n");
}

/* ---- W5500-Netzwerk: volle SPI-Framing-Schicht ueber eth_mac/dev/mem ----
   Portiert aus web_demo.c (dort gegen w5500_model.v sim-verifiziert), hier mit
   /dev/mem-Zugriff statt direktem MMIO. Kontrollbyte = (BSB<<3)|(RW<<2)|OM(=0). */
static unsigned espi(long fd,unsigned b){
    eth_w(fd,0x00,b); unsigned g=0; while(eth_r(fd,0x08)&1u){ if(++g>200000u) break; }
    return eth_r(fd,0x00)&0xFFu;
}
static void ecs(long fd,int on){ eth_w(fd,0x04,on?1u:0u); }
static void w5wr(long fd,int bsb,unsigned a,const unsigned char*buf,unsigned n){
    ecs(fd,1); espi(fd,(a>>8)&0xFF); espi(fd,a&0xFF); espi(fd,(unsigned)((bsb<<3)|(1<<2)));
    for(unsigned i=0;i<n;i++) espi(fd,buf[i]); ecs(fd,0);
}
static void w5rd(long fd,int bsb,unsigned a,unsigned char*buf,unsigned n){
    ecs(fd,1); espi(fd,(a>>8)&0xFF); espi(fd,a&0xFF); espi(fd,(unsigned)(bsb<<3));
    for(unsigned i=0;i<n;i++) buf[i]=(unsigned char)espi(fd,0xFF); ecs(fd,0);
}
static void w5w8(long fd,int bsb,unsigned a,unsigned v){ unsigned char c=(unsigned char)v; w5wr(fd,bsb,a,&c,1); }
static unsigned w5r8(long fd,int bsb,unsigned a){ unsigned char c; w5rd(fd,bsb,a,&c,1); return c; }
static unsigned w5r16(long fd,int bsb,unsigned a){ unsigned char b[2]; w5rd(fd,bsb,a,b,2); return (unsigned)((b[0]<<8)|b[1]); }
static void w5w16(long fd,int bsb,unsigned a,unsigned v){ unsigned char b[2]={(unsigned char)(v>>8),(unsigned char)v}; w5wr(fd,bsb,a,b,2); }
#define BSB_COM 0
#define BSB_REG 1
#define BSB_TX  2
#define BSB_RX  3
/* Default-Netz: 192.168.1.50/24, Gateway .1, lokal verwaltete MAC. */
static unsigned char g_ip[4]={192,168,1,50};
static int parse_ip(const char*s,unsigned char*ip){      /* "a.b.c.d" -> 4 Bytes */
    int v=0,n=0; for(const char*p=s;;p++){
        if(*p>='0'&&*p<='9'){ v=v*10+(*p-'0'); if(v>255) return 0; }
        else if(*p=='.'||*p==0){ if(n>3) return 0; ip[n++]=(unsigned char)v; v=0; if(*p==0) break; }
        else return 0; }
    return n==4;
}
static long eth_open(void){ long fd=SC4(SYS_openat,AT_FDCWD,"/dev/mem",O_RDWR,0);
    if(fd<0) return -1; if(eth_map()<0){ SC1(SYS_close,fd); return -1; } return fd; }
static void cmd_netup(const char*iparg){
    if(iparg&&*iparg&&!parse_ip(iparg,g_ip)){ put("netup: IP-Format a.b.c.d erwartet\n"); return; }
    long fd=eth_open(); if(fd<0){ put("netup: /dev/mem nicht verfuegbar\n"); return; }
    unsigned ver=w5r8(fd,BSB_COM,0x0039);
    if(ver!=0x04){ put("netup: W5500 nicht erkannt (VERSIONR="); puthex(ver); put(") - Verkabelung pruefen\n"); SC1(SYS_close,fd); return; }
    unsigned char mac[6]={0x00,0x08,0xDC,0x01,0x02,0x03}; w5wr(fd,BSB_COM,0x0009,mac,6);  /* SHAR */
    unsigned char gw[4]={g_ip[0],g_ip[1],g_ip[2],1};       w5wr(fd,BSB_COM,0x0001,gw,4);   /* GAR  */
    unsigned char sn[4]={255,255,255,0};                   w5wr(fd,BSB_COM,0x0005,sn,4);   /* SUBR */
    w5wr(fd,BSB_COM,0x000F,g_ip,4);                                                         /* SIPR */
    SC1(SYS_close,fd);
    put("Netz aktiv: "); putu(g_ip[0]); putc1('.'); putu(g_ip[1]); putc1('.');
    putu(g_ip[2]); putc1('.'); putu(g_ip[3]);
    put("/24  GW ."); putu(1); put("  -> der W5500 beantwortet jetzt Ping (Hardware).\n");
}
/* nicht-blockierendes Tasten-Abfragen (zum Abbrechen der Warteschleifen) */
static int kbhit(void){ char c; return SC3(SYS_read,0,&c,1)>0; }

/* ---- ifconfig: aktuelle W5500-Netzkonfiguration anzeigen ----
   Liest SHAR/SIPR/SUBR/GAR aus dem Common-Block zurueck + PHYCFGR (Link). */
static void put_ip(const unsigned char*ip){ putu(ip[0]); putc1('.'); putu(ip[1]); putc1('.'); putu(ip[2]); putc1('.'); putu(ip[3]); }
static void put_mac(const unsigned char*m){
    const char*h="0123456789abcdef";
    for(int i=0;i<6;i++){ putc1(h[(m[i]>>4)&0xf]); putc1(h[m[i]&0xf]); if(i<5) putc1(':'); }
}
static void cmd_ifconfig(void){
    long fd=eth_open(); if(fd<0){ put("ifconfig: /dev/mem nicht verfuegbar\n"); return; }
    unsigned ver=w5r8(fd,BSB_COM,0x0039);
    if(ver!=0x04){ put("ifconfig: W5500 nicht erkannt (VERSIONR="); puthex(ver); put(") - 'eth'/'netup' pruefen\n"); SC1(SYS_close,fd); return; }
    unsigned char mac[6],ip[4],sn[4],gw[4];
    w5rd(fd,BSB_COM,0x0009,mac,6);        /* SHAR */
    w5rd(fd,BSB_COM,0x000F,ip,4);         /* SIPR */
    w5rd(fd,BSB_COM,0x0005,sn,4);         /* SUBR */
    w5rd(fd,BSB_COM,0x0001,gw,4);         /* GAR  */
    unsigned phy=w5r8(fd,BSB_COM,0x002E); /* PHYCFGR: bit0 = LNK */
    SC1(SYS_close,fd);
    put("eth0  Link encap:Ethernet  HWaddr "); put_mac(mac); putc1('\n');
    put("      inet "); put_ip(ip); put("  Maske "); put_ip(sn); put("  Gateway "); put_ip(gw); putc1('\n');
    put("      "); put((phy&1)?"LINK AKTIV":"KEIN LINK"); put("  (W5500 VERSIONR 0x04)\n");
    put("      Konfig setzen mit 'netup [IP]'.\n");
}

/* ---- ping: ICMP-Echo ueber den W5500 im IPRAW-Modus ----
   Socket 0 als IPRAW/ICMP (Sn_PROTO=1, Sn_MR=0x03), Echo-Request senden, auf
   Echo-Antwort warten. 'netup' muss vorher gelaufen sein (Quell-IP gesetzt).
   HINWEIS: Sn_PROTO (0x0014) ist im W5500-Datenblatt als reserviert markiert,
   wird fuer IPRAW in der Praxis aber so belegt (WIZnet-Appnote). */
static unsigned icmp_cksum(const unsigned char*d,int n){
    unsigned long s=0; int i;
    for(i=0;i+1<n;i+=2) s+=(unsigned)((d[i]<<8)|d[i+1]);
    if(i<n) s+=(unsigned)(d[i]<<8);
    while(s>>16) s=(s&0xffffu)+(s>>16);
    return (unsigned)((~s)&0xffffu);
}
static void cmd_ping(const char*target){
    unsigned char dst[4];
    if(!target||!*target||!parse_ip(target,dst)){ put("ping: Ziel-IP a.b.c.d erwartet\n"); return; }
    long fd=eth_open(); if(fd<0){ put("ping: /dev/mem nicht verfuegbar\n"); return; }
    if(w5r8(fd,BSB_COM,0x0039)!=0x04){ put("ping: W5500 nicht erkannt - erst 'netup'\n"); SC1(SYS_close,fd); return; }
    /* ICMP-Echo-Request: type8 code0 cksum id seq + Nutzlast */
    unsigned char pkt[32]; int n=8, i=0; const char*pl="nanosipeed";
    pkt[0]=8; pkt[1]=0; pkt[2]=0; pkt[3]=0; pkt[4]=0x12; pkt[5]=0x34; pkt[6]=0x00; pkt[7]=0x01;
    while(pl[i] && n<(int)sizeof pkt) pkt[n++]=(unsigned char)pl[i++];
    unsigned ck=icmp_cksum(pkt,n); pkt[2]=(unsigned char)(ck>>8); pkt[3]=(unsigned char)ck;
    /* Socket 0 als IPRAW/ICMP oeffnen */
    w5w8(fd,BSB_REG,0x0014,0x01);                  /* Sn_PROTO = ICMP (vor OPEN) */
    w5w8(fd,BSB_REG,0x0000,0x03);                  /* Sn_MR = IPRAW */
    w5w8(fd,BSB_REG,0x0001,0x01);                  /* Sn_CR = OPEN */
    { unsigned g=0; while(w5r8(fd,BSB_REG,0x0003)!=0x32){ if(++g>500000u){ put("ping: IPRAW-Socket nicht offen\n"); w5w8(fd,BSB_REG,0x0001,0x10); SC1(SYS_close,fd); return; } } }
    w5wr(fd,BSB_REG,0x000C,dst,4);                 /* Sn_DIPR = Ziel */
    unsigned tw=w5r16(fd,BSB_REG,0x0024);          /* Sn_TX_WR */
    w5wr(fd,BSB_TX,tw,pkt,(unsigned)n);
    w5w16(fd,BSB_REG,0x0024,tw+(unsigned)n);
    w5w8(fd,BSB_REG,0x0002,0xFF);                  /* Sn_IR loeschen */
    w5w8(fd,BSB_REG,0x0001,0x20);                  /* Sn_CR = SEND */
    put("PING "); put_ip(dst); put(" (W5500 IPRAW/ICMP) - Taste bricht ab.\n");
    /* stdin roh+nicht-blockierend fuer Abbruch; Timeout per Zaehler */
    unsigned char saved[64]; int have_t=(SC3(SYS_ioctl,0,TCGETS,(long)saved)==0);
    if(have_t){ unsigned char t[64]; for(int k=0;k<64;k++) t[k]=saved[k];
        unsigned*tf=(unsigned*)t; tf[3]&=~(ICANON_BIT|ECHO_BIT); t[23]=0; t[22]=0; SC3(SYS_ioctl,0,TCSETS,(long)t); }
    unsigned g=0;
    for(;;){
        unsigned rsr=w5r16(fd,BSB_REG,0x0026);     /* Sn_RX_RSR */
        if(rsr>=6){
            unsigned rd=w5r16(fd,BSB_REG,0x0028);  /* Sn_RX_RD */
            unsigned char hdr[6]; w5rd(fd,BSB_RX,rd,hdr,6);   /* IPRAW-Kopf: PeerIP[4]+Len[2] */
            unsigned plen=(unsigned)((hdr[4]<<8)|hdr[5]);
            unsigned char rep[64]; unsigned take=plen>sizeof rep?(unsigned)sizeof rep:plen;
            w5rd(fd,BSB_RX,rd+6,rep,take);
            w5w16(fd,BSB_REG,0x0028,rd+6+plen);
            w5w8(fd,BSB_REG,0x0001,0x40);          /* Sn_CR = RECV */
            put("  Antwort von "); put_ip(hdr);
            if(take>0 && rep[0]==0) { put(": Echo-Antwort, "); putu(plen); put(" Bytes\n"); }
            else { put(": ICMP-Typ "); putu(take>0?rep[0]:0u); putc1('\n'); }
            break;
        }
        if(kbhit()){ put("  abgebrochen.\n"); break; }
        if(++g>3000000u){ put("  Zeitueberschreitung (keine Antwort).\n"); break; }
    }
    if(have_t) SC3(SYS_ioctl,0,TCSETS,(long)saved);
    w5w8(fd,BSB_REG,0x0001,0x10);                  /* Sn_CR = CLOSE */
    SC1(SYS_close,fd);
}

static void cmd_httpd(void){
    long fd=eth_open(); if(fd<0){ put("httpd: /dev/mem nicht verfuegbar\n"); return; }
    if(w5r8(fd,BSB_COM,0x0039)!=0x04){ put("httpd: W5500 nicht erkannt - erst 'netup'\n"); SC1(SYS_close,fd); return; }
    /* stdin voruebergehend roh+nicht-blockierend (zum Abbrechen mit einer Taste) */
    unsigned char saved[64]; int have_t=(SC3(SYS_ioctl,0,TCGETS,(long)saved)==0);
    if(have_t){ unsigned char t[64]; for(int i=0;i<64;i++) t[i]=saved[i];
        unsigned*tf=(unsigned*)t; tf[3]&=~(ICANON_BIT|ECHO_BIT); t[23]=0; t[22]=0;
        SC3(SYS_ioctl,0,TCSETS,(long)t); }
    /* Socket 0: TCP, Port 80, oeffnen + lauschen */
    w5w8 (fd,BSB_REG,0x0000,0x01);                 /* Sn_MR = TCP */
    w5w16(fd,BSB_REG,0x0004,80);                   /* Sn_PORT */
    w5w8 (fd,BSB_REG,0x0001,0x01);                 /* Sn_CR = OPEN */
    { unsigned g=0; while(w5r8(fd,BSB_REG,0x0003)!=0x13){ if(++g>500000u) break; } } /* INIT */
    w5w8 (fd,BSB_REG,0x0001,0x02);                 /* Sn_CR = LISTEN */
    { unsigned g=0; while(w5r8(fd,BSB_REG,0x0003)!=0x14){ if(++g>500000u) break; } } /* LISTEN */
    put("httpd: lausche auf Port 80 ("); putu(g_ip[0]); putc1('.'); putu(g_ip[1]);
    putc1('.'); putu(g_ip[2]); putc1('.'); putu(g_ip[3]); put(") - Taste bricht ab.\n");
    /* auf Verbindung warten (abbrechbar) */
    int aborted=0;
    while(w5r8(fd,BSB_REG,0x0003)!=0x17){ if(kbhit()){ aborted=1; break; } }  /* ESTABLISHED */
    if(!aborted){
        put("httpd: Verbindung hergestellt.\n");
        unsigned rsr=w5r16(fd,BSB_REG,0x0026);     /* Sn_RX_RSR */
        if(rsr){
            unsigned rdp=w5r16(fd,BSB_REG,0x0028); /* Sn_RX_RD */
            unsigned char req[64]; unsigned take=rsr>sizeof req?sizeof req:rsr;
            w5rd(fd,BSB_RX,rdp,req,take);
            w5w16(fd,BSB_REG,0x0028,rdp+rsr);
            w5w8 (fd,BSB_REG,0x0001,0x40);         /* Sn_CR = RECV (gesamten rsr quittieren) */
            put("httpd: Anfrage ("); putu(rsr); put(" B), erste Zeile: ");
            for(unsigned i=0;i<take && req[i]!='\r' && req[i]!='\n';i++) putc1((char)req[i]);
            putc1('\n');
        }
        static const char BODY[]=
            "<html><head><title>NanoSipeed</title></head><body>"
            "<h1>Hallo vom eigenen RISC-V!</h1>"
            "<p>Dieser Webserver laeuft unter Linux auf einem selbst gebauten "
            "RV32IMA-Prozessor im Tang Nano 20K, angebunden ueber ein WIZnet W5500.</p>"
            "</body></html>";
        unsigned blen=0; while(BODY[blen]) blen++;
        unsigned char resp[640]; unsigned n=0; const char*p;
        p="HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\nContent-Length: ";
        while(*p) resp[n++]=(unsigned char)*p++;
        { char b[10]; int c=0; unsigned v=blen; if(!v) b[c++]='0'; while(v){b[c++]='0'+v%10u; v/=10u;} while(c) resp[n++]=(unsigned char)b[--c]; }
        resp[n++]='\r'; resp[n++]='\n'; resp[n++]='\r'; resp[n++]='\n';
        for(unsigned i=0;i<blen;i++) resp[n++]=(unsigned char)BODY[i];
        unsigned tw=w5r16(fd,BSB_REG,0x0024);      /* Sn_TX_WR */
        w5wr(fd,BSB_TX,tw,resp,n);
        w5w16(fd,BSB_REG,0x0024,tw+n);
        w5w8 (fd,BSB_REG,0x0001,0x20);             /* Sn_CR = SEND */
        w5w8 (fd,BSB_REG,0x0001,0x08);             /* Sn_CR = DISCON */
        put("httpd: Seite gesendet ("); putu(n); put(" B), Verbindung geschlossen.\n");
    } else put("httpd: abgebrochen.\n");
    if(have_t) SC3(SYS_ioctl,0,TCSETS,(long)saved);
    SC1(SYS_close,fd);
}

/* ---- telnetd: Fern-Shell ueber W5500-TCP (Port 23) ----
   Nutzt denselben Socket-0-Mechanismus wie httpd. stdout wird per g_net in den
   Netz-Puffer umgeleitet; die Kommandos (exec_builtin) laufen unveraendert, nur
   ihre Ausgabe geht zum Client. Eingabe kommt zeilenweise aus dem RX-Puffer.
   UNVERSCHLUESSELT - der Vorlaeufer von SSH ("erst Netz"). */
static long g_netfd = -1;
static unsigned char g_netbuf[1024];
static unsigned g_netlen = 0;
static int exec_builtin(int ac, char**argv);     /* unten definiert */
static int split(char*line,char**argv,int max);  /* unten definiert */
static void net_flush(void){
    if(!g_netlen || g_netfd<0) return;
    long fd=g_netfd; unsigned g;
    g=0; while(w5r16(fd,BSB_REG,0x0020) < g_netlen){ if(++g>500000u) break; }  /* Sn_TX_FSR */
    unsigned tw=w5r16(fd,BSB_REG,0x0024);          /* Sn_TX_WR */
    w5wr(fd,BSB_TX,tw,g_netbuf,g_netlen);
    w5w16(fd,BSB_REG,0x0024,tw+g_netlen);
    w5w8 (fd,BSB_REG,0x0001,0x20);                 /* SEND */
    g=0; while(!(w5r8(fd,BSB_REG,0x0002)&0x10)){ if(++g>500000u) break; } /* auf SENDOK warten */
    w5w8 (fd,BSB_REG,0x0002,0x10);                 /* Sn_IR SENDOK quittieren */
    g_netlen=0;
}
static void net_out(const char*s,unsigned n){
    for(unsigned i=0;i<n;i++){ if(g_netlen>=sizeof g_netbuf) net_flush(); g_netbuf[g_netlen++]=(unsigned char)s[i]; }
}
/* ein Byte aus dem Socket; -1 wenn Verbindung zu. Quittiert byteweise. */
static int net_getb(long fd){
    for(;;){
        unsigned rsr=w5r16(fd,BSB_REG,0x0026);     /* Sn_RX_RSR */
        if(rsr){
            unsigned rdp=w5r16(fd,BSB_REG,0x0028); unsigned char b;
            w5rd(fd,BSB_RX,rdp,&b,1); w5w16(fd,BSB_REG,0x0028,rdp+1);
            w5w8(fd,BSB_REG,0x0001,0x40);          /* RECV */
            return b;
        }
        unsigned sr=w5r8(fd,BSB_REG,0x0003);
        if(sr!=0x17) return -1;                    /* nicht mehr ESTABLISHED + nichts da */
        if(kbhit()) return -2;                     /* Konsolentaste -> Server abbrechen */
    }
}
static int net_readline(long fd,char*buf,int max){ /* -1 zu, -2 abgebrochen */
    int len=0;
    for(;;){
        int c=net_getb(fd);
        if(c<0) return c;
        if(c==0xFF){ net_getb(fd); net_getb(fd); continue; }   /* Telnet-IAC (3 Byte) schlucken */
        if(c=='\r') continue;
        if(c=='\n'){ buf[len]=0; return len; }
        if(c==0x7f||c==0x08){ if(len>0) len--; continue; }     /* Backspace */
        if(c<0x20) continue;
        if(len<max-1) buf[len++]=(char)c;
    }
}
static void cmd_telnetd(void){
    if(g_net){ put("telnetd: schon im Netz-Modus\n"); return; }
    long fd=eth_open(); if(fd<0){ put("telnetd: /dev/mem nicht verfuegbar\n"); return; }
    if(w5r8(fd,BSB_COM,0x0039)!=0x04){ put("telnetd: W5500 nicht erkannt - erst 'netup'\n"); SC1(SYS_close,fd); return; }
    unsigned char saved[64]; int have_t=(SC3(SYS_ioctl,0,TCGETS,(long)saved)==0);
    if(have_t){ unsigned char t[64]; for(int i=0;i<64;i++) t[i]=saved[i];
        unsigned*tf=(unsigned*)t; tf[3]&=~(ICANON_BIT|ECHO_BIT); t[23]=0; t[22]=0;
        SC3(SYS_ioctl,0,TCSETS,(long)t); }
    w5w8 (fd,BSB_REG,0x0000,0x01);                 /* TCP */
    w5w16(fd,BSB_REG,0x0004,23);                   /* Port 23 */
    w5w8 (fd,BSB_REG,0x0001,0x01);                 /* OPEN */
    { unsigned g=0; while(w5r8(fd,BSB_REG,0x0003)!=0x13){ if(++g>500000u) break; } }
    w5w8 (fd,BSB_REG,0x0001,0x02);                 /* LISTEN */
    { unsigned g=0; while(w5r8(fd,BSB_REG,0x0003)!=0x14){ if(++g>500000u) break; } }
    put("telnetd: lausche auf Port 23 ("); putu(g_ip[0]); putc1('.'); putu(g_ip[1]);
    putc1('.'); putu(g_ip[2]); putc1('.'); putu(g_ip[3]); put(") - Konsolentaste bricht ab.\n");
    int aborted=0;
    while(w5r8(fd,BSB_REG,0x0003)!=0x17){ if(kbhit()){ aborted=1; break; } }
    if(!aborted){
        put("telnetd: Client verbunden.\n");
        g_netfd=fd; g_netlen=0; g_net=1;            /* ab jetzt stdout -> Socket */
        net_out("\r\nNanoSipeed-Shell ueber Netz (telnet). 'exit' trennt.\r\n",54);
        char line[256]; char*argv[16];
        for(;;){
            net_out("nanosipeed:/# ",14); net_flush();
            int r=net_readline(fd,line,sizeof line);
            if(r<0) break;                          /* Verbindung zu / abgebrochen */
            if(r==0) continue;
            int ac=split(line,argv,16); if(ac==0) continue;
            if(streq(argv[0],"exit")||streq(argv[0],"logout")){ net_out("abgemeldet.\r\n",12); net_flush(); break; }
            exec_builtin(ac,argv);
            net_flush();
        }
        g_net=0; g_netfd=-1; g_netlen=0;            /* Ausgabe zurueck auf Konsole */
        w5w8(fd,BSB_REG,0x0001,0x08);               /* DISCON */
        put("telnetd: Sitzung beendet.\n");
    } else put("telnetd: abgebrochen.\n");
    if(have_t) SC3(SYS_ioctl,0,TCSETS,(long)saved);
    SC1(SYS_close,fd);
}

/* ---- 2. CPU (Co-Prozessor) ueber MMIO @ 0x0200_9000 ----
   Linux gibt dem zweiten rv32i-Kern einen Auftrag und holt das Ergebnis.
   Mailbox: +0x00 START/{done,busy}, +0x04 ARG, +0x08 RESULT, +0x0C CMD.
   SH-IN (Eingabe) @ +0x400, SH-OUT (Ausgabe) @ +0x800. Befehle: 0=Summe, 1=SHA-256. */
#define COPROC_BASE 0x02009000u
#define COPROC_IN   0x02009400u   /* Eingabepuffer: 256 Woerter (Wortindex 0x100) */
#define COPROC_OUT  0x02009800u   /* Ausgabepuffer: 64 Woerter (SHA-Digest, Wortindex 0x200) */
#define COP_IW   0x100            /* (COPROC_IN  - COPROC_BASE)/4 */
#define COP_OW   0x200            /* (COPROC_OUT - COPROC_BASE)/4 */

/* Zugriff ueber mmap (read()/write() auf /dev/mem wuerde paniken). Die Mailbox und
   die Ein-/Ausgabepuffer liegen alle in der einen 4K-Seite ab COPROC_BASE. */
static volatile unsigned* g_coproc = 0;
static int coproc_map(void){ if(!g_coproc) g_coproc=map_phys(COPROC_BASE); return g_coproc?0:-1; }
/* gemeinsamer Ablauf: CMD+ARG setzen, starten, auf done pollen. Rueckgabe st. */
static unsigned coproc_run(unsigned cmd, unsigned arg){
    unsigned g=0, st=0;
    g_coproc[0x0C>>2]=cmd;   /* CMD */
    g_coproc[0x04>>2]=arg;   /* ARG */
    g_coproc[0x00>>2]=1;     /* START */
    do { st=g_coproc[0]; } while(!(st&2u) && ++g<4000000u);
    return st;
}
static void cmd_coproc(const char*ns){
    if(!ns||!*ns){ put("coproc: N fehlt  (coproc N -> Summe von 1..N via shared RAM)\n"); return; }
    unsigned n=(unsigned)atou(ns);
    if(n<1u) n=1u;
    if(n>256u){ put("coproc: N auf 256 begrenzt (Puffer = 256 Woerter)\n"); n=256u; }
    if(coproc_map()<0){ put("coproc: /dev/mem nicht verfuegbar\n"); return; }
    unsigned i;
    /* Eingabepuffer mit 1..N fuellen (der 2. Kern sieht ihn bei 0x2000_0000). */
    for(i=0;i<n;i++) g_coproc[COP_IW+i]=i+1u;
    unsigned st=coproc_run(0u,n);
    unsigned res=g_coproc[0x08>>2];
    if(st&2u){ put("2. Kern: Summe Puffer[0..") ; putu(n-1u); put("] = "); putu(res);
               put("  (Daten via shared RAM)\n"); }
    else put("coproc: 2. Kern antwortet nicht (done kam nicht)\n");
}

/* sha256 TEXT -> SHA-256 von TEXT auf dem 2. Kern (Krypto-Offload via shared RAM). */
static void cmd_sha256(const char*s){
    if(!s) s="";
    unsigned n=slen(s);
    if(n>1024u){ put("sha256: Eingabe auf 1024 Byte begrenzt\n"); n=1024u; }
    if(coproc_map()<0){ put("sha256: /dev/mem nicht verfuegbar\n"); return; }
    unsigned i,j,w;
    /* Nachricht wortweise (little-endian gepackt) in den Eingabepuffer schreiben. */
    for(i=0;i<n;i+=4){
        w=0; for(j=0;j<4u && i+j<n;j++) w|=((unsigned)(unsigned char)s[i+j])<<(8u*j);
        g_coproc[COP_IW + (i>>2)]=w;
    }
    unsigned st=coproc_run(1u,n);
    if(st&2u){
        put("SHA-256: ");
        for(i=0;i<8u;i++){
            unsigned h=g_coproc[COP_OW + i];
            int b; for(b=28;b>=0;b-=4){ unsigned d=(h>>b)&0xf; putc1(d<10?('0'+d):('a'+d-10)); }
        }
        put("  (2. Kern)\n");
    } else put("sha256: 2. Kern antwortet nicht (done kam nicht)\n");
}

/* ================= SSH-Server (Eigencode) als Builtin =====================
   Bindet ssh_server_run() aus ssh_server.c (kompletter curve25519/Ed25519/
   ChaCha20-Poly1305-Stack, host-verifiziert gegen echtes OpenSSH) an die
   2. UART (uart2_mmio @ phys 0x0200_1000) ueber /dev/mem. Die SSH-Sitzung
   laeuft also auf der SEPARATEN seriellen Leitung (Pins 71=TX/72=RX), waehrend
   diese Konsole (hvc0) fuer Status frei bleibt. Der zugelassene Nutzerschluessel
   kommt als OpenSSH-".pub" von der microSD (/mnt/authorized_key.pub).
   Die Krypto ist freistehend: braucht nur memcpy/memset/memcmp/strlen (hier
   definiert) plus die 64-bit-Arithmetik-Helfer aus libgcc (-lgcc beim Linken). */
#include <stddef.h>
void *memcpy(void*d,const void*s,size_t n){ unsigned char*D=d; const unsigned char*S=s; while(n--)*D++=*S++; return d; }
void *memset(void*d,int c,size_t n){ unsigned char*D=d; while(n--)*D++=(unsigned char)c; return d; }
int   memcmp(const void*a,const void*b,size_t n){ const unsigned char*A=a,*B=b; while(n--){ if(*A!=*B) return (int)*A-(int)*B; A++; B++; } return 0; }
size_t strlen(const char*s){ const char*p=s; while(*p)p++; return (size_t)(p-s); }
#include "ssh_server.c"

/* ---- UART2-Byte-Kanal fuer ssh_io (uart2_mmio @ 0x0200_1xxx ueber /dev/mem) ----
   Register: 0x08 TX (Byte schreiben), 0x0C STAT (bit0=tx_busy, bit1=rx_has),
   0x14 RX (naechstes empfangenes Byte). Zugriff wie bei eth_mac: mmap (g_u2). */
#define U2_BASE 0x02001000u
typedef struct { long fd; } u2chan;
/* Zugriff ueber mmap (read()/write() auf /dev/mem wuerde paniken). g_u2 zeigt auf
   die gemappte uart2_mmio-Seite; die ctx->fd im u2chan wird nicht mehr gebraucht. */
static volatile unsigned* g_u2 = 0;
static void     u2_w(long fd,unsigned off,unsigned v){ (void)fd; g_u2[off>>2]=v; }
static unsigned u2_r(long fd,unsigned off){ (void)fd; return g_u2[off>>2]; }
static int u2_recv(void*ctx,uint8_t*b,uint32_t n){     /* >=1 Byte blockierend, Rest aus FIFO */
    if(n==0) return 0;
    long fd=((u2chan*)ctx)->fd; uint32_t i=0;
    while(!(u2_r(fd,0x0C)&2u)){}                        /* auf erstes Byte warten */
    b[i++]=(uint8_t)(u2_r(fd,0x14)&0xFFu);
    while(i<n && (u2_r(fd,0x0C)&2u)) b[i++]=(uint8_t)(u2_r(fd,0x14)&0xFFu);
    return (int)i;
}
static int u2_send(void*ctx,const uint8_t*b,uint32_t n){
    long fd=((u2chan*)ctx)->fd;
    for(uint32_t i=0;i<n;i++){ while(u2_r(fd,0x0C)&1u){} u2_w(fd,0x08,b[i]); }  /* auf !tx_busy warten */
    return 0;
}

/* ---- zugelassenen ssh-ed25519-Schluessel aus /mnt/authorized_key.pub lesen ---- */
static int ssh_b64val(int ch){
    if(ch>='A'&&ch<='Z') return ch-'A';
    if(ch>='a'&&ch<='z') return ch-'a'+26;
    if(ch>='0'&&ch<='9') return ch-'0'+52;
    if(ch=='+') return 62;
    if(ch=='/') return 63;
    return -1;
}
static int ssh_read_authorized(uint8_t pub[32]){
    long fd=SC4(SYS_openat,AT_FDCWD,SD_MNT"/authorized_key.pub",O_RDONLY,0);
    if(fd<0) return -1;
    char line[600]; int ln=0; long r;
    while(ln<(int)sizeof line-1 && (r=SC3(SYS_read,fd,(long)(line+ln),sizeof line-1-ln))>0) ln+=(int)r;
    SC1(SYS_close,fd);
    if(ln<=0) return -1;
    line[ln]=0;
    char*sp=0; for(char*p=line;*p;p++) if(*p==' '){ sp=p; break; }
    if(!sp) return -1;
    char*b64=sp+1;
    for(char*p=b64;*p;p++) if(*p==' '||*p=='\n'||*p=='\r'){ *p=0; break; }
    uint8_t blob[128]; int acc=0,bits=0,nb=0;
    for(char*p=b64;*p;p++){ int v=ssh_b64val((unsigned char)*p); if(v<0) continue;
        acc=(acc<<6)|v; bits+=6; if(bits>=8){ bits-=8; if(nb<(int)sizeof blob) blob[nb++]=(uint8_t)(acc>>bits); } }
    if(nb < 4+11+4+32) return -1;
    if(!(blob[0]==0&&blob[1]==0&&blob[2]==0&&blob[3]==11)) return -1;      /* len("ssh-ed25519")=11 */
    if(memcmp(blob+4,"ssh-ed25519",11)!=0) return -1;
    int off=4+11;
    if(!(blob[off]==0&&blob[off+1]==0&&blob[off+2]==0&&blob[off+3]==32)) return -1; /* keylen=32 */
    memcpy(pub,blob+off+4,32); return 0;
}

static void cmd_sshd(void){
    uint8_t authorized[32];
    if(ssh_read_authorized(authorized)!=0){
        put("sshd: "SD_MNT"/authorized_key.pub fehlt oder ist kein ssh-ed25519-Schluessel.\n");
        put("      Erzeuge einen Schluessel und lege den .pub (eine Zeile) auf die microSD:\n");
        put("        ssh-keygen -t ed25519 -f userkey\n");
        put("        cp userkey.pub "SD_MNT"/authorized_key.pub   (auf der Karte)\n");
        return;
    }
    if(!g_u2) g_u2=map_phys(U2_BASE);
    if(!g_u2){ put("sshd: /dev/mem nicht verfuegbar\n"); return; }
    /* Host-Identitaet: fester Seed -> stabiler Fingerprint ueber Reboots.
       Ephemeral (X25519): aus CLINT-mtime (0x0201BFF8/BFFC) gestreut -> je Sitzung
       anders. TODO fuer spaeter: kryptografischer DRBG/TRNG statt mtime-Streuung. */
    uint8_t hostseed[32], eph[32];
    for(int i=0;i<32;i++) hostseed[i]=(uint8_t)(0x5A ^ (i*7+3));
    unsigned t0=0,t1=0;
    { volatile unsigned* clint=map_phys(0x0201B000u);           /* CLINT-mtime-Seite */
      if(clint){ t0=clint[0xFF8>>2]; t1=clint[0xFFC>>2]; unmap_phys(clint); } }
    for(int i=0;i<32;i++) eph[i]=(uint8_t)(((t0>>((i*5u)&24u)) ^ (t1*2654435761u>>((i*3u)&24u)) ^ (unsigned)(i*31+7)) & 0xFFu);
    u2chan ch; ch.fd=0;
    ssh_io io={ u2_recv, u2_send, &ch };
    put("sshd: SSH-Server laeuft auf der 2. UART (Pins 71=TX / 72=RX, 115200 8N1).\n");
    put("      Host-seitig verbinden (serielle Byte-Bruecke als ProxyCommand):\n");
    put("        stty -F /dev/ttyUSB2 115200 raw -echo\n");
    put("        ssh -o ProxyCommand='sh -c \"cat /dev/ttyUSB2 & cat >/dev/ttyUSB2\"' \\\n");
    put("            -i userkey -o StrictHostKeyChecking=no testuser@nano\n");
    put("      (laeuft bis der Client die Verbindung schliesst) ...\n");
    int rc=ssh_server_run(&io,hostseed,eph,authorized);
    put(rc==0 ? "\nsshd: Sitzung beendet.\n" : "\nsshd: Sitzung mit Fehler beendet.\n");
}

static const char* HELP =
"NanoSipeed-Shell - eingebaute Befehle:\n"
"  help            diese Hilfe\n"
"  echo TEXT       Text ausgeben\n"
"  ls [PFAD]       Verzeichnis listen\n"
"  cat DATEI       Datei ausgeben  (z.B. cat /proc/cpuinfo)\n"
"  mkdir VERZ      Verzeichnis anlegen\n"
"  rmdir VERZ      leeres Verzeichnis entfernen\n"
"  rm DATEI        Datei loeschen\n"
"  mv ALT NEU      umbenennen/verschieben\n"
"  cp QUELLE ZIEL  Datei kopieren\n"
"  touch DATEI     leere Datei anlegen / Zugriff aktualisieren\n"
"  nano DATEI      kleiner Voll-Bild-Editor (^O speichern, ^X beenden)\n"
"  head [-n N] DAT erste N Zeilen (Default 10)\n"
"  wc DATEI        Zeilen/Woerter/Bytes zaehlen\n"
"  grep MUSTER DAT Zeilen mit MUSTER finden\n"
"  hexdump DATEI   Hex+ASCII-Ausgabe\n"
"  df [PFAD]       Belegung des Dateisystems (Default "SD_MNT")\n"
"  date [EPOCH]    Datum/Uhrzeit zeigen (oder mit EPOCH stellen)\n"
"  hostname        Rechnername\n"
"  eth             W5500-Ethernet-Chip erkennen (liest VERSIONR)\n"
"  netup [IP]      W5500-Netz setzen (Default 192.168.1.50) -> Ping geht\n"
"  ifconfig        aktuelle W5500-Netzkonfiguration anzeigen (MAC/IP/GW/Link)\n"
"  ping ZIEL-IP    ICMP-Echo ueber den W5500 senden (IPRAW)\n"
"  httpd           Mini-Webserver auf Port 80 (eine Verbindung, Taste bricht ab)\n"
"  telnetd         Fern-Shell ueber TCP Port 23 (unverschluesselt; Taste bricht ab)\n"
"  sshd            SSH-Server (Eigenkrypto) auf der 2. UART; Schluessel: "SD_MNT"/authorized_key.pub\n"
"  coproc N        2. Kern summiert Puffer 1..N via shared RAM (N<=256)\n"
"  sha256 TEXT     SHA-256 von TEXT auf dem 2. Kern rechnen (Krypto-Offload)\n"
"  uname           Kernel/Architektur\n"
"  free            Speicher gesamt/frei\n"
"  uptime          Laufzeit seit Boot\n"
"  ps              laufende Prozesse (aus /proc)\n"
"  pwd             aktuelles Verzeichnis\n"
"  cd [VERZ]       Verzeichnis wechseln (ohne Arg: nach /)\n"
"  whoami          angemeldeter Benutzer\n"
"  history         bisher getippte Befehle (Pfeil hoch/runter blaettert)\n"
"  peek ADR [N]    N 32-bit-Woerter ab ADR lesen (/dev/mem)\n"
"  poke ADR WERT   32-bit-Wert nach ADR schreiben (/dev/mem)\n"
"  periph          Selbsttest WS2812/1-Wire/Encoder/IR (MMIO 0x0200A..D)\n"
"  mount           microSD-Karte unter "SD_MNT" einhaengen (VFAT)\n"
"  umount          microSD-Karte wieder aushaengen\n"
"  rx [PFAD]       Datei ueber die Konsole empfangen (Host: nsh_rx.py); ohne\n"
"                  PFAD -> "SD_MNT"/IMAGE. Danach 'reboot' laedt das neue IMAGE.\n"
"  run PFAD [ARGS] externes Programm starten (z.B. run /micropython)\n"
"  sync            Schreib-Puffer auf die Karte schreiben\n"
"  sleep N         N Sekunden warten\n"
"  clear           Bildschirm loeschen\n"
"  reboot|poweroff System herunterfahren (SBI)\n"
"  exit            abmelden (zurueck zum Login)\n"
"\n"
"  Ausgabe umleiten:  BEFEHL > DATEI   (z.B. echo hallo > "SD_MNT"/notiz.txt)\n";

/* Zeile in Tokens zerlegen (in-place), gibt Anzahl zurueck. */
static int split(char*line,char**argv,int max){
    int n=0; char*p=line;
    for(;;){
        while(*p==' '||*p=='\t') *p++=0;
        if(!*p) break;
        if(n<max) argv[n++]=p;
        while(*p&&*p!=' '&&*p!='\t') p++;
    }
    return n;
}

/* ---- Login ---- */
static long readline(char*buf,int max){        /* liest eine Zeile (ICANON), trimmt \n/\r */
    long r=SC3(SYS_read,0,buf,max-1);
    if(r<=0) return r;
    while(r>0&&(buf[r-1]=='\n'||buf[r-1]=='\r')) r--;
    buf[r]=0; return r;
}
static unsigned djb2(const char*s){            /* simpler Passwort-Hash (kein Klartext im Binary) */
    unsigned h=5381; while(*s){ h=h*33u+(unsigned char)*s; s++; } return h;
}
#define LOGIN_USER "root"
#define PW_HASH 0x0d3a3eb6u                     /* djb2("mammut") */

/* Fragt Benutzer + Passwort ab, kehrt erst bei korrekter Anmeldung zurueck.
   Passwort wird nicht geecht (ECHO per termios aus; faellt die Konsole kein
   termios, bleibt Echo an - Login funktioniert trotzdem). */
static void login_gate(void){
    char user[64], pass[128];
    unsigned char t[64]; unsigned *tf=(unsigned*)t;
    for(;;){
        put("\nNanoSipeed Linux (eigener RV32IMA-Kern)\n");
        put("nanosipeed login: ");
        if(readline(user,sizeof user)<=0){ sleep_s(1); continue; }
        put("Password: ");
        int have_t=(SC3(SYS_ioctl,0,TCGETS,(long)t)==0);
        unsigned saved=0;
        if(have_t){ saved=tf[3]; tf[3]&=~ECHO_BIT; SC3(SYS_ioctl,0,TCSETS,(long)t); }
        long pr=readline(pass,sizeof pass);
        if(have_t){ tf[3]=saved; SC3(SYS_ioctl,0,TCSETS,(long)t); }
        put("\n");
        if(pr<0) pass[0]=0;
        int ok = streq(user,LOGIN_USER) && (djb2(pass)==PW_HASH);
        for(int i=0;i<(int)sizeof pass;i++) pass[i]=0;   /* Passwort aus RAM wischen */
        if(ok){ put("Willkommen. 'help' fuer Befehle, 'exit' zum Abmelden.\n"); return; }
        put("Login incorrect\n");
        sleep_s(1);
    }
}

/* ---- Zeilen-Editor mit History (Rohmodus) ---- */
#define HISTN 16
static char g_hist[HISTN][256];
static int  g_hn=0;                        /* Anzahl gespeicherter Zeilen (<=HISTN) */
static void scopy(char*d,const char*s,int max){ int i=0; while(s[i]&&i<max-1){d[i]=s[i];i++;} d[i]=0; }
static void hist_add(const char*s){
    if(!*s) return;
    if(g_hn>0 && streq(g_hist[g_hn-1],s)) return;           /* kein direktes Duplikat */
    if(g_hn<HISTN) scopy(g_hist[g_hn++],s,256);
    else { for(int k=1;k<HISTN;k++) scopy(g_hist[k-1],g_hist[k],256); scopy(g_hist[HISTN-1],s,256); }
}
static void redraw(const char*prompt,const char*buf,int len,int cur){
    put("\r"); put(prompt); w(1,buf,(unsigned)len); put("\033[K");   /* Zeile neu + bis Ende loeschen */
    for(int i=len;i>cur;i--) put("\033[D");                          /* Cursor auf Position */
}
/* Liest eine Zeile mit Editing+History. Rohmodus (ICANON/ECHO aus, VMIN=1);
   faellt die Konsole kein termios, -> einfache Kernel-Zeile ohne History. */
static long read_line_edit(char*buf,int max,const char*prompt){
    unsigned char t[64]; unsigned *tf=(unsigned*)t;
    if(SC3(SYS_ioctl,0,TCGETS,(long)t)!=0){ put(prompt); return readline(buf,max); }
    unsigned saved_l=tf[3]; unsigned char saved_vmin=t[23],saved_vtime=t[22];
    tf[3]&=~(ICANON_BIT|ECHO_BIT); t[23]=1; t[22]=0;                 /* VMIN=1,VTIME=0 */
    SC3(SYS_ioctl,0,TCSETS,(long)t);
    put(prompt);
    int len=0,cur=0,hb=g_hn; char saved_line[256]; saved_line[0]=0; buf[0]=0;
    for(;;){
        char c; if(SC3(SYS_read,0,&c,1)<=0) continue;
        if(c=='\r'||c=='\n'){ putc1('\n'); break; }
        else if(c==0x7f||c==0x08){ if(cur>0){ for(int i=cur-1;i<len-1;i++) buf[i]=buf[i+1]; len--; cur--; buf[len]=0; redraw(prompt,buf,len,cur); } }
        else if(c==0x03){ putc1('\n'); len=0; cur=0; buf[0]=0; break; }   /* Ctrl-C: leere Zeile */
        else if(c==0x0c){ put("\033[2J\033[H"); redraw(prompt,buf,len,cur); }  /* Ctrl-L */
        else if(c==0x1b){                                                /* ESC-Sequenz */
            char s1,s2; if(SC3(SYS_read,0,&s1,1)<=0||s1!='[') continue;
            if(SC3(SYS_read,0,&s2,1)<=0) continue;
            if(s2=='A'){ if(hb>0){ if(hb==g_hn) scopy(saved_line,buf,256); hb--; scopy(buf,g_hist[hb],max); len=(int)slen(buf); cur=len; redraw(prompt,buf,len,cur); } }
            else if(s2=='B'){ if(hb<g_hn){ hb++; scopy(buf,(hb==g_hn)?saved_line:g_hist[hb],max); len=(int)slen(buf); cur=len; redraw(prompt,buf,len,cur); } }
            else if(s2=='C'){ if(cur<len){ cur++; put("\033[C"); } }
            else if(s2=='D'){ if(cur>0){ cur--; put("\033[D"); } }
            else if(s2=='H'){ cur=0; redraw(prompt,buf,len,cur); }
            else if(s2=='F'){ cur=len; redraw(prompt,buf,len,cur); }
            else if(s2>='1'&&s2<='9'){ char tmp; SC3(SYS_read,0,&tmp,1); }  /* z.B. '3~' schlucken */
        }
        else if((unsigned char)c>=0x20 && (unsigned char)c<0x7f){
            if(len<max-1){ for(int i=len;i>cur;i--) buf[i]=buf[i-1]; buf[cur]=c; len++; cur++; buf[len]=0; redraw(prompt,buf,len,cur); }
        }
    }
    tf[3]=saved_l; t[23]=saved_vmin; t[22]=saved_vtime; SC3(SYS_ioctl,0,TCSETS,(long)t);
    buf[len]=0; return len;
}

/* ---- cd / pwd: Arbeitsverzeichnis wechseln/anzeigen (echter chdir) ----
   Alle Builtins nutzen AT_FDCWD, daher wirken relative Pfade (cat, ls, grep,
   nano ...) nach einem cd automatisch im neuen Verzeichnis. */
static void cmd_cd(const char*path){
    const char*p=(path&&*path)?path:"/";
    long r=SC1(SYS_chdir,p);
    if(r<0){ put("cd: "); put(p); put(": kein solches Verzeichnis\n"); }
}
static void cmd_pwd(void){
    char buf[256];
    long r=SC2(SYS_getcwd,(long)buf,sizeof buf);
    if(r>0){ put(buf); putc1('\n'); }
    else put("/\n");
}

/* ===================== nano - kleiner Voll-Bild-Editor =====================
   Freistehend, nur Syscalls + ANSI-Escapes (wie der Zeilen-Editor). Laedt die
   Datei in einen festen Puffer, editiert im Rohmodus (ICANON/ECHO aus), scrollt
   zeilenweise. Tasten: Pfeile bewegen, Pos1/Ende, Bild auf/ab, Entf, Ruecktaste,
   Enter; ^O speichert, ^X beendet (fragt bei ungespeicherten Aenderungen). Nur
   auf der Konsole (nicht ueber telnetd). Lange Zeilen werden in der Anzeige bei
   78 Zeichen mit '>' gekappt (der Inhalt bleibt vollstaendig). */
#define ED_CAP 16384
static char g_ed[ED_CAP];
static int ln_start(const char*b,int pos){ while(pos>0 && b[pos-1]!='\n') pos--; return pos; }
static int ln_end(const char*b,int n,int pos){ while(pos<n && b[pos]!='\n') pos++; return pos; }
static void ed_goto(int row,int col){ put("\033["); putu((unsigned)row); putc1(';'); putu((unsigned)col); putc1('H'); }

static void cmd_nano(const char*path){
    if(g_net){ put("nano: nur auf der Konsole verfuegbar\n"); return; }
    unsigned char t[64]; unsigned *tf=(unsigned*)t;
    if(SC3(SYS_ioctl,0,TCGETS,(long)t)!=0){ put("nano: Konsole ohne termios -> kein Vollbild\n"); return; }
    /* Datei laden (falls vorhanden) */
    int n=0;
    long fd=SC4(SYS_openat,AT_FDCWD,path,O_RDONLY,0);
    if(fd>=0){ long r; while(n<ED_CAP && (r=SC3(SYS_read,fd,(long)(g_ed+n),ED_CAP-n))>0) n+=(int)r; SC1(SYS_close,fd); }
    int cur=0, top=0, modified=0, saved=-1;
    const int ROWS=23;
    /* Rohmodus */
    unsigned saved_l=tf[3]; unsigned char svmin=t[23], svtime=t[22];
    tf[3]&=~(ICANON_BIT|ECHO_BIT); t[23]=1; t[22]=0; SC3(SYS_ioctl,0,TCSETS,(long)t);

    for(;;){
        /* Cursor-Zeile/Spalte bestimmen */
        int cls=ln_start(g_ed,cur), cl=0;
        for(int i=0;i<cls;i++) if(g_ed[i]=='\n') cl++;
        int cc=cur-cls;
        if(cl<top) top=cl;
        if(cl>=top+ROWS) top=cl-ROWS+1;
        if(top<0) top=0;
        /* Neuzeichnen */
        put("\033[H\033[2J");
        { int li=0, i=0;
          while(i<=n && li<top+ROWS){
              int s=i; while(i<n && g_ed[i]!='\n') i++;
              int e=i;
              if(li>=top){
                  int len=e-s, show=len>78?78:len;
                  if(show>0) w(1,g_ed+s,(unsigned)show);
                  if(len>78) put(">");
                  put("\r\n");
              }
              if(i<n){ i++; li++; } else { break; }
          }
        }
        /* Statuszeile */
        ed_goto(ROWS+1,1);
        put("\033[7m nano  "); put(path); if(modified) put(" *");
        if(saved>=0){ put("   ["); putu((unsigned)saved); put(" Bytes gespeichert]"); saved=-1; }
        put("   ^O Speichern  ^X Beenden"); put("\033[K\033[0m");
        /* Cursor setzen */
        ed_goto(cl-top+1, (cc>78?78:cc)+1);

        char c; if(SC3(SYS_read,0,&c,1)<=0) continue;
        if(c==0x18){                               /* ^X Beenden */
            if(modified){
                ed_goto(ROWS+1,1);
                put("\033[7m Aenderungen speichern? (j/n/ESC) \033[K\033[0m");
                char a; if(SC3(SYS_read,0,&a,1)<=0) a='n';
                if(a==0x1b) continue;              /* abbrechen */
                if(a=='j'||a=='J'){
                    long wf=SC4(SYS_openat,AT_FDCWD,path,O_WRONLY|O_CREAT|O_TRUNC,MODE_644);
                    if(wf>=0){ int off=0; while(off<n){ long wr=SC3(SYS_write,wf,(long)(g_ed+off),n-off); if(wr<=0) break; off+=(int)wr; } SC1(SYS_close,wf); }
                }
            }
            break;
        }
        else if(c==0x0f){                          /* ^O Speichern */
            long wf=SC4(SYS_openat,AT_FDCWD,path,O_WRONLY|O_CREAT|O_TRUNC,MODE_644);
            if(wf>=0){ int off=0; while(off<n){ long wr=SC3(SYS_write,wf,(long)(g_ed+off),n-off); if(wr<=0) break; off+=(int)wr; } SC1(SYS_close,wf); saved=n; modified=0; }
            else saved=0;
        }
        else if(c=='\r'||c=='\n'){                 /* Zeilenumbruch */
            if(n<ED_CAP){ for(int i=n;i>cur;i--) g_ed[i]=g_ed[i-1]; g_ed[cur]='\n'; n++; cur++; modified=1; }
        }
        else if(c==0x7f||c==0x08){                 /* Ruecktaste */
            if(cur>0){ for(int i=cur-1;i<n-1;i++) g_ed[i]=g_ed[i+1]; cur--; n--; modified=1; }
        }
        else if(c==0x1b){                          /* ESC-Sequenz */
            char s1,s2; if(SC3(SYS_read,0,&s1,1)<=0||s1!='[') continue;
            if(SC3(SYS_read,0,&s2,1)<=0) continue;
            if(s2=='A'){ int ls=ln_start(g_ed,cur); if(ls>0){ int ps=ln_start(g_ed,ls-1), plen=(ls-1)-ps; cur=ps+(cc<plen?cc:plen); } }
            else if(s2=='B'){ int le=ln_end(g_ed,n,cur); if(le<n){ int ns=le+1, nlen=ln_end(g_ed,n,ns)-ns; cur=ns+(cc<nlen?cc:nlen); } }
            else if(s2=='C'){ if(cur<n) cur++; }
            else if(s2=='D'){ if(cur>0) cur--; }
            else if(s2=='H'){ cur=ln_start(g_ed,cur); }
            else if(s2=='F'){ cur=ln_end(g_ed,n,cur); }
            else if(s2>='1'&&s2<='9'){
                char tl; if(SC3(SYS_read,0,&tl,1)<=0) continue;   /* '~' schlucken */
                if(s2=='3'){ if(cur<n){ for(int i=cur;i<n-1;i++) g_ed[i]=g_ed[i+1]; n--; modified=1; } }  /* Entf */
                else if(s2=='1'||s2=='7'){ cur=ln_start(g_ed,cur); }
                else if(s2=='4'||s2=='8'){ cur=ln_end(g_ed,n,cur); }
                else if(s2=='5'){ for(int k=0;k<ROWS&&cur>0;k++){ int ls=ln_start(g_ed,cur); cur=ls>0?ln_start(g_ed,ls-1):0; } }  /* Bild auf */
                else if(s2=='6'){ for(int k=0;k<ROWS;k++){ int le=ln_end(g_ed,n,cur); if(le>=n){cur=n;break;} cur=le+1; } }       /* Bild ab */
            }
        }
        else if((unsigned char)c>=0x20 || c=='\t'){ /* druckbares Zeichen / Tab */
            if(n<ED_CAP){ for(int i=n;i>cur;i--) g_ed[i]=g_ed[i-1]; g_ed[cur]=c; n++; cur++; modified=1; }
        }
    }
    /* Rohmodus zuruecksetzen, Schirm freigeben */
    tf[3]=saved_l; t[23]=svmin; t[22]=svtime; SC3(SYS_ioctl,0,TCSETS,(long)t);
    put("\033[2J\033[H");
}

/* ---- run PFAD [ARGS...] : externes Programm starten (z.B. /micropython) ----
   nsh ist sonst eine reine Built-in-Shell ohne fork/exec. 'run' forkt per
   clone(SIGCHLD, stack=0) (COW-Kind, kehrt im Kind mit 0 zurueck), das Kind
   execve't das Programm, der Elternprozess wartet. Waehrend das Kind laeuft,
   liest nsh fd 0 NICHT (es haengt in wait4) -> das Programm bekommt die Konsole
   allein. Das Programm erbt stdin/stdout/stderr (Konsole hvc0). */
static void cmd_run(int ac, char**argv){
    if(ac<2){ put("run: Pfad fehlt (z.B. run /micropython)\n"); return; }
    char* cav[16]; int n=0;
    for(int i=1;i<ac && n<15;i++) cav[n++]=argv[i];   /* argv[1..] ans Programm */
    cav[n]=0;
    char* cev[1]; cev[0]=0;                           /* leeres environ */
    long pid=SC5(SYS_clone,17/*SIGCHLD*/,0,0,0,0);    /* fork-artig (COW) */
    if(pid==0){                                       /* Kind */
        SC3(SYS_execve,(long)cav[0],(long)cav,(long)cev);
        put("run: execve fehlgeschlagen: "); put(cav[0]); put("\n");
        SC1(SYS_exit_group,127);
    } else if(pid>0){                                 /* Eltern: auf Kind warten */
        int st=0; SC4(SYS_wait4,pid,(long)&st,0,0);
    } else {
        put("run: clone/fork fehlgeschlagen\n");
    }
}

/* Kommando ausfuehren (von Konsole UND telnetd genutzt). argv[0]=Befehl.
   Rueckgabe 1 = 'exit' (Sitzung beenden), sonst 0. Ausgabe geht ueber w() -
   auf der Konsole nach fd 1, im Netz-Modus (g_net) in den Socket-Puffer. */
static int exec_builtin(int ac, char**argv){
    char*c=argv[0];
    if(streq(c,"help"))                     put(HELP);
    else if(streq(c,"history")){ for(int i=0;i<g_hn;i++){ put("  "); putu((unsigned)(i+1)); put("  "); put(g_hist[i]); putc1('\n'); } }
    else if(streq(c,"whoami"))              put(LOGIN_USER"\n");
    else if(streq(c,"echo")){ for(int i=1;i<ac;i++){ put(argv[i]); if(i+1<ac) putc1(' '); } putc1('\n'); }
    else if(streq(c,"ls"))                  cmd_ls(ac>1?argv[1]:0);
    else if(streq(c,"cat")){ if(ac>1) for(int i=1;i<ac;i++) cmd_cat(argv[i]); else put("cat: DATEI fehlt\n"); }
    else if(streq(c,"mkdir")){ if(ac>1) for(int i=1;i<ac;i++) cmd_mkdir(argv[i]); else put("mkdir: VERZ fehlt\n"); }
    else if(streq(c,"rmdir")){ if(ac>1) for(int i=1;i<ac;i++) cmd_rmdir(argv[i]); else put("rmdir: VERZ fehlt\n"); }
    else if(streq(c,"rm")){ if(ac>1) for(int i=1;i<ac;i++) cmd_rm(argv[i]); else put("rm: DATEI fehlt\n"); }
    else if(streq(c,"mv")){ if(ac>2) cmd_mv(argv[1],argv[2]); else put("mv: ALT NEU fehlt\n"); }
    else if(streq(c,"cp")){ if(ac>2) cmd_cp(argv[1],argv[2]); else put("cp: QUELLE ZIEL fehlt\n"); }
    else if(streq(c,"touch")){ if(ac>1) for(int i=1;i<ac;i++) cmd_touch(argv[i]); else put("touch: DATEI fehlt\n"); }
    else if(streq(c,"nano")||streq(c,"edit")){ if(ac>1) cmd_nano(argv[1]); else put("nano: DATEI fehlt\n"); }
    else if(streq(c,"head")){
        int n=10,ai=1; if(ac>2&&streq(argv[1],"-n")){ n=atou(argv[2]); ai=3; }
        if(ac>ai) cmd_head(argv[ai],n); else put("head: DATEI fehlt\n"); }
    else if(streq(c,"wc")){ if(ac>1) cmd_wc(argv[1]); else put("wc: DATEI fehlt\n"); }
    else if(streq(c,"grep")){ if(ac>2) cmd_grep(argv[1],argv[2]); else put("grep: MUSTER DATEI fehlt\n"); }
    else if(streq(c,"hexdump")){ if(ac>1) cmd_hexdump(argv[1]); else put("hexdump: DATEI fehlt\n"); }
    else if(streq(c,"df"))                  cmd_df(ac>1?argv[1]:0);
    else if(streq(c,"date"))                cmd_date(ac>1?argv[1]:0);
    else if(streq(c,"hostname"))            cmd_hostname();
    else if(streq(c,"eth"))                 cmd_eth();
    else if(streq(c,"netup"))               cmd_netup(ac>1?argv[1]:0);
    else if(streq(c,"ifconfig"))            cmd_ifconfig();
    else if(streq(c,"ping")){ if(ac>1) cmd_ping(argv[1]); else put("ping: Ziel-IP fehlt\n"); }
    else if(streq(c,"httpd"))               cmd_httpd();
    else if(streq(c,"telnetd"))             cmd_telnetd();
    else if(streq(c,"sshd"))                cmd_sshd();
    else if(streq(c,"coproc"))              cmd_coproc(ac>1?argv[1]:0);
    else if(streq(c,"sha256"))              cmd_sha256(ac>1?argv[1]:"");
    else if(streq(c,"uname"))               cmd_uname();
    else if(streq(c,"free"))                cmd_sysinfo(0);
    else if(streq(c,"uptime"))              cmd_sysinfo(1);
    else if(streq(c,"ps"))                  cmd_ps();
    else if(streq(c,"pwd"))                 cmd_pwd();
    else if(streq(c,"cd"))                  cmd_cd(ac>1?argv[1]:0);
    else if(streq(c,"peek")){ if(ac>1) cmd_peek(argv[1], ac>2?atou(argv[2]):1); else put("peek: ADRESSE fehlt\n"); }
    else if(streq(c,"poke")){ if(ac>2) cmd_poke(argv[1],argv[2]); else put("poke: ADRESSE WERT fehlt\n"); }
    else if(streq(c,"periph"))              cmd_periph();
    else if(streq(c,"mount"))               cmd_mount();
    else if(streq(c,"umount"))              cmd_umount();
    else if(streq(c,"rx"))                  cmd_rx(ac>1?argv[1]:SD_MNT"/IMAGE");
    else if(streq(c,"run"))                 cmd_run(ac,argv);
    else if(streq(c,"sync"))                SC0(SYS_sync);
    else if(streq(c,"sleep"))               sleep_s(ac>1?atou(argv[1]):1);
    else if(streq(c,"clear"))               put("\033[2J\033[H");
    else if(streq(c,"reboot")){
        /* RESTART (0x01234567) -> Kernel setzt SBI-SRST reset_type=COLD_REBOOT(1);
           die Firmware startet dann neu und laedt IMAGE frisch von SD (Warm-Reboot
           -> uebernimmt ein per 'rx' neu deploytes Image ohne JTAG). */
        put("System startet neu ...\n");
        SC0(SYS_sync);
        SC4(SYS_reboot,(long)0xfee1deadUL,(long)672274793UL,(long)0x01234567UL,0);
    }
    else if(streq(c,"poweroff")){
        /* POWER_OFF (0x4321fedc) -> SBI-SRST reset_type=SHUTDOWN(0) -> Firmware haelt an. */
        put("System faehrt herunter ...\n");
        SC0(SYS_sync);
        SC4(SYS_reboot,(long)0xfee1deadUL,(long)672274793UL,(long)0x4321fedcUL,0);
    }
    else if(streq(c,"exit"))                return 1;
    else { put("nsh: "); put(c); put(": nicht gefunden (try 'help')\n"); }
    return 0;
}

/* Eine Shell-Sitzung: laeuft bis 'exit' (= Abmelden) getippt wird. */
static void shell_session(void){
    put("\n========================================\n");
    put("  NanoSipeed-Shell  (eigener RV32IMA-Kern)\n");
    put("  Linux laeuft im User-Mode. 'help' fuer Befehle.\n");
    put("  microSD unter "SD_MNT" (ls "SD_MNT", 'mount' falls leer).\n");
    put("========================================\n");

    char line[256]; char*argv[16];
    for(;;){
        long r=read_line_edit(line,sizeof line,"nanosipeed:/# ");
        if(r<0){ sleep_s(1); continue; }    /* EOF/Fehler: warten, nicht enden (PID 1!) */
        hist_add(line);                     /* vor split (split zerlegt in-place) */
        int ac=split(line,argv,16);
        if(ac==0) continue;

        /* Ausgabe-Umleitung "> DATEI": Token ">" abtrennen, Datei oeffnen und
           fd 1 (stdout) darauf biegen; nach dem Befehl wiederherstellen. */
        long rfd=-1, sfd=-1;
        for(int i=0;i<ac;i++){
            if(streq(argv[i],">")){
                const char*rf = (i+1<ac)?argv[i+1]:0;
                ac=i;                                      /* Argumente vor ">" */
                if(!rf){ put("nsh: > ohne Dateiname\n"); break; }
                rfd=SC4(SYS_openat,AT_FDCWD,rf,O_WRONLY|O_CREAT|O_TRUNC,MODE_644);
                if(rfd<0){ put("nsh: "); put(rf); put(": kann nicht schreiben\n"); rfd=-1; ac=-1; }
                else { sfd=SC1(SYS_dup,1); SC3(SYS_dup3,rfd,1,0); }  /* stdout -> Datei */
                break;
            }
        }
        if(ac<=0){ if(sfd>=0){SC3(SYS_dup3,sfd,1,0);SC1(SYS_close,sfd);} if(rfd>=0)SC1(SYS_close,rfd); continue; }

        int done = exec_builtin(ac, argv);

        /* Umleitung aufheben: stdout wiederherstellen. */
        if(sfd>=0){ SC3(SYS_dup3,sfd,1,0); SC1(SYS_close,sfd); }
        if(rfd>=0) SC1(SYS_close,rfd);

        if(done){ put("abgemeldet.\n"); return; }   /* 'exit' -> zurueck zum Login */
    }
}

/* Echter ELF-Entrypoint. Der Kernel springt mit gueltigem sp (argc/argv/envp auf
   dem Stack) hierher, initialisiert aber gp (Global-Pointer) NICHT. Ohne -nostdlib
   erledigte das sonst crt0. Der Linker relaxt Zugriffe auf kleine globale Variablen
   (.sdata/.sbss) zu gp-relativen Lade-/Speicherbefehlen (__global_pointer$); mit
   gp=0 zeigen die alle auf ~0xfffff860 -> SIGSEGV gleich beim Start. Daher hier als
   Erstes gp setzen. .option norelax ist Pflicht, sonst wuerde der Linker das
   `la gp, __global_pointer$` selbst gp-relativ (also zu Unsinn) relaxen. */
__asm__(
    ".section .text._start,\"ax\",@progbits\n"
    ".globl _start\n"
    ".type _start,@function\n"
    "_start:\n"
    ".option push\n"
    ".option norelax\n"
    "  lla gp, __global_pointer$\n"
    ".option pop\n"
    "  jal nsh_main\n"          /* kehrt nie zurueck */
    "1:\n"
    "  j 1b\n"
    ".size _start,.-_start\n"
);

void nsh_main(void){
    /* /proc mounten, damit cat /proc/cpuinfo etc. funktioniert (Fehler ignoriert). */
    SC5(SYS_mount,"proc","/proc","proc",0,0);
    /* devtmpfs auf /dev mounten: beim initramfs-Boot macht der Kernel das NICHT
       automatisch (CONFIG_DEVTMPFS_MOUNT wirkt nur ohne initramfs). Erst dadurch
       erscheinen die Geraeteknoten des SD-Treibers (/dev/nsd, /dev/nsd1). Die
       schon offenen stdio-fds (console) bleiben gueltig. */
    SC5(SYS_mount,"devtmpfs","/dev","devtmpfs",0,0);
    /* microSD automatisch unter /mnt einhaengen (falls Karte + Partition da). */
    mount_sd();

    for(;;){               /* PID 1: Login -> Shell -> (exit) -> Login ... endlos */
        login_gate();
        shell_session();
    }
}
