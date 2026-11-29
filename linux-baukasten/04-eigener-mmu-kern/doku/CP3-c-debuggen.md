# CP3 — Debuggen hardwarenah: ohne Debugger zur Ursache

Dies ist der **dritte** Teil der C-Anleitung. [CP1](CP1-c-hardwarenah-grundlagen.md) war
die Sprache, [CP2](CP2-c-compilieren-toolchain.md) das Bauen — jetzt kommt die Frage,
die am meisten Zeit kostet: **Es läuft nicht. Warum?**

Hardwarenahes Debuggen ist anders als auf dem PC. Es gibt keinen Debugger, der bequem
anhält (`gdb` ist am eigenen SoC meist nicht verfügbar — siehe CP3.8), keine
Fehlermeldung mit Zeilennummer, oft nur **eine einzige UART-Leitung** als Fenster nach
innen. Trotzdem lassen sich selbst subtile Fehler präzise lokalisieren — mit den
richtigen Techniken. Alle Beispiele hier sind **echt**: Die Trap-Diagnose und der
PC-Sampler stammen aus `boot_sd.c`, mit dem der Kernel-Hang des Projekts
auf wenige Millisekunden genau eingegrenzt wurde.

## CP3.1 Die goldene Regel: Simulation zuerst

Der wichtigste Debug-Grundsatz des ganzen Projekts: **Fehler fängt man in der
Simulation, nicht am Board.** [Kapitel 4.2](04-toolchain.md) sagt es deutlich — praktisch
das gesamte Projekt wurde in Simulation entwickelt und erst danach aufs Board gebracht.

Der Grund ist der Unterschied in **Sichtbarkeit** und **Geschwindigkeit**:

| | **Simulation** (`iverilog`/`vvp`) | **Board** (Tang Nano 20K) |
|---|---|---|
| Sichtbarkeit | **jedes Signal, jeder Takt**, mit `$display` | nur die UART-Leitung |
| neuer Versuch | Sekunden | Build + Flash = Minute(n) |
| Zustand anhalten | jederzeit | nein |
| reproduzierbar | exakt | von Timing/SD/… abhängig |

Deshalb lautet die Reihenfolge immer: **erst in der Testbench grün, dann aufs Board.**
Die Testbench lädt deine `firmware.hex` per `$readmemh`, druckt die UART-Bytes und
beendet beim Sentinel `$` (0x24):

```bash
"$TC/iverilog" -g2012 -o tb.vvp tb_sd.v rv32ima_mmu_core.v clint.v ...
"$TC/vvp" tb.vvp
```

(Der vollständige Testbench-Mechanismus mit `$readmemh`/`$write`/`$finish` steht in
[S12.7](S12-bare-metal-workflow.md); das „PASS n/n"-Prinzip in
[Kapitel 4.3](04-toolchain.md).) Erscheint in der Simulation `PASS 6/6`, lohnt sich der
Weg aufs Board — vorher nicht.

## CP3.2 printf-Debugging über die UART

Bare-metal gibt es **kein `printf`** (keine libc, CP1.11). Das Werkzeug, mit dem man
dennoch „in" das laufende Programm schaut, baut man selbst: ein paar Zeilen, die ein
Byte ins UART-Senderegister legen. Dieser `pc`/`ps`/`ph`-Baukasten steckt in **jeder**
Projekt-Firmware:

```c
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)   /* Bit0 = tx_busy */

static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }  /* put char */
static void ps(const char*s){ while(*s) pc(*s++); }                        /* put string */
static void ph(unsigned v){ int i; ps("0x");                               /* put hex */
    for(i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xF; pc(d<10?'0'+d:'A'+d-10); } }
```

Damit „druckt" man Zwischenwerte — die bare-metal-Form von `printf`:

```c
ps("Starte\r\n");
unsigned x = sektor[0];
ps("sektor0="); ph(x); pc('\n');     /* Wert sichtbar machen        */
if (x != erwartet) ps("!! MISMATCH\n");
```

🔧 **Die Streupunkt-Technik.** Kommt die Firmware gar nicht an, wo du denkst, streust du
**Marker** ein — jeder Abschnitt gibt beim Betreten ein Zeichen aus:

