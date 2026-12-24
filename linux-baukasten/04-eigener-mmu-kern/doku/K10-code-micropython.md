# K10 – MicroPython auf dem eigenen RISC-V (Code-Durchgang)

Dieser Code-Durchgang zeigt die **echten Quelltexte** unseres MicroPython-Ports –
jede Datei, jede Hardware-Anbindung, der Loader und der komplette Build-Ablauf.
Während [S6](S6-micropython.md) den „Selbermachen"-Überblick gibt (bauen,
aufspielen, loslegen), gehen wir hier **tiefer**: wie MicroPythons stdin/stdout auf
unseren UART trifft, wie `firmware.bin` ins SDRAM kommt und wie aus dem
MicroPython-Repo plus unserem Port eine einzige Binärdatei wird. Am Ende steht ein
**ehrlicher Debug-Punkt**: am Board läuft der REPL, aber noch nicht zuverlässig.

## K10.1 Was MicroPython ist – und warum bare-metal

MicroPython ist eine schlanke, in C geschriebene Python-3-Implementierung für
Mikrocontroller. Statt der vielen Megabyte von CPython passt der ganze Interpreter
in einige hundert KB: Lexer, Compiler nach Bytecode, VM und Garbage Collector –
mehr braucht Python im Kern nicht. Normalerweise läuft so eine Umgebung **über
einem Betriebssystem** (das OS liefert `malloc`, Dateien, Terminal). Wir haben
bewusst **kein OS** darunter: unser Port ist **bare-metal** – MicroPython ist das
einzige Programm auf dem Prozessor, spricht direkt die UART-Register an und
verwaltet seinen Heap selbst in einem statischen Array im SDRAM.

💡 **Warum ein eigener Port?** Weil wir unseren eigenen SoC gebaut haben
([Kapitel 7](07-rv32i-kern.md) ff.). Es gibt keinen fertigen Port für „unseren"
RISC-V mit „unserem" UART. Ein Port ist genau die dünne Schicht, die sagt: *so
sieht die Hardware aus, so gibt man ein Zeichen aus, so holt man eins herein, hier
liegt der Speicher*. Den Rest – Parser, Compiler, VM – erbt man unverändert vom
MicroPython-Baum.

```mermaid
graph TD
    subgraph Unveraendert["vom MicroPython-Repo (unveraendert)"]
        LEX[Lexer] --> COMP[Compiler -> Bytecode]
        COMP --> VM[VM / Runtime]
        VM --> GC[Garbage Collector]
    end
    subgraph Port["unser Port (python/port/)"]
        IO[uart_core.c: stdin/stdout]
        START[start.S: Startcode]
        LD[link_mp.ld: SDRAM-Layout]
        CFG[mpconfigport.h: Konfiguration]
        MAIN[main.c: REPL + Heap]
    end
    VM --> IO
    IO --> HW[(unser UART-SoC)]
    MAIN --> VM
```

## K10.2 Der Port im Überblick

Der Port liegt im Projekt unter `python/port/` und ist vom MicroPython-`minimal`-
Port abgeleitet. Er besteht aus wenigen, kleinen Dateien – jede mit genau einer
Aufgabe:

| Datei | Rolle |
|-------|-------|
| `uart_core.c` | stdin/stdout von MicroPython auf unseren UART |
| `start.S` | RISC-V-Startcode: Stack setzen, `.bss` nullen, `main()` |
| `link_mp.ld` | Linker-Skript: alles ins SDRAM ab `0x80000000` |
| `mpconfigport.h` | minimale Konfiguration, 2-MB-Heap, kein Float |
| `main.c` | Einstieg: Heap/VM init, Banner, REPL-Schleife, GC-Stubs |
| `mphalport.h` | HAL-Stubs (`ticks_ms`, Interrupt-Zeichen) |
| `qstrdefsport.h` | leer – keine port-eigenen QSTRs nötig |
| `Makefile` | welche Quellen gebaut werden, Flags, `firmware.bin` |

