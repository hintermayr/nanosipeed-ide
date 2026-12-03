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
#define SYS_clock_nanosleep 115   /* rv32/6.6: time64 -> 64-bit timespec */
#define SYS_uname     160
#define SYS_reboot    142
#define SYS_sysinfo   179
#define SYS_exit_group 94
#define SYS_ioctl      29
#define SYS_sync       81
#define SYS_dup        23
#define SYS_dup3       24
#define SYS_mknodat    33
#define S_IFBLK        0x6000u

#define TCGETS   0x5401
#define TCSETS   0x5402
#define ECHO_BIT 0x00000008u      /* termios c_lflag: ECHO */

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
static int mem_seek(long fd, unsigned addr){           /* _llseek auf physische Adresse */
    unsigned res[2];
    return (int)SC5(SYS_llseek, fd, 0, addr, (long)res, 0); /* high=0, low=addr, SEEK_SET */
}
static void cmd_peek(const char*as, int n){            /* peek ADR [N]  -> N Woerter lesen */
    long fd=SC4(SYS_openat,AT_FDCWD,"/dev/mem",O_RDONLY,0);
    if(fd<0){ put("peek: /dev/mem nicht verfuegbar\n"); return; }
    unsigned addr=atoh(as); int i;
    for(i=0;i<n;i++){
        unsigned val=0;
        if(mem_seek(fd,addr)<0){ put("peek: seek-Fehler\n"); break; }
        if(SC3(SYS_read,fd,(long)&val,4)!=4){ put("peek: read-Fehler\n"); break; }
        puthex(addr); put(": "); puthex(val); putc1('\n');
        addr+=4;
    }
    SC1(SYS_close,fd);
}
static void cmd_poke(const char*as,const char*vs){     /* poke ADR WERT -> 32-bit schreiben */
    long fd=SC4(SYS_openat,AT_FDCWD,"/dev/mem",O_RDWR,0);
    if(fd<0){ put("poke: /dev/mem nicht verfuegbar\n"); return; }
    unsigned addr=atoh(as), val=atoh(vs);
    if(mem_seek(fd,addr)<0) put("poke: seek-Fehler\n");
    else if(SC3(SYS_write,fd,(long)&val,4)!=4) put("poke: write-Fehler\n");
    else { put("poke "); puthex(addr); put(" <- "); puthex(val); putc1('\n'); }
    SC1(SYS_close,fd);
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

static const char* HELP =
"NanoSipeed-Shell - eingebaute Befehle:\n"
"  help            diese Hilfe\n"
"  echo TEXT       Text ausgeben\n"
"  ls [PFAD]       Verzeichnis listen\n"
"  cat DATEI       Datei ausgeben  (z.B. cat /proc/cpuinfo)\n"
"  uname           Kernel/Architektur\n"
"  free            Speicher gesamt/frei\n"
"  uptime          Laufzeit seit Boot\n"
"  ps              laufende Prozesse (aus /proc)\n"
"  pwd             aktuelles Verzeichnis\n"
"  whoami          angemeldeter Benutzer\n"
"  history         bisher getippte Befehle (Pfeil hoch/runter blaettert)\n"
"  peek ADR [N]    N 32-bit-Woerter ab ADR lesen (/dev/mem)\n"
"  poke ADR WERT   32-bit-Wert nach ADR schreiben (/dev/mem)\n"
"  mount           microSD-Karte unter "SD_MNT" einhaengen (VFAT)\n"
"  umount          microSD-Karte wieder aushaengen\n"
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
#define ICANON_BIT 0x00000002u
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
        char*c=argv[0];

        if(streq(c,"help"))                     put(HELP);
        else if(streq(c,"history")){ for(int i=0;i<g_hn;i++){ put("  "); putu((unsigned)(i+1)); put("  "); put(g_hist[i]); putc1('\n'); } }
        else if(streq(c,"whoami"))              put(LOGIN_USER"\n");
        else if(streq(c,"echo")){ for(int i=1;i<ac;i++){ put(argv[i]); if(i+1<ac) putc1(' '); } putc1('\n'); }
        else if(streq(c,"ls"))                  cmd_ls(ac>1?argv[1]:0);
        else if(streq(c,"cat")){ if(ac>1) for(int i=1;i<ac;i++) cmd_cat(argv[i]); else put("cat: DATEI fehlt\n"); }
        else if(streq(c,"uname"))               cmd_uname();
        else if(streq(c,"free"))                cmd_sysinfo(0);
        else if(streq(c,"uptime"))              cmd_sysinfo(1);
        else if(streq(c,"ps"))                  cmd_ps();
        else if(streq(c,"pwd"))                 put("/\n");
        else if(streq(c,"peek")){ if(ac>1) cmd_peek(argv[1], ac>2?atou(argv[2]):1); else put("peek: ADRESSE fehlt\n"); }
        else if(streq(c,"poke")){ if(ac>2) cmd_poke(argv[1],argv[2]); else put("poke: ADRESSE WERT fehlt\n"); }
        else if(streq(c,"mount"))               cmd_mount();
        else if(streq(c,"umount"))              cmd_umount();
        else if(streq(c,"sync"))                SC0(SYS_sync);
        else if(streq(c,"sleep"))               sleep_s(ac>1?atou(argv[1]):1);
        else if(streq(c,"clear"))               put("\033[2J\033[H");
        else if(streq(c,"reboot")||streq(c,"poweroff")){
            put("System faehrt herunter ...\n");
            SC0(SYS_sync);                       /* SD-Schreibpuffer sichern */
            /* reboot(magic1, magic2, LINUX_REBOOT_CMD_POWER_OFF, 0) -> SBI SRST */
            SC4(SYS_reboot,(long)0xfee1deadUL,(long)672274793UL,(long)0x4321fedcUL,0);
            SC4(SYS_reboot,(long)0xfee1deadUL,(long)672274793UL,(long)0x01234567UL,0); /* sonst Restart */
        }
        else if(streq(c,"exit")){                /* -> zurueck zum Login */
            if(sfd>=0){ SC3(SYS_dup3,sfd,1,0); SC1(SYS_close,sfd); } if(rfd>=0) SC1(SYS_close,rfd);
            put("abgemeldet.\n"); return;
        }
        else { put("nsh: "); put(c); put(": nicht gefunden (try 'help')\n"); }

        /* Umleitung aufheben: stdout wiederherstellen. */
        if(sfd>=0){ SC3(SYS_dup3,sfd,1,0); SC1(SYS_close,sfd); }
        if(rfd>=0) SC1(SYS_close,rfd);
    }
}

void _start(void){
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
