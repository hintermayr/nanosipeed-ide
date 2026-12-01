/* nsh.c - "NanoSipeed Shell": eine winzige INTERAKTIVE Shell als /init,
   komplett ohne libc (freistehend, rohe Linux-RISC-V-Syscalls per ecall).
   Laeuft als PID 1 im User-Mode auf dem selbst gebauten RV32IMA+Sv32-Kern.

   Eingabe kommt ueber hvc0 (SBI-Legacy console_getchar, eid=2 -> unsere SBI liest
   UART-RX). Die Konsole steht im kanonischen Modus (ICANON+ECHO), d.h. der Kernel
   zeilen-puffert und echo't selbst - read(0,..) liefert eine ganze Zeile.

   Builtins: help, echo, ls, cat, uname, free, uptime, sleep, clear, reboot,
   poweroff, exit. Beim Start wird /proc gemountet -> `cat /proc/cpuinfo` zeigt
   den eigenen Kern. Syscall-Nummern = asm-generic unistd (RISC-V). */

/* ---- Syscall-Nummern (asm-generic / RISC-V) ---- */
#define SYS_mount      40
#define SYS_openat     56
#define SYS_close      57
#define SYS_getdents64 61
#define SYS_read       63
#define SYS_write      64
#define SYS_clock_nanosleep 115   /* rv32/6.6: time64 -> 64-bit timespec */
#define SYS_uname     160
#define SYS_reboot    142
#define SYS_sysinfo   179
#define SYS_exit_group 94

#define AT_FDCWD      (-100)
#define O_RDONLY      0
#define O_DIRECTORY   0x10000

static long sc(long n, long a, long b, long c, long d, long e){
    register long r7 __asm__("a7")=n;
    register long r0 __asm__("a0")=a;
    register long r1 __asm__("a1")=b;
    register long r2 __asm__("a2")=c;
    register long r3 __asm__("a3")=d;
    register long r4 __asm__("a4")=e;
    __asm__ volatile("ecall":"+r"(r0):"r"(r1),"r"(r2),"r"(r3),"r"(r4),"r"(r7):"memory");
    return r0;
}
#define SC0(n)              sc((n),0,0,0,0,0)
#define SC1(n,a)            sc((n),(long)(a),0,0,0,0)
#define SC2(n,a,b)          sc((n),(long)(a),(long)(b),0,0,0)
#define SC3(n,a,b,c)        sc((n),(long)(a),(long)(b),(long)(c),0,0)
#define SC4(n,a,b,c,d)      sc((n),(long)(a),(long)(b),(long)(c),(long)(d),0)
#define SC5(n,a,b,c,d,e)    sc((n),(long)(a),(long)(b),(long)(c),(long)(d),(long)(e))

/* ---- Mini-libc ---- */
static unsigned slen(const char*s){ unsigned n=0; while(s[n]) n++; return n; }
static void w(int fd,const char*s,unsigned n){ SC3(SYS_write,fd,s,n); }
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

static const char* HELP =
"NanoSipeed-Shell - eingebaute Befehle:\n"
"  help            diese Hilfe\n"
"  echo TEXT       Text ausgeben\n"
"  ls [PFAD]       Verzeichnis listen\n"
"  cat DATEI       Datei ausgeben  (z.B. cat /proc/cpuinfo)\n"
"  uname           Kernel/Architektur\n"
"  free            Speicher gesamt/frei\n"
"  uptime          Laufzeit seit Boot\n"
"  sleep N         N Sekunden warten\n"
"  clear           Bildschirm loeschen\n"
"  reboot|poweroff System herunterfahren (SBI)\n"
"  exit            Shell neu starten\n";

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

void _start(void){
    /* /proc mounten, damit cat /proc/cpuinfo etc. funktioniert (Fehler ignoriert). */
    SC5(SYS_mount,"proc","/proc","proc",0,0);

    put("\n");
    put("========================================\n");
    put("  NanoSipeed-Shell  (eigener RV32IMA-Kern)\n");
    put("  Linux laeuft im User-Mode. 'help' fuer Befehle.\n");
    put("========================================\n");

    char line[256]; char*argv[16];
    for(;;){
        put("nanosipeed:/# ");
        long r=SC3(SYS_read,0,line,sizeof(line)-1);
        if(r<=0){ sleep_s(1); continue; }   /* EOF/Fehler: warten, nicht enden (PID 1!) */
        line[r]=0;
        /* abschliessendes \n / \r entfernen */
        while(r>0&&(line[r-1]=='\n'||line[r-1]=='\r')) line[--r]=0;
        int ac=split(line,argv,16);
        if(ac==0) continue;
        char*c=argv[0];

        if(streq(c,"help"))                     put(HELP);
        else if(streq(c,"echo")){ for(int i=1;i<ac;i++){ put(argv[i]); if(i+1<ac) putc1(' '); } putc1('\n'); }
        else if(streq(c,"ls"))                  cmd_ls(ac>1?argv[1]:0);
        else if(streq(c,"cat")){ if(ac>1) for(int i=1;i<ac;i++) cmd_cat(argv[i]); else put("cat: DATEI fehlt\n"); }
        else if(streq(c,"uname"))               cmd_uname();
        else if(streq(c,"free"))                cmd_sysinfo(0);
        else if(streq(c,"uptime"))              cmd_sysinfo(1);
        else if(streq(c,"sleep"))               sleep_s(ac>1?atou(argv[1]):1);
        else if(streq(c,"clear"))               put("\033[2J\033[H");
        else if(streq(c,"reboot")||streq(c,"poweroff")){
            put("System faehrt herunter ...\n");
            /* reboot(magic1, magic2, LINUX_REBOOT_CMD_POWER_OFF, 0) -> SBI SRST */
            SC4(SYS_reboot,(long)0xfee1deadUL,(long)672274793UL,(long)0x4321fedcUL,0);
            SC4(SYS_reboot,(long)0xfee1deadUL,(long)672274793UL,(long)0x01234567UL,0); /* sonst Restart */
        }
        else if(streq(c,"exit"))                put("(init kann nicht enden - Shell laeuft weiter)\n");
        else { put("nsh: "); put(c); put(": nicht gefunden (try 'help')\n"); }
    }
}