```c
void main(void){
    pc('A');  init_uart();
    pc('B');  sd_init();       /* bleibt es nach 'A' stumm? -> sd_init hängt */
    pc('C');  lese_sektor(0);
    pc('D');  ps("fertig\n");
}
```

Siehst du `AB`, aber nie `C`, hängt es **in** `sd_init`. Das grenzt den Fehler ohne
Debugger auf eine Funktion ein — die direkteste Methode am Board.

💡 **UART-Sättigung beachten.** Jedes Byte über 115200 Baud dauert ~87 µs. Druckst du in
einer schnellen Schleife bei *jedem* Durchlauf, blockiert das Busy-Warten (CP1.3) die
CPU und verfälscht das Timing. `boot_sd.c` löst das elegant: Der PC-Sampler druckt pro
Tick nur **einen Punkt** (`.`) und die volle Zeile nur alle 1024 Samples (CP3.6).

## CP3.3 Disassembly lesen: was hat der Compiler wirklich gebaut?

Oft liegt der Fehler zwischen deinem C und dem erzeugten Maschinencode — der Compiler hat
etwas „wegoptimiert", das du brauchtest (fehlendes `volatile`!), oder einen
Hilfsroutinen-Aufruf eingefügt (libgcc-Falle, [CP2.7](CP2-c-compilieren-toolchain.md)).
Der Blick darauf ist **`objdump -d`**:

```bash
"$TC/riscv-none-elf-objdump" -d app.elf      # Disassembly aller Funktionen
"$TC/riscv-none-elf-objdump" -d app.elf | less  # oder seitenweise
```

So sieht das für die Sende-Routine aus (gekürzt). Links die Adresse, dann das rohe
32-Bit-Wort, dann der RISC-V-Befehl:

```text
00000100 <pc>:
 100: 0200c7b7   lui   a5,0x200             # Adresse 0x0200000C aufbauen ...
 104: 00c7a783   lw    a5,12(a5)            # UART_STAT LESEN (dank volatile!)
 108: 0017f793   andi  a5,a5,1              # & 1u  (tx_busy prüfen)
 10c: fe079ce3   bnez  a5,104 <pc+0x4>      # busy? -> zurück zum LESEN, nicht nur prüfen
 110: ...        sw    ...                  # UART_TX = c
```

**Was du hier prüfst:**

- **Ist `volatile` wirksam?** Entscheidend ist, dass das `lw` (Laden des Registers) *in
  der Schleife* steht (Adresse `104`, das `bnez` springt dorthin zurück). Ohne
  `volatile` stünde das `lw` **vor** der Schleife und `bnez` prüfte ewig denselben
  geladenen Wert → Endlosschleife. Das Disassembly ist der **Beweis**, ob `volatile`
  gegriffen hat.
- **Taucht ein `call __udivsi3` auf?** Dann hast du die M-Extension vergessen (CP2.7).
- **Wo liegt `_start`?** `objdump` zeigt die Adressen — `_start` muss bei `0x0` stehen
  (sonst stimmt das Linker-Skript nicht, CP2.6).

🔧 **C neben Assembler.** Mit `-S` (Quelltext-Mischung) wird es noch lesbarer — dafür mit
Debug-Infos bauen:

```bash
"$TC/riscv-none-elf-gcc" -g … app.c -o app.elf
"$TC/riscv-none-elf-objdump" -dS app.elf    # C-Zeilen ÜBER den zugehörigen Befehlen
```

## CP3.4 Der Fehlerkatalog: die typischen bare-metal-Bugs

Fünf Fehler machen den Großteil der verlorenen Stunden aus. Sie alle wurden in CP1/CP2
hergeleitet — hier gebündelt als Diagnose-Tabelle:

