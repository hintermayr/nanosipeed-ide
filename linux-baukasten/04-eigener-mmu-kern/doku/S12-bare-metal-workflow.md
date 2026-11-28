# S12 – Eigene Bare-Metal-Firmware schreiben, bauen und testen

In [Kapitel 15](15-bare-metal.md) haben wir erklärt, *was* Bare-Metal bedeutet.
Jetzt machen wir es selbst: Du schreibst ein eigenes kleines C-Programm, das ohne
Betriebssystem direkt auf dem selbst gebauten RISC-V läuft, baust daraus eine
ladbare `firmware.hex` und prüfst sie in der Simulation. Alle Befehle und Adressen
in diesem Kapitel sind **echt** – sie stammen aus den Projektdateien (`periph_demo.c`,
`sd_demo.c`, `start_main.S`, `link_mmu.ld`, `sim_sd.sh`, `sim_periph.sh`), nicht aus
der Theorie. Ein einziges Stück ist frei erfunden, und das ist als **Lehrbeispiel**
klar gekennzeichnet.

Nach diesem Kapitel kannst du das Projekt-Muster auf eigene Firmware übertragen: Du
weißt, welche drei Dateien zusammenspielen, mit welchem Befehl du baust und wie die
Testbench deine Ausgabe prüft.

## S12.1 Die drei Dateien, die immer zusammenspielen

Jede Firmware im Projekt besteht aus genau drei Bausteinen – schau dir die echten
Beispiele an, und du findest dieses Muster überall wieder:

| Baustein        | Reale Datei            | Aufgabe                                   |
|-----------------|------------------------|-------------------------------------------|
| Startcode       | `start_main.S`         | Stack setzen, `.bss` nullen, `main` rufen |
| Dein C-Programm | z. B. `periph_demo.c`  | `main()` + I/O über MMIO-Register         |
| Linker-Skript   | `link_mmu.ld`          | legt fest, *wohin* im Speicher alles kommt|

Der Startcode und das Linker-Skript sind **wiederverwendbar** – du schreibst sie
nicht jedes Mal neu, sondern nimmst `start_main.S` und `link_mmu.ld` unverändert und
schreibst nur deine eigene `.c`-Datei. Genau so machen es `sd_demo.c` und
`periph_demo.c`: beide benutzen denselben Startcode und dasselbe Linker-Skript.

```mermaid
graph TD
  S["start_main.S<br/>(Startcode, einmal geschrieben)"] --> L["Linker"]
  C["deine_firmware.c<br/>(main + I/O)"] --> L
  LD["link_mmu.ld<br/>(Speicherlayout)"] --> L
  L --> E["firmware.elf"]
  E -->|objcopy| B["firmware.bin"]
  B -->|bin2hex.py| H["firmware.hex"]
  H -->|readmemh| SIM["Simulation / BRAM"]
```

## S12.2 Der Startcode: `start_main.S`

Nach dem Reset beginnt die CPU bei Adresse 0. Dort muss der allererste Code stehen –
und das ist bewusst winziger Assembler, kein C, denn C braucht einen funktionierenden
Stack, den es an dieser Stelle noch gar nicht gibt. Der reale Startcode im Projekt
ist genau 16 Zeilen lang:

```asm
    .section .text.init
    .global _start
_start:
    la   sp, _stack_top    # 1. Stackpointer setzen
    la   t0, _sbss         # 2. den BSS-Bereich (uninit. Globals) nullen
    la   t1, _ebss
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  call main              # 3. nach main() springen
3:  j    3b                # main kehrt nie zurück
```

Drei Aufgaben, mehr nicht: **Stack setzen**, **BSS nullen**, **`main` aufrufen**.
Das ist exakt die Minimalstruktur aus [Grundlagen G8](G8-startcode.md). Die Namen
`_stack_top`, `_sbss`, `_ebss` sind keine Zauberei – sie kommen aus dem Linker-Skript
(nächster Abschnitt), das genau diese Symbole definiert.

💡 **Warum `.bss` nullen?** Der Kommentar im echten `start_main.S` sagt es selbst:
die `firmware.hex` enthält nur die geladenen Abschnitte; uninitialisierte C-Globals
(`static int pass=0;` zählt hier nicht, aber `static int x;` schon) wären ohne das
Nullen Zufallswerte. Das Betriebssystem täte das sonst – bare-metal musst du es
selbst. Vergisst du es, hast du einen gemeinen, sporadischen Fehler.

Die Schleife von `_sbss` bis `_ebss` schreibt wortweise `zero` in jede Speicherstelle.
`bgeu t0, t1, 2f` springt heraus, sobald der Zeiger das Ende erreicht hat.