Alles zusammen sind das **unter 200 Zeilen** eigener Code. Der Rest kommt aus dem
`shared/`-Verzeichnis von MicroPython (REPL, Readline, Mini-libc) und dem VM-Kern.
Gehen wir die eigenen Dateien der Reihe nach durch.

## K10.3 `uart_core.c` – Python redet durch unseren UART

Das ist das Herzstück der Hardware-Anbindung. MicroPython ruft für **jede**
Ausgabe `mp_hal_stdout_tx_strn()` und für **jede** Eingabe `mp_hal_stdin_rx_chr()`.
Diese beiden Funktionen müssen wir liefern – und sie sprechen direkt unsere
UART-Register an:

```c
#define UART_TX   (*(volatile unsigned int *)0x02000008u)
#define UART_STAT (*(volatile unsigned int *)0x0200000Cu)
#define UART_RX   (*(volatile unsigned int *)0x02000014u)
```

Drei memory-mapped Register unseres SoC: `UART_TX` sendet ein Byte, `UART_STAT` ist
das Statuswort (Bit 0 = TX noch beschäftigt, Bit 1 = ein RX-Byte wartet), `UART_RX`
liefert das empfangene Byte. Das `volatile` ist entscheidend: es verbietet dem
Compiler, die Zugriffe wegzuoptimieren – jeder muss wirklich zum Register gehen.

```c
int mp_hal_stdin_rx_chr(void) {
    while (!(UART_STAT & 2u)) { }        // warten bis RX-Byte da
    return (int)(UART_RX & 0xFFu);
}
```

**Ein Zeichen empfangen**, blockierend: Wir pollen `UART_STAT` auf Bit 1 (`& 2u`).
Solange kein Byte da ist, drehen wir in der Leerschleife. Kommt eins, lesen wir die
unteren acht Bit aus `UART_RX`. Kein Interrupt, kein Puffer – reines Polling.

```c
mp_uint_t mp_hal_stdout_tx_strn(const char *str, mp_uint_t len) {
    mp_uint_t n = len;
    while (n--) {
        while (UART_STAT & 1u) { }       // warten bis TX frei
        UART_TX = (unsigned char)*str++;
    }
    return len;
}
```

**Eine Zeichenkette senden**: Für jedes Byte warten wir zuerst, bis der Sender frei
ist (Bit 0 von `UART_STAT` fällt auf 0), und schreiben dann das Byte nach
`UART_TX`. Rückgabe ist die Zahl gesendeter Zeichen.

💡 **Das ist die gesamte Treiberschicht** – zwei Funktionen, gut 15 Zeilen. Alles,
was Python ausgibt (Banner, `>>>`-Prompt, jedes `print()`), läuft durch
`mp_hal_stdout_tx_strn`; alles, was du tippst, durch `mp_hal_stdin_rx_chr`. Die
Readline- und REPL-Schicht im `shared/`-Baum ruft nur noch diese beiden auf und
weiß nichts von unserer Hardware.

⚠️ **Kein FIFO.** Es gibt keinerlei Pufferung. Zwischen zwei Aufrufen von
`mp_hal_stdin_rx_chr` ankommende Zeichen fallen weg, weil der Hardware-Empfänger
nur ein Byte hält. Das ist die FIFO-Falle aus [S6](S6-micropython.md) – und hängt
mit dem Debug-Punkt in K10.10 zusammen.

## K10.4 `start.S` – der erste Befehl nach dem Sprung

Der Loader lädt `firmware.bin` an `0x80000000` und springt dorthin. Der allererste
Code, der dann läuft, ist `_start` aus `start.S` – noch bevor C überhaupt möglich
ist, weil es ohne Stack keinen C-Code geben kann:

```asm
    .section .text.init
    .global _start
_start:
    la   sp, _estack           /* Stackpointer ans obere SDRAM-Ende */
    la   t0, _sbss             /* .bss nullen */
    la   t1, _ebss
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  li   a0, 0
    li   a1, 0
    call main                  /* MicroPython starten */
3:  j    3b                    /* main kehrt nicht zurück */
```