| Symptom | wahrscheinliche Ursache | Prüfen / Beheben |
|---------|-------------------------|------------------|
| Firmware „funktioniert mit -O0, hängt mit -O1" | **`volatile` vergessen** am MMIO-Register (CP1.3) | `objdump -d`: steht das `lw` in der Warteschleife? |
| Fehler nur am **Board**, nie in der Sim; „manchmal" | **`.bss` nicht genullt** (CP1.10) — in Sim ist BRAM oft 0 | Startcode `start_main.S` wirklich gelinkt? `_sbss`/`_ebss` im Map? |
| Erster Funktionsaufruf stürzt sofort ab | **falsches Linker-Skript** → `_stack_top` ins Nichts (CP2.6) | Map-Datei: liegt `_stack_top` im echten RAM? `LENGTH` korrekt? |
| Nur Nullen/Müll gelesen, schiefe Werte | **falsche MMIO-Adresse** oder **Alignment-Fault** (CP1.8) | Adresse gegen [B-Speicherkarte](B-speicherkarte.md); Zugriff durch 4 teilbar? |
| `undefined reference to __udivsi3` beim Linken | **M-Extension fehlt** im `-march` (CP2.7) | `-march=rv32ima_zicsr` setzen |
| CPU springt in den Trap-Handler / bleibt stumm | Exception (Page-/Access-Fault, illegaler Befehl) | **`mcause`/`mepc` drucken** (CP3.5) |

Die ersten fünf sind **statisch** zu finden (Disassembly, Map, `-march`). Der letzte —
eine Laufzeit-Exception — braucht die nächste Technik.

## CP3.5 Trap- und Fault-Diagnose: `mcause`/`mepc`/`mtval` drucken

Wenn die CPU auf einen Fehler läuft (illegaler Befehl, Zugriff auf eine ungültige
Adresse, Page-Fault unter der MMU), löst sie eine **Exception** aus und springt zum
**Trap-Vektor** (`mtvec`). Normalerweise bleibt die Firmware dann einfach stumm hängen.
Der Trick: Man richtet einen eigenen Trap-Handler ein, der die **drei Diagnose-CSRs**
ausliest und über die UART druckt:

| CSR      | Inhalt nach einer Exception                              |
|----------|----------------------------------------------------------|
| `mcause` | **warum**: Code der Ursache (z. B. 12 = Instruction Page-Fault, 2 = illegaler Befehl) |
| `mepc`   | **wo**: die Adresse des Befehls, der die Exception auslöste |
| `mtval`  | **womit**: die betroffene Adresse / der betroffene Befehlswert |

Genau das macht die Diagnose in `boot_sd.c` (gekürzt auf den Kern):

```c
volatile int fault_n = 0;

void mdiag(void){
    unsigned c, e, t;
    __asm__ volatile("csrr %0,mcause":"=r"(c));   /* WARUM */
    __asm__ volatile("csrr %0,mepc"  :"=r"(e));   /* WO    */
    __asm__ volatile("csrr %0,mtval" :"=r"(t));   /* WOMIT */
    fault_n++;
    unsigned s; __asm__ volatile("csrr %0,satp":"=r"(s));
    ps("\r\n[M-TRAP #"); pd(fault_n);
    ps("] mcause="); ph(c);
    ps(" mepc=");     ph(e);
    ps(" mtval=");    ph(t);
    ps(" satp=");     ph(s);
    /* ... bei Page-Fault zusätzlich die Seitentabelle ausgeben ... */
}
```

Auf der Konsole erscheint dann z. B.:

```text
[M-TRAP #1] mcause=0x0000000C mepc=0x80000098 mtval=0x80000098 satp=0x80080000
```

Das ist **präzise Diagnose ohne Debugger**: `mcause=0xC` (=12) ist ein
Instruction-Page-Fault, `mepc=0x80000098` sagt den genauen Befehl, `mtval` die Adresse,
die nicht übersetzt werden konnte. So wurde im Projekt der Relocation-Fault des
Kernel-Head auf **eine Instruktion genau** lokalisiert. Die Liste aller `mcause`-Codes
steht in [Kapitel 10 – Privilegien, CSR, Traps](10-privilegien-csr-traps.md).

> **Den Trap-Handler einrichten.** Man zeigt `mtvec` auf die eigene Routine und lässt
> alle Exceptions in M-Mode fangen. In `board_boot.c` sieht das Grundmuster so aus
> (dort für den Timer-IRQ, CP3.6):
> ```c
> #define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))
> CSRW(mtvec, (unsigned)&mein_handler);
> ```

## CP3.6 Der PC-Sampler-Trick: wo läuft der Kernel gerade?

Die mächtigste Technik des Projekts löst ein Problem, das sonst unlösbar scheint: **Ein
großes Programm (z. B. der Linux-Kernel) „hängt" irgendwo — aber wo?** Es gibt keinen
Breakpoint, der Code läuft in einem anderen Privilegmodus, und einfach `printf`
einzustreuen geht nicht (man hat die Quelle nicht, oder jeder Druck verfälscht das
Timing).