## S12.3 Das Linker-Skript: `link_mmu.ld`

Der Compiler erzeugt Code (`.text`), Konstanten (`.rodata`), initialisierte Globals
(`.data`) und den BSS-Bereich – aber *wohin* im Speicher kommt das? Das legt das
Linker-Skript fest. Der reale `link_mmu.ld` sieht so aus:

```
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 512K }
ENTRY(_start)
SECTIONS {
    . = 0x00000000;
    .text   : { *(.text.init) *(.text*) } > RAM
    .rodata : { *(.rodata*) *(.srodata*) } > RAM
    .data   : { *(.data*) *(.sdata*) } > RAM
    .bss (NOLOAD) : {
        . = ALIGN(4); _sbss = .;
        *(.bss*) *(.sbss*) *(COMMON)
        . = ALIGN(4); _ebss = .;
    } > RAM
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
```

Das Wichtigste Zeile für Zeile:
- `*(.text.init)` steht **zuerst** – das ist die Section aus `start_main.S`, damit
  `_start` garantiert bei Adresse 0 landet, wo die CPU nach dem Reset hinspringt.
- `_sbss` und `_ebss` markieren Anfang und Ende des BSS-Bereichs – genau die Symbole,
  die der Startcode zum Nullen benutzt.
- `_stack_top = ORIGIN(RAM) + LENGTH(RAM)` setzt den Stackpointer ans **obere Ende**
  des RAM; der Stack wächst von dort nach unten.

⚠️ **Falle (real).** Die `LENGTH` muss zur **tatsächlichen** Speichergröße passen.
Der MMU-Test braucht 512 KiB (Platz für 4-KB-ausgerichtete Seitentabellen, siehe
Kommentar im Skript) – deshalb `link_mmu.ld`. Für ein kleines BRAM-Board gibt es ein
eigenes Linker-Skript mit kleinerer `LENGTH`. Setzt du `LENGTH` größer als der echte
Speicher, landet `_stack_top` im Nichts und die Firmware stürzt beim ersten
Funktionsaufruf ab.

## S12.4 Ein-/Ausgabe ohne Betriebssystem: direkt auf die Register

Ohne `printf` schreibst du Zeichen, indem du direkt in das UART-Senderegister
schreibst. Die Adressen stehen in der Speicherkarte des SoC und sind in **jeder**
Projekt-Firmware dieselben (`periph_demo.c`, `sd_demo.c`, `board_boot.c`, …):

```c
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
```

- **`UART_TX` (0x02000008)** – hierher geschriebene Bytes gehen auf die serielle
  Leitung hinaus.
- **`UART_STAT` (0x0200000C)** – Bit 0 ist das Busy-Bit: 1 = Sender noch beschäftigt.

Daraus baut das Projekt drei kleine Hilfsfunktionen. Das ist der `pc()`/`ps()`-
Baukasten, den du in jeder Demo wiederfindest (hier wörtlich aus `periph_demo.c`):

```c
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; ps("0x"); for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xF; pc(d<10?'0'+d:'A'+d-10);} }
```

- **`pc` (put char)** – wartet, bis der Sender frei ist (`while(UART_STAT&1u){}`),
  dann schreibt es ein Byte. Das Busy-Warten ist der Grund, warum `UART_STAT`
  `volatile` sein **muss** (dazu gleich mehr).
- **`ps` (put string)** – gibt eine nullterminierte Zeichenkette Zeichen für Zeichen aus.
- **`ph` (put hex)** – gibt einen 32-Bit-Wert als `0x`-Hexzahl aus (von oben nach
  unten in 4-Bit-Nibbles).

Für Dezimalausgabe gibt es die Variante `pd()` aus `web_demo.c`:

```c
static void pd(unsigned v){ char b[10]; int n=0; if(!v){pc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }
```

Sie sammelt die Ziffern rückwärts (Rest `% 10`), teilt dann durch 10 und gibt sie
wieder vorwärts aus. `%` und `/` nutzen die **M-Extension** des Kerns – mehr dazu in
der Fallen-Liste.

💡 **Warum `volatile`?** Das sagt dem Compiler: „Diese Speicherstelle kann sich
außerhalb deines Codes ändern – optimiere Zugriffe darauf nicht weg." Ohne
`volatile` sieht der Compiler in `while(UART_STAT&1u){}` eine Schleife, deren
Bedingung sich scheinbar nie ändert, und darf sie zu einer Endlosschleife
„wegoptimieren" oder den Test ganz entfernen. Bei Hardware-Registern ist `volatile`
Pflicht – das ist die Kernaussage von [Grundlagen G10](G10-mmio-volatile.md).