Drei Schritte, in dieser Reihenfolge nötig:

1. **Stackpointer setzen** (`la sp, _estack`) – das Symbol `_estack` kommt aus dem
   Linker-Skript und zeigt ganz ans obere SDRAM-Ende (8 MB). Ab jetzt sind
   Funktionsaufrufe und lokale Variablen möglich.
2. **`.bss` nullen** – die Schleife `1:` läuft von `_sbss` bis `_ebss` und schreibt
   überall 0 hinein. Das ist wichtig, denn in `.bss` liegen alle uninitialisierten
   globalen Variablen **einschließlich des 2-MB-Python-Heap-Arrays** (siehe K10.6).
   C verlangt, dass die mit 0 starten; eine ROM-Firmware bringt den Nullbereich
   nicht mit, also nullen wir ihn selbst.
3. **`main()` rufen** – `a0`/`a1` (argc/argv) auf 0, dann `call main`. Kehrt `main`
   wider Erwarten zurück, fängt die Endlosschleife `3:` den Prozessor ab.

📐 Das ist dasselbe Muster wie beim Mini-Kernel-Startcode: ohne Stack und ohne
genullte `.bss` kann kein einziger C-Befehl zuverlässig laufen. `start.S` baut
genau diese Grundvoraussetzungen auf.

## K10.5 `link_mp.ld` – alles ins SDRAM

Das Linker-Skript bestimmt, wo im Adressraum jeder Abschnitt landet. Bei uns:
komplett ins 8-MB-SDRAM ab `0x80000000`.

```ld
MEMORY { RAM (rwx) : ORIGIN = 0x80000000, LENGTH = 8M }
ENTRY(_start)
SECTIONS {
    . = 0x80000000;
    .text   : { *(.text.init) *(.text*) } > RAM
    .rodata : { *(.rodata*) *(.srodata*) } > RAM
    .data   : { *(.data*) *(.sdata*) } > RAM
    .bss (NOLOAD) : {
        . = ALIGN(4); _sbss = .;
        *(.bss*) *(.sbss*) *(COMMON)
        . = ALIGN(4); _ebss = .;
    } > RAM
    _estack = ORIGIN(RAM) + LENGTH(RAM);   /* Stack ganz oben (8 MB) */
}
```

Wichtige Punkte:

- **Ein einziger Speicherbereich** `RAM` von `0x80000000`, 8 MB lang, `rwx`
  (lesen/schreiben/ausführen). Unser SoC führt Code direkt aus dem SDRAM aus – es
  gibt kein getrenntes Flash/ROM für den Interpreter.
- **`.text.init` zuerst** – damit `_start` ganz am Anfang (`0x80000000`) liegt,
  genau dort, wohin der Loader springt.
- **`.bss (NOLOAD)`** belegt keinen Platz in der Datei. Deshalb muss `start.S` ihn
  zur Laufzeit nullen. Die Symbole `_sbss`/`_ebss` markieren Anfang und Ende – exakt
  die, die `start.S` in K10.4 benutzt.
- **`_estack`** liegt am oberen Ende (`ORIGIN + LENGTH` = `0x80800000`). Der Stack
  wächst von dort nach unten, der Code/Heap von unten nach oben – sie treffen sich
  in der Mitte der 8 MB.

## K10.6 `mpconfigport.h` – das minimale Python

Diese Header-Datei schaltet die MicroPython-Features ein oder aus. Wir fahren
bewusst sparsam – nur was ein echter REPL braucht:

```c
#define MICROPY_CONFIG_ROM_LEVEL          (MICROPY_CONFIG_ROM_LEVEL_MINIMUM)
#define MICROPY_ENABLE_COMPILER           (1)
#define MICROPY_ENABLE_GC                 (1)
#define MICROPY_HELPER_REPL               (1)
#define MICROPY_ENABLE_EXTERNAL_IMPORT    (0)
#define MICROPY_MODULE_FROZEN_MPY         (0)   // kein mpy-cross nötig
```