Die Idee: Ein **Maschinen-Timer-Interrupt** feuert periodisch und unterbricht das
laufende Programm. In der Interrupt-Routine liest man **`mepc`** — das ist die Adresse,
an der das unterbrochene Programm *gerade* war. Druckt man diese Adresse, bekommt man ein
**Stichproben-Profil** des Program-Counters, ohne den Code selbst anzufassen. Genau das
ist der PC-Sampler aus `boot_sd.c`:

```c
volatile unsigned sample_n = 0;

/* PC-Sampler: bei jedem M-Timer-Tick den unterbrochenen mepc drucken + neu armen. */
void m_timer(void){
    unsigned e, s;
    __asm__ volatile("csrr %0,mepc":"=r"(e));   /* WO lief das Programm beim Tick? */
    __asm__ volatile("csrr %0,satp":"=r"(s));
    sample_n++;
    if ((sample_n & 0x3FFu) == 0u) {            /* nur alle 1024 Ticks die volle Zeile */
        ps("\r\n["); ph(sample_n); pc(':'); ph(e); pc(s?'p':'b'); ps("]");
    } else {
        pc('.');                                /* sonst nur ein Heartbeat-Punkt       */
    }
    MTIMECMP_L = MTIME_L + INC;                 /* Timer neu scharfschalten            */
}
```

Die **Auswertung** der gedruckten `mepc`-Werte ist der eigentliche Trick (so steht es im
Kommentar der echten Datei):

- **fortschreitende PCs** → das Programm **arbeitet** (es kommt voran).
- **immer dieselbe Adresse** → eine **Endlosschleife** — und das ist *genau* die
  Hang-Stelle.
- **gar keine Samples** (nur Stille) → das Programm kommt nicht einmal bis zum
  Fetch-Schritt → ein echter „Wedge" (die CPU selbst steckt fest).

Zusätzlich verrät der **Heartbeat** (der `.`-Strom): Läuft er über die ganze Aufnahme
weiter, feuert der Timer, also läuft die CPU. Stoppt er, ist es ein echter Stillstand.
So wurde der Kernel-Hang des Projekts auf **~3 ms nach der Relocation** eingegrenzt — und
dabei gleich entlarvt, dass ein früherer „Stopp" nur **UART-Sättigung** war (zu viel
gedruckt, CP3.2), kein echter Hang.

```mermaid
flowchart TB
    T["M-Timer feuert periodisch"]
    H["ISR liest mepc — Adresse des unterbrochenen Codes"]
    P["mepc drucken bzw. Heartbeat-Punkt"]
    A["mepc-Folge auswerten"]
    T --> H
    H --> P
    P --> A
    A --> R1["fortschreitend — Programm arbeitet"]
    A --> R2["immer gleich — HIER ist der Hang"]
    A --> R3["keine Samples — echter Wedge"]
```

## CP3.7 Abgleich gegen eine Referenz: differenzielles Debuggen

Manche Fehler sieht man erst, wenn man das Ergebnis mit einem **bekannten Korrekt**
vergleicht. Zwei Strategien, beide im Projekt gelebt ([Kapitel 4.3](04-toolchain.md)):

- **Differenziell gegen einen Referenzkern.** Unser Kern **und** ein erprobter
  Referenzprozessor (PicoRV32) führen dasselbe Programm aus; ihre UART-Ausgaben müssen
  **Byte für Byte** gleich sein. Weicht ab Byte N etwas ab, ist der Befehl, der Byte N
  erzeugt, die Fehlerquelle. So wurden die M- und A-Extension-Bausteine (M1, M2)
  verifiziert.
- **Selbstprüfend gegen das bekannte Modell.** Das Testprogramm kennt die erwarteten
  Werte selbst und zählt Treffer:

```c
static int pass=0, total=0;
static void chk(const char*n,int ok){
    total++;
    if(ok){ pass++; ps("  [ok] "); } else ps("  [FAIL] ");
    ps(n); pc('\n');
}
/* ... am Ende: */
ps("PASS "); pd(pass); pc('/'); pd(total);   /* "PASS 6/6" = alles grün */
```