## S12.5 Das Ende: Sentinel und Endlosschleife

`main()` darf nie zurückkehren – nach `main` gibt es im Startcode nur `3: j 3b`, eine
Endlosschleife. Deine eigene `main` endet deshalb selbst mit `for(;;){}`. Davor
setzen die Projekt-Programme ein **Sentinel-Zeichen**, an dem die Testbench erkennt:
„fertig". In `periph_demo.c` ist das:

```c
    ps("$");   /* Sentinel */
    for(;;){}
```

Das `$` (ASCII 0x24) ist das vereinbarte Stopp-Zeichen. Die Testbench beendet die
Simulation, sobald sie es auf der UART sieht (siehe S12.7). Ohne Sentinel läuft die
Simulation bis zum Timeout.

## S12.6 Der Build: von C zur `firmware.hex`

Aus deinen drei Dateien wird in drei Schritten eine ladbare Firmware. Die Befehle
sind **wörtlich** aus `sim_sd.sh` / `sim_periph.sh` übernommen (nur der Dateiname der
`.c`-Datei ist ausgetauscht):

```bash
# Toolchain-Pfad wie in den Skripten
TC="$HOME/oss-cad-suite/bin"; MK="../01-minikernel"

# 1. kompilieren + linken (bare-metal)
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S deine_firmware.c -o fw.elf

# 2. in rohes Binärformat
"$TC/riscv-none-elf-objcopy" -O binary fw.elf fw.bin

# 3. in Hex-Worte für $readmemh
python3 -I "$MK/bin2hex.py" fw.bin firmware.hex
```

Die Compiler-Flags, Stück für Stück – jedes hat seinen Grund:

| Flag                       | Bedeutung                                                      |
|----------------------------|---------------------------------------------------------------|
| `-march=rv32ima_zicsr`     | Befehlssatz: RV32I + **M** (Mul/Div) + **A** (Atomics) + CSRs  |
| `-mabi=ilp32`              | 32-Bit-ABI ohne Hardware-Floats                               |
| `-O1`                      | leichte Optimierung (so im Projekt gewählt)                   |
| `-ffreestanding`           | keine Annahmen über eine Standardumgebung                     |
| `-nostdlib`                | keine Standardbibliothek dazulinken                           |
| `-nostartfiles`            | keinen fremden Startcode – wir bringen `start_main.S` selbst  |
| `-Wl,-T,link_mmu.ld`       | unser Linker-Skript an den Linker durchreichen                |

`-nostdlib` und `-nostartfiles` zusammen bedeuten: **du** bist für alles
verantwortlich, was sonst die libc und die Laufzeitumgebung liefern – genau deshalb
brauchst du `start_main.S`. `objcopy -O binary` wirft die ELF-Metadaten weg und lässt
nur die rohen Bytes übrig. `bin2hex.py` (liegt im Minikernel-Verzeichnis
`../01-minikernel/`) macht daraus die Hex-Worte, die `$readmemh` lesen kann.

💡 **`python3 -I`** – das `-I` (isolated) startet Python ohne das aktuelle
Verzeichnis im Suchpfad und ohne Benutzer-Umgebung. So wird garantiert das echte
`bin2hex.py` benutzt und kein zufällig gleichnamiges Skript daneben.

## S12.7 Testen in der Simulation

Jetzt prüfen wir die Firmware auf dem simulierten Kern – ganz im Geiste von
[S9](S9-eigene-firmware-testen.md): nicht aufs Board flashen, sondern erst in der
Simulation Gewissheit holen. Die Testbench lädt deine `firmware.hex` ins simulierte
RAM und macht die UART sichtbar. So steht es real in `tb_sd.v`:

```verilog
reg [31:0] ram[0:131071]; initial $readmemh("firmware.hex", ram);
...
if (mem_wdata[7:0]==8'h24) done=1; else $write("%c", mem_wdata[7:0]);
...
if (done) $finish;
initial begin #50000000; $display("TIMEOUT"); $finish; end
```

Das ist der ganze Mechanismus:
1. `$readmemh("firmware.hex", ram)` lädt deine Firmware ins Speichermodell.
2. Jedes Byte, das die Firmware nach `UART_TX` schreibt, druckt die Testbench mit
   `$write("%c", ...)` auf die Konsole – so siehst du deine `ps()`-Ausgaben.
3. Kommt das Byte `0x24` (das `$`-Sentinel), setzt sie `done=1` und `$finish` beendet
   die Simulation sauber.
4. Ein Timeout nach `#50000000` fängt den Fall ab, dass die Firmware hängt und nie
   das Sentinel sendet.