Wir starten vom `ROM_LEVEL_MINIMUM` und schalten gezielt vier Dinge dazu:
**Compiler** (Quelltext → Bytecode), **GC** (automatische Speicherverwaltung),
**REPL-Helfer** (die `>>>`-Mehrzeilen-Logik) und – implizit über diese – die VM.
`EXTERNAL_IMPORT` und `FROZEN_MPY` sind aus: wir haben kein Dateisystem und keine
eingefrorenen Module, also kein `import` von außen.

```c
#define MICROPY_PY_BUILTINS_FLOAT         (0)   // keine FPU -> ohne Float
```

⚠️ **Kein Fließkomma.** Unser RV32IMA-Kern hat keine FPU. Würden wir Float
einschalten, müsste alles in langsamer Software-Emulation rechnen und der Code
würde größer. Also: ganze Zahlen ja (inklusive beliebig großer Bignums wie
`2**100`), `3.14` nein. Das ist dieselbe Entscheidung wie in [S6](S6-micropython.md).

```c
#define MICROPY_HW_BOARD_NAME "NanoSipeed RV32IMA"
#define MICROPY_HW_MCU_NAME   "eigener-riscv"

#define MICROPY_HEAP_SIZE     (2 * 1024 * 1024)   // 2 MB Python-Heap
```

Board- und MCU-Name landen im Banner (`sys.implementation`). Der **Heap** ist mit
2 MB großzügig – wir haben 8 MB SDRAM, also kostet das nichts. Diese Konstante wird
in `main.c` zur Größe des Heap-Arrays (K10.7). Die `sys`-Submodule
(`SYS_MODULES/EXIT/PATH/ARGV`) sind alle aus, um klein zu bleiben.

## K10.7 `main.c` – Heap, VM, Banner, REPL

`main.c` ist der C-Einstieg, den `start.S` aufruft. Zuerst der **Heap** – ein
statisches Array, dessen Größe aus `mpconfigport.h` kommt:

```c
static char *stack_top;
#if MICROPY_ENABLE_GC
static char heap[MICROPY_HEAP_SIZE];   // 2 MB im .bss
#endif
```

Dieses `heap[]` liegt in `.bss` (uninitialisiert) – genau deshalb nullt `start.S`
die `.bss`, bevor es hierher springt. Die eigentliche `main`:

```c
int main(int argc, char **argv) {
    int stack_dummy;
    stack_top = (char *)&stack_dummy;

    #if MICROPY_ENABLE_GC
    gc_init(heap, heap + sizeof(heap));
    #endif
    mp_init();
    banner();
    for (;;) {
        pyexec_friendly_repl();        // der Python-REPL
    }
    mp_deinit();
    return 0;
}
```

Der Ablauf:

1. **`stack_top` merken** – die Adresse der lokalen `stack_dummy` dient dem GC
   später als obere Grenze des Stacks (siehe `gc_collect` unten).
2. **`gc_init(heap, heap + sizeof(heap))`** – übergibt dem Garbage Collector die
   2 MB als seinen Arbeitsspeicher.
3. **`mp_init()`** – initialisiert die MicroPython-Runtime.
4. **`banner()`** – gibt über `mp_hal_stdout_tx_strn` den Startbildschirm aus
   („MicroPython auf dem EIGENEN RISC-V (RV32IMA)", „Tang Nano 20K ...").
5. **`pyexec_friendly_repl()` in Endlosschleife** – das ist der eigentliche REPL
   aus dem `shared/`-Baum. Er liest Zeilen (über unseren `mp_hal_stdin_rx_chr`),
   kompiliert, führt aus, gibt das Ergebnis aus – ewig.