Steht am Ende `PASS 6/6`, stimmen alle Prüfungen. Steht `PASS 5/6` mit `[FAIL]`, weißt du
**genau, welcher** Fall klemmt — das ist differenzielles Debuggen im Kleinen. Jedes
Baustein-Kapitel in Teil II nennt solche Zahlen.

## CP3.8 Und `gdb`? — Kurz erwähnt

Auf einem fertigen Board mit JTAG-Debug-Unterstützung könnte man `gdb` mit einem
Remote-Stub verbinden und echte Breakpoints setzen. **In diesem Projekt geht das meist
nicht**, und zwar aus gutem Grund:

- Der SoC ist **selbst gebaut** und hat keine eingebaute Debug-Logik (kein Debug-Modul
  nach RISC-V-Debug-Spec).
- Die JTAG-Leitung (`ttyUSB0`) dient **openFPGALoader** zum Flashen, nicht einem
  Debugger.
- Für die Simulation ist ein Wellenform-Viewer (`$dumpvars` → `.vcd` → GTKWave) ohnehin
  mächtiger als `gdb`, weil man **jedes Hardware-Signal** sieht, nicht nur
  C-Variablen.

Praktisch ersetzt die Kombination aus **Simulation + UART-Druck + `objdump` +
mcause/mepc + PC-Sampler** den Debugger vollständig — und ist dem Hang eines
Betriebssystem-Kernels sogar überlegen, weil sie über Privilegmodus-Grenzen hinweg
funktioniert. Wer dennoch einen `.vcd`-Trace aus der Simulation will:

```verilog
initial begin $dumpfile("trace.vcd"); $dumpvars(0, tb); end
```

```bash
"$TC/gtkwave" trace.vcd   # jedes Signal Takt für Takt ansehen
```

## CP3.9 Zusammenfassung

- **Simulation zuerst** (`iverilog`/`vvp`): jedes Signal sichtbar, Sekunden pro Versuch.
  Erst wenn die Testbench `PASS n/n` zeigt, lohnt sich das Board.
- **printf-Debugging selbst gebaut**: `pc`/`ps`/`ph` über `UART_TX`/`UART_STAT`.
  Streupunkt-Marker (`pc('A')`, `pc('B')`…) grenzen den Hang auf eine Funktion ein. Auf
  UART-Sättigung achten.
- **`objdump -d`** zeigt den erzeugten Maschinencode — der Beweis, ob `volatile` griff
  (`lw` in der Schleife) und ob ein libgcc-Aufruf (`__udivsi3`) eingeschlichen ist.
- **Fehlerkatalog**: `volatile` vergessen (hängt mit -O1), `.bss` nicht genullt (nur am
  Board), falsches Linker-Skript (Stack ins Nichts), falsche MMIO-Adresse/Alignment,
  M-Extension fehlt (`__udivsi3`), Exception (mcause drucken).
- **Trap-Diagnose**: eigener Handler druckt `mcause` (warum), `mepc` (wo), `mtval`
  (womit) — so wurde der Fault auf eine Instruktion genau lokalisiert.
- **PC-Sampler**: M-Timer-IRQ liest periodisch `mepc`; fortschreitende PCs = arbeitet,
  gleiche PC = Hang-Stelle, keine Samples = Wedge. Heartbeat-Punkt entlarvt
  UART-Sättigung.
- **Differenziell** gegen einen Referenzkern (PicoRV32, Byte für Byte) oder
  **selbstprüfend** (`PASS n/n`) abgleichen.
- **`gdb`** am eigenen SoC meist nicht verfügbar — die obige Kombination ersetzt ihn;
  für Hardware-Signale ist ein `.vcd`-Trace mächtiger.

Die Firmware ist gebaut und geprüft. Der letzte Schritt bringt sie aufs echte Silizium:
**[CP4 — Übertragung zum Zielsystem](CP4-c-uebertragung-zielsystem.md).**

---

*Siehe auch: [Kapitel 4 – Die Toolchain](04-toolchain.md),
[S12 – Bare-Metal-Workflow](S12-bare-metal-workflow.md),
[Kapitel 10 – Privilegien, CSR, Traps](10-privilegien-csr-traps.md),
[C – Fehlerkatalog](C-fehlerkatalog.md).*