Gestartet wird das Ganze mit einem kleinen Skript wie `sim_periph.sh`, das Bauen und
Simulieren zusammenfasst (hier verkürzt):

```bash
"$TC/iverilog" -g2012 -o tb.vvp tb_periph.v rv32ima_mmu_core.v ...
"$TC/vvp" tb.vvp
```

Programme, die sich selbst prüfen (wie `periph_demo.c`), vergleichen jedes Ergebnis
intern und geben am Ende `PASS n/n` aus – dieselbe Logik wie in [S3](S3-kern-simulieren.md).
Die Hilfsfunktion dafür ist überall gleich:

```c
static int pass=0,total=0;
static void chk(const char*n,int ok){ total++; if(ok){pass++; ps("  [ok] ");} else ps("  [FAIL] "); ps(n); pc('\n'); }
```

```mermaid
graph LR
  C["deine_firmware.c<br/>bearbeiten"] -->|gcc + objcopy + bin2hex| H["firmware.hex"]
  H -->|iverilog + vvp<br/>$readmemh| SIM["Simulation"]
  SIM --> O{"UART-Ausgabe<br/>PASS n/n?"}
  O -->|FAIL / TIMEOUT| C
  O -->|PASS + Sentinel $| OK["fertig → S9 / aufs Board"]
```

## S12.8 ⚠️ Reale Fallen

Diese Stolpersteine kosten Anfänger die meiste Zeit – sie sind alle real und
verweisen auf die passenden Grundlagen-Kapitel:

- **Kein `printf`, kein `malloc`.** Mit `-nostdlib` gibt es keine libc. Rufst du
  `printf` auf, bricht schon das Linken ab (undefined reference). Es gibt nur deine
  eigenen `pc`/`ps`/`ph`/`pd`. Kein `malloc` heißt: feste Puffer, keine dynamische
  Speicherverwaltung.
- **Division/Modulo brauchen die M-Extension.** `pd()` nutzt `v % 10u` und `v /= 10u`.
  Das funktioniert, weil der Kern mit `_m`(ima) gebaut ist. Auf einem **reinen RV32I**
  (ohne M) gibt es keine Hardware-Division – der Compiler würde Hilfsroutinen
  (`__divsi3`, `__udivsi3`) erwarten, die mit `-nostdlib` fehlen → undefined
  reference. Siehe [G2](G2-befehlssatz.md) und die Division-Diskussion in
  [K12](K12-...md). Entweder M-Extension (so wie hier mit `rv32ima`) oder
  Zehnerpotenzen von Hand ausmultiplizieren.
- **`.bss` nicht genullt.** Vergisst du `start_main.S` (oder verbiegst `_sbss`/`_ebss`
  im Linker-Skript), enthalten uninitialisierte Globals Müll. Fehler, die nur
  „manchmal" auftreten, haben oft hier ihre Ursache.
- **`volatile` vergessen.** Schreibst du `#define UART_STAT (*(unsigned*)0x0200000C)`
  ohne `volatile`, darf der Compiler das Busy-Warten wegoptimieren. Die Firmware
  „funktioniert" vielleicht mit `-O0` und hängt mit `-O1` – ein klassischer, zäh zu
  findender Fehler. [G10](G10-mmio-volatile.md).
- **Falsche `LENGTH` im Linker-Skript.** Siehe S12.3 – muss zur echten Speichergröße
  passen, sonst zeigt `_stack_top` ins Leere.
- **Sentinel vergessen.** Ohne das `$` am Ende läuft die Simulation bis zum Timeout
  und meldet `TIMEOUT` statt deiner Ausgabe.

## S12.9 Lehrbeispiel: „LED blinken + Zähler über UART"

> **📝 Lehrbeispiel (selbst erdacht, nicht Teil des Projekt-Codes).**
> Das folgende Programm ist **nur zum Lernen** geschrieben und liegt nicht als Datei
> im Repo. Es kombiniert aber nur reale Bausteine: das GPIO-Register `0x02000000`
> (6 LEDs, Maske `0x3F`) stammt aus `board_boot.c`, die UART-Helfer aus den Demos. So
> sähe deine eigene erste Firmware aus, wenn du dem Projekt-Stil folgst.

Ziel: ein Lauflicht auf den 6 LEDs und bei jedem Schritt eine Zählerausgabe über die
UART.