Dann der **Garbage Collector**. MicroPython braucht von uns die Funktion, die bei
einer Collection die „Wurzeln" (Roots) absucht – alle noch benutzten Zeiger:

```c
void gc_collect(void) {
    void *dummy;
    gc_collect_start();
    gc_collect_root(&dummy, ((mp_uint_t)stack_top - (mp_uint_t)&dummy) / sizeof(mp_uint_t));
    gc_collect_end();
}
```

Wir scannen nur den **Stack** zwischen `&dummy` (jetzt, unten) und `stack_top`
(gemerkt in `main`, oben). Objekte, auf die von dort ein Zeiger zeigt, gelten als
lebendig. Der Kommentar im Code ist ehrlich: *nur Stack-Roots, keine
CPU-Register-Spills* – ein nur in Registern gehaltener Zeiger würde übersehen. Für
einen Bare-Metal-REPL ein bewusster, einfacher Kompromiss.

Schließlich die **Stubs**, die MicroPython beim Linken erwartet, die wir ohne
Dateisystem/OS aber nur „abklemmen":

```c
mp_lexer_t *mp_lexer_new_from_file(qstr filename) { mp_raise_OSError(MP_ENOENT); }
mp_import_stat_t mp_import_stat(const char *path)  { return MP_IMPORT_STAT_NO_EXIST; }
void nlr_jump_fail(void *val)                      { for (;;) { } }
void MP_NORETURN __fatal_error(const char *msg)    { for (;;) { } }
```

Kein `import` von Dateien, keine Datei existiert, und ein nicht gefangener oder
fataler Fehler hält den Prozessor in einer Endlosschleife an – bare-metal gibt es
nichts, wohin man „abstürzen" könnte.

💡 **Die ganze Hardware-Anbindung** hängt damit an den drei Registern
`0x02000008/0C/14`: keine Zwischenschicht, kein OS, keine Pufferung – Python
schreibt und liest den UART direkt per Polling (K10.3), der GC sieht nur den Stack,
der Heap ist ein statisches Array. Mehr Betriebssystem gibt es nicht.

## K10.8 `boot_mp.c` – der M-Mode-Loader

Bevor MicroPython läuft, muss `firmware.bin` ins SDRAM. Das übernimmt ein winziger
Loader, der als BRAM-Firmware im Bitstream steckt. Er läuft in **M-Mode** und
braucht weder S-Mode noch Device-Tree – er lädt nur und springt:

```c
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
#define UART_RX   (*(volatile unsigned*)0x02000014u)
#define APP_LOAD  0x80000000u

static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static unsigned gc(void){ while(!(UART_STAT&2u)){} return UART_RX&0xFFu; }
static unsigned u32(void){ unsigned a=gc(),b=gc(),c=gc(),d=gc(); return a|(b<<8)|(c<<16)|(d<<24); }
```

Dieselben UART-Register wie der Port, dieselbe Polling-Logik: `pc`/`ps` senden,
`gc` empfängt ein Byte, `u32` setzt aus vier Bytes eine **Little-Endian-32-Bit-Zahl**
zusammen. `APP_LOAD` ist das SDRAM-Ziel `0x80000000`.

```c
void main(void){
    ps("\r\nNanoSipeed MicroPython-Loader bereit.\r\nSENDPY\r\n");
    unsigned n = u32();                       /* Groesse von firmware.bin */
    unsigned char *dst = (unsigned char*)APP_LOAD;
    for (unsigned i=0;i<n;i++) dst[i]=(unsigned char)gc();  /* kein Echo (kein FIFO) */
    ps("\r\nGeladen. Starte MicroPython...\r\n");
    ((void(*)(void))APP_LOAD)();              /* Sprung ins SDRAM (M-Mode) */
    for(;;){}
}
```

Das **SENDPY-Protokoll** ist bewusst primitiv:

