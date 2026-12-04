# Kapitel 23 – Eine eigene Shell: mit dem selbst gebauten Kern reden

[Kapitel 22](22-linux-boot-geschafft.md) endete mit `Run /init as init process` –
der Kernel übergab an unser `/init` im User-Mode. Doch dieses erste `/init` war
nur ein **Lebenszeichen**: eine Schleife, die alle paar Sekunden einen Punkt
druckte („der Userland-Herzschlag schlägt"). Das beweist, dass User-Mode läuft –
aber *reden* kann man damit nicht.

Dieses Kapitel schließt die Lücke: Wir ersetzen das Heartbeat-`/init` durch eine
**echte, interaktive Shell**, die auf getippte Befehle antwortet. Am Ende steht
ein Prompt auf der seriellen Konsole, an dem man `cat /proc/cpuinfo` eintippt –
und der **selbst gebaute RV32IMA-Kern beschreibt sich durch Linux hindurch
selbst**.

```
nanosipeed:/# cat /proc/cpuinfo
isa  : rv32ima_zicntr_zicsr_zifencei_zihpm
mmu  : sv32
```

---

## 23.1 Warum eine eigene Shell – und keine BusyBox?

Der naheliegende Weg wäre BusyBox. Aber das Projekt hat eine Regel, die sich durch
alle Bände zieht: **jede Zeile, die zählt, ist selbst geschrieben und verstanden**
– von der Logikzelle bis zum Betriebssystem. Eine fremde, mehrere hundert KB große
Binary als Krönung würde diesen roten Faden brechen. Außerdem:

* **8 MB RAM.** Nach dem Boot sind ~2,7 MB frei (siehe `free` unten). Eine
  geschrumpfte, aber vollständige BusyBox plus ihre Bibliotheken ist hier knapp.
* **Verständnis.** Eine Shell *ist* nur eine Schleife aus „Zeile lesen → zerlegen
  → Syscall". Das in ~180 Zeilen selbst zu bauen zeigt genau, **was eine Shell
  wirklich tut** – ohne Magie.

Ergebnis: `nsh.c` – die **NanoSipeed-Shell**. Freistehend (`-ffreestanding
-nostdlib -static`), **ohne libc**, nur rohe RISC-V-Linux-Syscalls per `ecall`.
Das fertige `/init` ist **unter 4 KB** groß.

---

## 23.2 Der Syscall-Mechanismus: eine Shell ohne libc

Ohne libc gibt es kein `read()`, `write()`, `open()`. Es gibt nur den
**`ecall`-Befehl**: Syscall-Nummer nach `a7`, Argumente nach `a0`–`a5`, Ergebnis
zurück in `a0`. Genau das kapselt eine einzige Funktion:

```c
static long sc(long n, long a, long b, long c, long d, long e){
    register long r7 __asm__("a7")=n;          /* Syscall-Nummer   */
    register long r0 __asm__("a0")=a;           /* a0..a4 = Args    */
    register long r1 __asm__("a1")=b;
    register long r2 __asm__("a2")=c;
    register long r3 __asm__("a3")=d;
    register long r4 __asm__("a4")=e;
    __asm__ volatile("ecall":"+r"(r0)
        :"r"(r1),"r"(r2),"r"(r3),"r"(r4),"r"(r7):"memory");
    return r0;                                   /* Rückgabe in a0   */
}
```

Darauf sitzt eine **Mini-libc** von wenigen Zeilen: `slen` (strlen), `w`
(write-Wrapper), `put` (puts), `streq` (strcmp), `putu` (Dezimalausgabe ohne
`printf`), `atou`. Mehr braucht eine Shell nicht.

Die Syscall-Nummern sind die der **asm-generic-ABI** (RISC-V erbt sie):

| Syscall | Nr. | Wofür in der Shell |
|---------|-----|--------------------|
| `read`  | 63  | Eingabezeile lesen |
| `write` | 64  | Ausgabe            |
| `openat`| 56  | `cat` öffnet Dateien |
| `getdents64` | 61 | `ls` liest Verzeichnisse |
| `mount` | 40  | `/proc` einhängen  |
| `uname` | 160 | `uname`            |
| `sysinfo` | 179 | `free`, `uptime`  |
| `clock_nanosleep` | 115 | `sleep` |
| `reboot` | 142 | `reboot`/`poweroff` |

---

## 23.3 Die Hauptschleife – das Herz jeder Shell

`_start` (der Einsprungpunkt ohne `main`/crt0) mountet zuerst `/proc`, druckt das
Banner und läuft dann ewig in der klassischen **REPL**:

```c
void _start(void){
    SC5(SYS_mount,"proc","/proc","proc",0,0);   /* /proc fuer cpuinfo & Co. */
    /* ... Banner ... */
    char line[256]; char *argv[16];
    for(;;){
        put("nanosipeed:/# ");                  /* Prompt               */
        long r = SC3(SYS_read,0,line,sizeof(line)-1);  /* Zeile lesen   */
        if(r<=0){ sleep_s(1); continue; }        /* EOF: NICHT enden!    */
        line[r]=0;
        while(r>0 && (line[r-1]=='\n'||line[r-1]=='\r')) line[--r]=0;
        int ac = split(line,argv,16);            /* in Tokens zerlegen   */
        if(ac==0) continue;
        /* ... Builtins per streq(argv[0], ...) dispatchen ... */
    }
}
```

Zwei Details sind hier **überlebenswichtig**, weil die Shell **PID 1** ist:

> **PID 1 darf niemals enden.** Stirbt der Prozess mit PID 1, paniced der Kernel
> sofort (`Attempted to kill init!`). Darum fängt die Schleife `read`-Fehler/EOF
> ab (`continue` statt Abbruch), und `exit` meldet nur „geht nicht", statt wirklich
> zu beenden.

> **Die Konsole steht im kanonischen Modus.** Der Kernel (Treiber `hvc0`)
> zeilen-puffert die Eingabe und **echo't selbst** – deshalb muss die Shell
> getippte Zeichen nicht zurückschreiben, und `read` liefert praktischerweise
> immer eine **ganze Zeile**.

---

## 23.4 Ein subtiler Fallstrick: `sleep` auf einem 32-bit-System mit 64-bit-Zeit

Der erste `sleep`-Versuch nutzte `nanosleep` (Syscall 101) mit einer
`timespec`-Struktur aus zwei `long` (je 32 bit). Ergebnis am Board: `sleep 5`
kehrte **sofort oder nie** zurück – unbrauchbar.

**Befund.** Linux 6.6 auf rv32 ist ein **time64**-System: Zeitstempel sind
**64-bit**, auch auf 32-bit-Hardware (sonst Jahr-2038-Problem). Der alte
`nanosleep(101)` erwartet die *alte* 32-bit-`timespec` und ist auf rv32/time64
gar nicht sauber verdrahtet. Die Struktur passte nicht – der Kernel las Müll als
Sekundenzahl.

**Fix.** `clock_nanosleep` (Syscall **115**) mit einer **64-bit**-`timespec`:

```c
static void sleep_s(int s){
    long long ts[2] = { s, 0 };          /* {tv_sec, tv_nsec} jeweils 64-bit */
    SC4(SYS_clock_nanosleep, 0, 0, ts, 0);  /* CLOCK_REALTIME, kein Flag      */
}
```

Danach wartet `sleep 5` exakt fünf Sekunden. **Lektion:** Auf 32-bit-Linux neueren
Datums immer die **`*time64`-tauglichen** Syscalls nehmen – `long long` statt
`long` für Zeiten.

---

## 23.5 `ls` von Hand: `getdents64` zu Fuß parsen

`ls` gibt es nicht als fertigen Syscall – man liest **rohe Verzeichniseinträge**
mit `getdents64` und zerlegt den Byte-Puffer selbst. Jeder Eintrag ist eine
`struct linux_dirent64` **variabler Länge**:

```
Offset 0 : d_ino    (8 Byte)   Inode
Offset 8 : d_off    (8 Byte)   Cursor
Offset 16: d_reclen (2 Byte)   LÄNGE dieses Eintrags  <- zum nächsten springen
Offset 18: d_type   (1 Byte)   Dateityp
Offset 19: d_name   (...)      Name, NUL-terminiert
```

Man hangelt sich mit `d_reclen` von Eintrag zu Eintrag:

```c
while((r = SC3(SYS_getdents64, fd, buf, sizeof buf)) > 0){
    long off = 0;
    while(off < r){
        unsigned short reclen = *(unsigned short*)(buf+off+16);
        const char *name = buf+off+19;
        if(!streq(name,".") && !streq(name,"..")){ put(name); put("  "); }
        off += reclen;                 /* nächster Eintrag           */
    }
}
```

Das ist genau das, was die echte `ls`-Binary tut – nur ohne Flags und Spalten.

---

## 23.6 Am Board verifiziert

Da nur das `/init` im Kernel-Image steckt (Bitstream und SBI-Firmware bleiben
unverändert – die Eingabe läuft über das bereits vorhandene SBI-`console_getchar`),
genügte es, **nur das neue `Image`** auf die SD-Karte zu kopieren. Nach dem
Power-Cycle, ~137 s Boot, erschien:

```
[  137.360077] Run /init as init process
========================================
  NanoSipeed-Shell  (eigener RV32IMA-Kern)
  Linux laeuft im User-Mode. 'help' fuer Befehle.
========================================
nanosipeed:/#
```

Und die Befehle antworten – hier die echte Sitzung von der seriellen Konsole:

```
nanosipeed:/# uname
Linux (none) 6.6.52 riscv32
nanosipeed:/# uptime
Laufzeit: 347 s
nanosipeed:/# free
RAM gesamt: 2788 KiB   frei: 508 KiB
nanosipeed:/# ls /
dev  proc  sys  init
nanosipeed:/# cat /proc/cpuinfo
processor	: 0
hart		: 0
isa		: rv32ima_zicntr_zicsr_zifencei_zihpm
mmu		: sv32
mvendorid	: 0x0
marchid		: 0x0
mimpid		: 0x0
nanosipeed:/# echo Hallo vom eigenen Kern
Hallo vom eigenen Kern
nanosipeed:/# quatsch
nsh: quatsch: nicht gefunden (try 'help')
```

Jede Zeile ist ein kleiner Beweis:

* `uname` → der **eigene** Kernel meldet die **selbst gebaute** Architektur
  (`riscv32`).
* `free` → die 8-MB-Grenze aus [Kapitel 18](18-linux-anforderungen.md) ist real:
  **2788 KiB gesamt**, der Rest ist Kernel.
* `cat /proc/cpuinfo` → der Kern liest über die **eigene Sv32-MMU** eine
  `seq_file` aus dem Kernel und beschreibt **sich selbst**: `rv32ima`, `mmu sv32`.
* Fehlerfälle werden sauber abgefangen, der Prompt kehrt immer zurück.

---

## 23.7 Der eine ehrliche Befund: der UART-RX-Flaschenhals

Beim Test fiel ein Verhalten auf, das zur Ehrlichkeit dieses Projekts gehört.
Sendet man eine **lange Zeile in einem Rutsch** (Copy-Paste), kommt sie verstümmelt
an – Zeichen und sogar Zeilenumbrüche fehlen:

```
nanosipeed:/# cat /proc/cpuinfecho Hallo vom e      <- 'o' + Newline verschluckt,
nsh: /proc/cpuinfecho: kann nicht geoeffnet werden     zwei Zeilen verschmolzen
```

**Befund.** Das ist **kein Shell-Bug** – der Fehler sitzt eine Ebene tiefer. Der
Kernel liest die Eingabe per **SBI-`console_getchar`**: *ein `ecall`/M-Trap pro
Byte*. Auf dem langsamen, TLB-losen Core (jeder Zugriff = voller Sv32-Walk) dauert
das Abholen eines Bytes länger, als bei 115200 Baud das nächste eintrifft. Kommen
viele Bytes **auf einmal**, läuft der **RX-FIFO über**, und Bytes gehen verloren.
Kurze Zeilen passen in den FIFO; lange nicht.

**Warum es beim Tippen trotzdem funktioniert.** Ein Mensch tippt **ein Zeichen pro
~100 ms** – langsamer, als der Core abholt. Darum lief die ganze Sitzung oben
sauber: zeichenweise Eingabe überläuft nie. Nur das maschinelle Einfügen ist zu
schnell. (Beim skript-gesteuerten Testen sendet man darum pro Zeichen ~50 ms
Pause.)

**Der saubere Fix** läge in der Hardware: ein **größerer RX-FIFO** (oder
RTS/CTS-Flow-Control) im UART-Core, damit auch Bursts gepuffert werden, bis der
Kern sie abholt. Das ist der natürliche nächste Hardware-Schritt – ebenso wie der
**TLB**, der die eigentliche Ursache (langsamer Core) an der Wurzel entschärfen
würde (siehe [Kapitel 22.7](22-linux-boot-geschafft.md) und
[Kapitel 21.7](21-debugging-ausblick.md)).

---

## 23.8 Was man mitnimmt

* **Eine Shell ist entzaubert.** Prompt → `read` → `split` → Syscall → wiederhole.
  In ~180 Zeilen ohne libc steht ein benutzbares Userland – man versteht danach
  *genau*, was `bash` im Kern tut.
* **PID 1 ist speziell.** Es darf nie enden, sonst paniced der Kernel. Das prägt
  die Fehlerbehandlung der Hauptschleife.
* **Moderne 32-bit-Systeme sind time64.** Zeit-Syscalls brauchen 64-bit-Strukturen
  – ein Fallstrick, der nur auf echter Hardware auffällt.
* **Kenne den Pfad deiner Eingabe.** Der RX-Flaschenhals war unsichtbar, bis eine
  lange Zeile ihn auslöste – und er saß nicht in der Shell, sondern im
  Byte-für-Byte-SBI-Konsolenpfad auf einem Core ohne Cache/TLB.

Damit ist der Kreis geschlossen: von der Logikzelle über CPU, MMU und SBI bis zu
einem **Linux-Prompt, an dem man mit dem selbst gebauten Computer wirklich redet**.

---

*Zurück zum [Inhaltsverzeichnis](00-index.md) · zurück zu
[Kapitel 22](22-linux-boot-geschafft.md).*