```c
/* blink_demo.c – LEHRBEISPIEL: Lauflicht auf 6 LEDs + Zähler über UART.
   Baut nur auf realen Projekt-Bausteinen auf (GPIO aus board_boot.c,
   UART-Helfer aus periph_demo.c). Einstieg main(). */
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
#define GPIO_OUT  (*(volatile unsigned*)0x02000000u)   /* 6 LEDs, Maske 0x3F */

static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void pd(unsigned v){ char b[10]; int n=0; if(!v){pc('0');return;}
                            while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }

void main(void){
    ps("\n== Lauflicht-Lehrbeispiel ==\n");
    unsigned i = 0;
    for (;;){
        GPIO_OUT = i & 0x3Fu;            /* nur 6 LEDs -> Maske 0x3F */
        ps("Schritt "); pd(i); pc('\n'); /* Zaehler ueber UART */
        i++;
        if (i == 10u){                   /* nach 10 Schritten: Sentinel + Stop */
            ps("$");                     /* Testbench-Sentinel (0x24) */
            for(;;){}
        }
        for (volatile unsigned d=0; d<200000u; d++){}  /* grobe Verzoegerung */
    }
}
```

Was hier passiert, Baustein für Baustein:
- **`GPIO_OUT = i & 0x3Fu;`** – schreibt die unteren 6 Bits des Zählers auf die LEDs.
  Die Maske `0x3F` ist dieselbe wie in `board_boot.c` (`GPIO_OUT = ticks & 0x3Fu;`).
- **`ps("Schritt "); pd(i); pc('\n');`** – gibt den Zählerstand über die UART aus;
  in der Simulation erscheint er auf der Konsole, am Board im seriellen Terminal.
- **`for (volatile unsigned d=0; ...)`** – eine grobe Warteschleife, damit das
  Lauflicht am echten Board sichtbar langsam läuft. `volatile` ist hier wichtig,
  sonst optimiert der Compiler die leere Schleife komplett weg.
- **Der Abbruch bei `i == 10`** mit Sentinel `$` ist der Trick, damit dieses
  Lehrbeispiel in der Testbench sauber mit `$finish` endet statt bis zum Timeout zu
  laufen. Am echten Board würdest du diesen Abbruch weglassen und das Lauflicht
  endlos laufen lassen.

Bauen würdest du es genau wie in S12.6, nur mit `blink_demo.c` statt `deine_firmware.c`:

```bash
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S blink_demo.c -o blink.elf
"$TC/riscv-none-elf-objcopy" -O binary blink.elf blink.bin
python3 -I "$MK/bin2hex.py" blink.bin firmware.hex
```

In der Simulation siehst du dann „Schritt 0", „Schritt 1", … bis „Schritt 9" und das
abschließende `$`. Erst wenn das stimmt, lohnt sich der Weg aufs Board.

## S12.10 Zusammenfassung

- Eine Firmware = **drei Dateien**: Startcode (`start_main.S`), dein C-Programm, das
  Linker-Skript (`link_mmu.ld`). Startcode und Linker-Skript übernimmst du
  unverändert aus dem Projekt und schreibst nur deine `.c`-Datei neu.
- Der **Startcode** setzt den Stack (`_stack_top`), nullt `.bss` (`_sbss`…`_ebss`) und
  ruft `main` – genau die Minimalstruktur aus [G8](G8-startcode.md).
- **I/O** geht über direkte, `volatile`-Zugriffe auf MMIO-Register: `UART_TX`
  (0x02000008), `UART_STAT` (0x0200000C). Die Helfer heißen im Projekt `pc`, `ps`,
  `ph`, `pd`.
- **Bauen** in drei Schritten: `riscv-none-elf-gcc … -nostdlib -nostartfiles
  -Wl,-T,link_mmu.ld`, dann `objcopy -O binary`, dann `bin2hex.py → firmware.hex`.
- **Testen** in der Simulation: Die Testbench lädt `firmware.hex` per `$readmemh`,
  druckt die UART-Bytes und beendet beim Sentinel `$` (0x24) – im Geist von
  [S9](S9-eigene-firmware-testen.md).
- **Fallen:** kein `printf`/`malloc`, keine Division ohne M-Extension, `.bss` nullen,
  `volatile` nicht vergessen, Linker-`LENGTH` richtig wählen, Sentinel setzen.

Damit hast du den vollständigen Weg vom leeren Editor bis zur getesteten Firmware –
und kannst das Muster der Projekt-Demos auf eigene Programme übertragen.

---

*Siehe auch: [Kapitel 15 – Bare-Metal-Programmierung des Kerns](15-bare-metal.md),
[G8 – Der Startcode](G8-startcode.md), [G10 – MMIO und `volatile`](G10-mmio-volatile.md),
[S9 – Eigene Firmware testen](S9-eigene-firmware-testen.md).*