1. Der Loader druckt `SENDPY` – das Signal an den Host: *schick jetzt die Firmware*.
2. Der Host sendet zuerst **4 Bytes Länge** (LE), dann genau so viele **Rohbytes**.
3. Der Loader liest `n = u32()`, dann Byte für Byte `n` Bytes nach `0x80000000`.
   ⚠️ Er sendet **während des Empfangs nichts zurück** – kein Echo, keine
   Quittung –, weil unser UART kein FIFO hat: ein gleichzeitiges TX-Byte würde den
   Empfang eines RX-Bytes stören.
4. Danach der Sprung: `((void(*)(void))APP_LOAD)()` castet die Adresse zu einem
   Funktionszeiger und ruft sie – der Prozessor landet direkt auf `_start`
   (K10.4). Kein Rücksprung, der Loader hat seine Arbeit getan.

Auf der Host-Seite macht `python/upload_mp.py` das Gegenstück: auf `SENDPY` warten,
`struct.pack("<I", len(app))` + die Bytes (in 4-KB-Blöcken) senden, dann in den
interaktiven REPL schalten. `python/test_mp.py` ist die nicht-interaktive Variante,
die ein paar Testzeilen (`print('HALLO ...', 6*7)`, `print(2**32)`) schickt und die
Ausgabe mitschneidet.

```mermaid
sequenceDiagram
    participant Host as upload_mp.py (PC)
    participant Boot as boot_mp.c (BRAM, M-Mode)
    participant SDRAM as SDRAM 0x80000000
    Boot->>Host: "SENDPY"
    Host->>Boot: 4 Bytes Laenge (LE)
    Host->>Boot: firmware.bin (Rohbytes)
    Boot->>SDRAM: Byte fuer Byte schreiben
    Boot->>SDRAM: Sprung nach 0x80000000
    SDRAM->>Host: Banner + ">>>" (MicroPython laeuft)
```

## K10.9 Der Build-Ablauf

Zwei Skripte führen vom Quelltext zur lauffähigen Firmware: eins baut MicroPython,
eins den Loader-Bitstream.

**Schritt 1 – `python/build-micropython.sh`** kopiert unseren Port in den
MicroPython-Baum und ruft `make`:

```bash
MP=micropython
PORTDIR="$MP/ports/nanosipeed"
mkdir -p "$PORTDIR"
cp port/* "$PORTDIR/"
make -C "$PORTDIR" CROSS_COMPILE="$TC/riscv-none-elf-" -j"$(nproc)"
```

Der Port wird als neuer „Port" `ports/nanosipeed` in den unveränderten
MicroPython-Klon gelegt und mit der Toolchain **`riscv-none-elf-`** aus
`~/oss-cad-suite` übersetzt. Das `Makefile` setzt die entscheidenden Flags:

```make
CFLAGS_ARCH = -march=rv32ima_zicsr -mabi=ilp32 -ffreestanding
LDFLAGS += -nostdlib -T link_mp.ld -Map=$@.map --cref --gc-sections
```

- **`-march=rv32ima_zicsr -mabi=ilp32`** – genau unser Kern: RV32 mit I, M
  (Multiply/Divide), A (Atomics) und Zicsr (CSRs), 32-Bit-ABI.
- **`-ffreestanding` / `-nostdlib`** – **keine C-Bibliothek**. Es gibt kein
  Betriebssystem, das eine libc liefern könnte.
- **`-T link_mp.ld`** – unser Linker-Skript aus K10.5 (alles ins SDRAM).
- **`--gc-sections`** zusammen mit `-fdata-sections -ffunction-sections` wirft
  ungenutzten Code/Daten raus – wichtig, damit die Firmware klein bleibt.

💡 **Woher kommen die libc-Funktionen dann?** Aus MicroPythons eigenem
`shared/libc/`. Das `Makefile` listet sie bei den Quellen:

```make
SRC_C = \
    main.c \
    uart_core.c \
    shared/libc/printf.c \
    shared/libc/string0.c \
    shared/readline/readline.c \
    shared/runtime/pyexec.c \
    shared/runtime/stdout_helpers.c \

SRC_S = start.S
```

`string0.c` liefert `memcpy`/`memset`/`strlen`, `printf.c` ein minimales `printf` –
gerade genug für den Interpreter ohne echte libc; dazu `readline.c` (Zeileneingabe)
und `pyexec.c` (REPL). Am Ende zieht `objcopy -O binary -j .text -j .rodata -j
.data` aus der `firmware.elf` die rohe **`firmware.bin`** (~470 KB) – genau das
Format, das der Loader byteweise ins SDRAM schiebt.

**Schritt 2 – `build_mp_board.sh`** baut den Bitstream mit dem Loader als
BRAM-Firmware. Er übersetzt `boot_mp.c` (plus `start_main.S`), wandelt es mit
`bin2hex.py` in `firmware.hex` (die BRAM-Initialisierung) und synthetisiert
dieselbe SoC-RTL wie `soc_sdram_board`:

```bash
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_board.ld start_main.S boot_mp.c -o bootmp.elf
"$TC/riscv-none-elf-objcopy" -O binary bootmp.elf bootmp.bin
python3 -I "$MK/bin2hex.py" bootmp.bin firmware.hex >/dev/null
```

Dann `yosys` (Synthese) → `nextpnr-himbaechel` (Place & Route) → `gowin_pack`
(Bitstream) für den Tang Nano 20K (`GW2AR-LV18QN88C8/I7`, Familie `GW2A-18C`),
Ergebnis `mp_board.fs`. Der SoC bringt UART-TX/RX, SDRAM-Controller, CLINT und PLIC
mit – dieselben Cores wie der Linux-SoC.

```mermaid
graph LR
    subgraph A["Firmware bauen"]
        REPO[micropython/-Repo] --> MK[make im Port]
        PORT[port/*] --> MK
        MK --> ELF[firmware.elf]
        ELF -->|objcopy| BIN[firmware.bin ~470 KB]
    end
    subgraph B["Bitstream bauen"]
        BOOT[boot_mp.c] --> HEX[firmware.hex BRAM]
        HEX --> SYN[yosys -> nextpnr -> gowin_pack]
        RTL[soc_sdram_board.v ...] --> SYN
        SYN --> FS[mp_board.fs]
    end
    FS -->|openFPGALoader| BOARD[(Tang Nano 20K)]
    BIN -->|upload_mp.py / SENDPY| BOARD
```

## K10.10 ⚠️ Ehrlicher Stand: der REPL läuft – noch nicht zuverlässig

Hier das ungeschönte Bild vom echten Board:

- **Was funktioniert:** Nach dem Flashen von `mp_board.fs` druckt der Loader
  `SENDPY`, `upload_mp.py` überträgt die ~470 KB in ~40 s, der Sprung ins SDRAM
  klappt, und **das MicroPython-Banner erscheint** sauber. Der `>>>`-Prompt kommt,
  und **einfache Ausdrücke – etwa Listen-Literale – werden korrekt ausgewertet**.
  Der Port ist also grundsätzlich lauffähig: Compiler, VM und UART-I/O greifen
  zusammen.

- **Was noch scheitert:** **Viele Auswertungen brechen noch ab.** Nach den ersten,
  einfachen Eingaben liefern komplexere Ausdrücke keine oder falsche Ergebnisse,
  oder der REPL hängt.

Die Ursache ist **noch nicht abschließend geklärt**. Zwei plausible, beide offene
Richtungen:

1. **SDRAM-Zuverlässigkeit unter Last.** Interpreter *und* 2-MB-Heap liegen im
   SDRAM. Sobald VM und GC viel über den Bus arbeiten (Timing-kritische
   Refresh-/Burst-Zugriffe), könnte ein einzelnes verfälschtes Wort reichen, um
   Bytecode oder einen Heap-Zeiger zu beschädigen. Dass das Banner (wenig SDRAM-Last)
   sauber kommt und erst die Rechenlast das Problem bringt, passt dazu.
2. **Ein Kern-Edge-Case.** Ein selten getroffener Pfad im RV32IMA-Kern (ein
   bestimmtes `A`-Atomic, ein Shift-/Multiply-Randfall, ein CSR-Zugriff), den die VM
   intensiver nutzt als unsere bisherigen Tests.

💡 **Nächste Debug-Schritte** (Fahrplan, nicht erledigt): einen SDRAM-Stresstest in
M-Mode fahren (große Blöcke schreiben/zurücklesen/vergleichen) für Richtung 1; den
Kern in der Simulation mit denselben Bytecode-Sequenzen fahren und Register/Speicher
gegen das Board vergleichen für Richtung 2. Erst wenn eine Spur belegt ist, lohnt
der Fix.

⚠️ Außerdem bleibt – unabhängig davon – die **fehlende UART-Pufferung** aus
K10.3/K10.8 bestehen: ohne RX-FIFO gehen bei schneller Eingabe Zeichen verloren.
Das ist ein zweites, separat lösbares Thema (ein kleiner 16-Byte-RX-FIFO im SoC,
siehe [S6](S6-micropython.md)).

> **Was den Weg frei macht.** Beide offenen Punkte betreffen den *interaktiven* REPL im
> Bare-Metal-Betrieb (tippende Eingabe über die rohe UART). Der in
> [T7.10](T7-npu-studio-ide.md) beschriebene Weg umgeht sie: Dort läuft MicroPython als
> Userspace-Programm **unter dem eigenen Linux-Kern** und führt ein **heruntergeladenes `.py`
> nicht-interaktiv** aus – eine Datei statt zeichenweiser REPL-Eingabe. Kein geteiltes stdin,
> keine Eingabe-Hänger. Genau so laufen die NPU-Beispiele aus [KT46](KT46-micropython-npu.md)
> **zuverlässig auf echter Hardware** (bit-genau wie die Co-Sim). Der interaktive Bare-Metal-
> REPL bleibt davon unberührt das hier beschriebene offene Thema.

## K10.11 Zusammenfassung

- **MicroPython bare-metal** auf dem eigenen RV32IMA: ein eigener Port in
  `python/port/`, unter 200 Zeilen eigener Code, der Rest aus dem MicroPython-Baum.
- **`uart_core.c`** ist die ganze Treiberschicht – `mp_hal_stdout_tx_strn` /
  `mp_hal_stdin_rx_chr` sprechen die UART-Register `0x02000008/0C/14` per Polling an.
- **`start.S`** (Stack, `.bss` nullen, `main`), **`link_mp.ld`** (alles ins SDRAM ab
  `0x80000000`), **`mpconfigport.h`** (minimal, 2-MB-Heap, kein Float), **`main.c`**
  (Heap-Array, `mp_init`, Banner, `pyexec_friendly_repl`, GC-Stubs).
- **`boot_mp.c`** lädt `firmware.bin` per **SENDPY-Protokoll** ins SDRAM und springt
  in M-Mode hinein; `upload_mp.py` ist das Host-Gegenstück.
- **Build:** `build-micropython.sh` (Port in den Baum, `make`, `riscv-none-elf`,
  `-nostdlib` + `string0.c`/`printf.c`) → `firmware.bin`; `build_mp_board.sh` →
  Loader-Bitstream `mp_board.fs`.
- **Ehrlicher Stand:** Banner und einfache Ausdrücke laufen am Board, viele
  Auswertungen scheitern noch – offener Debug-Punkt zwischen SDRAM-Zuverlässigkeit
  unter Last und einem Kern-Edge-Case.

Für den „Selbermachen"-Überblick (bauen, aufspielen, erste Schritte, RX-FIFO,
SD-Karten-Idee) siehe [S6 – MicroPython bauen und aufspielen](S6-micropython.md).

---

*Weiter mit [S6 – MicroPython bauen und aufspielen](S6-micropython.md).*
