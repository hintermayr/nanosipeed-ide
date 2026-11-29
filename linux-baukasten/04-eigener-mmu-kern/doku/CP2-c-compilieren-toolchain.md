# CP2 — Compilieren: die Toolchain von C bis Binär

Dies ist der **zweite** Teil der C-Anleitung. [CP1](CP1-c-hardwarenah-grundlagen.md) hat
die Sprache selbst behandelt (Breiten, `volatile`, Zeiger, Bits, Register). Jetzt wird
aus dem `.c`-Text ein lauffähiges Programm: Wir gehen die **Compilier-Kette** durch —
welche Werkzeuge beteiligt sind, welche Flags **warum** gesetzt werden, was der
Startcode und das Linker-Skript tun und wie am Ende das rohe Binär entsteht.

Die vier gcc-Phasen und der Linker sind schon in [G8](G8-compiler-linker.md) hergeleitet;
hier geht es nicht um die Theorie, sondern um die **praktische Beherrschung der
Werkzeugkette**: zwei Compiler, das Namensschema, jedes einzelne Flag, die typischen
Bau-Fallen und die Diagnose-Werkzeuge (`nm`, Map-Datei). Alle Befehle stammen aus den
echten Build-Skripten `build_board.sh` und `build_sd_board.sh`.

## CP2.1 Die zwei Compiler und das Namensschema

Im Projekt gibt es **zwei** RISC-V-Compiler — und man muss wissen, wann welcher:

| Compiler                       | Pfad                               | Wofür                         |
|--------------------------------|------------------------------------|-------------------------------|
| `riscv-none-elf-gcc`           | `~/oss-cad-suite/bin/`             | **bare-metal** Firmware (newlib) |
| `riscv64-linux-gnu-gcc`        | `/usr/bin/`                        | der **Linux-Kernel** (rv32)   |

Die langen Namen folgen dem **GNU-Target-Triplet** `arch-vendor-os`:

```text
riscv-none-elf-gcc
│     │    │
│     │    └ elf   : erzeugt nackte ELF-Dateien, KEIN Betriebssystem im Rücken
│     └ none       : kein Hersteller/kein OS-Vendor (bare-metal)
└ riscv            : Ziel-Architektur RISC-V

riscv64-linux-gnu-gcc
│       │     │
│       │     └ gnu   : glibc / GNU-Userland
│       └ linux       : Ziel ist ein Linux-System
└ riscv64             : RISC-V (64-bit benannt, baut hier aber rv32)
```

**Merkregel:** `…-elf-` = freistehend, ohne OS (unsere Firmware, SBI, alle Tests).
`…-linux-gnu-` = für ein laufendes Linux. Warum man für den **Kernel** trotzdem den
Linux-Compiler braucht (die bare-metal-Toolchain kann die vDSO nicht bauen), steht in
[Kapitel 4.10](04-toolchain.md) und [Kapitel 19](19-kernel-bauen.md). Für **alles in
dieser Anleitung** gilt der bare-metal-Compiler `riscv-none-elf-gcc`.

```bash
TC="$HOME/oss-cad-suite/bin"         # so steht es in jedem build_*.sh
"$TC/riscv-none-elf-gcc" --version   # prüfen, dass die Toolchain erreichbar ist
```

## CP2.2 Die vier Phasen hinter einem `gcc`-Aufruf

Ein einziger `gcc … app.c -o app.elf` sieht aus wie *ein* Vorgang — tatsächlich laufen
**vier Programme** hintereinander. [G8.1](G8-compiler-linker.md) hat sie im Detail
erklärt; hier das Bild und, was praktisch wichtig ist: **man kann nach jeder Phase
anhalten** und nachsehen.

```mermaid
flowchart LR
    C["app.c — Quelltext"] -->|cpp Praeprozessor| I["app.i — reiner C-Text"]
    I -->|cc1 Compiler| S["app.s — Assembler"]
    S -->|as Assembler| O["app.o — Objektdatei"]
    O -->|ld Linker| E["app.elf — ausfuehrbar"]
    START["start_main.S"] -.-> O
    LD["link_board.ld"] -.-> E
```

| Phase        | Werkzeug | Macht aus … | … das             | Anhalten mit |
|--------------|----------|-------------|-------------------|--------------|
| Präprozessor | `cpp`    | `.c`        | `.i` (Makros weg) | `gcc -E`     |
| Compiler     | `cc1`    | `.i`        | `.s` (Assembler)  | `gcc -S`     |
| Assembler    | `as`     | `.s`        | `.o` (Objekt)     | `gcc -c`     |
| Linker       | `ld`     | `.o …`      | `.elf`            | (voller Lauf)|

🔧 **Phasen selbst sehen — unschätzbar bei Fehlern:**

```bash
"$TC/riscv-none-elf-gcc" -E app.c -o app.i    # nur Präprozessor: was macht ein #define?
"$TC/riscv-none-elf-gcc" -S app.c -o app.s    # bis Assembler: welchen Code erzeugt -O1?
"$TC/riscv-none-elf-gcc" -c app.c -o app.o    # bis Objekt: compiliert es überhaupt?
```

`gcc -S` ist das schärfste Lernwerkzeug: Du siehst, welchen Maschinencode der Compiler
aus deinem C macht — und ob `volatile` wirklich einen Lade-/Speicherbefehl erzeugt hat
(siehe [CP3](CP3-c-debuggen.md)).

## CP2.3 Jedes Flag einzeln — und warum es nötig ist

Der zentrale Baubefehl aus `build_board.sh` (hier mit `app.c` als Platzhalter):

```bash
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_board.ld start_main.S app.c -o app.elf
```

`build_sd_board.sh` ergänzt noch **`-fomit-frame-pointer`**. Jedes Flag hat seinen
Grund:

| Flag                    | Kategorie    | Bedeutung & Warum                                              |
|-------------------------|--------------|----------------------------------------------------------------|
| `-march=rv32ima_zicsr`  | Architektur  | Befehlssatz: RV32**I** + **M** (Mul/Div) + **A** (Atomics) + Zicsr (CSR-Befehle). Ohne `m` keine HW-Division (→ CP2.7-Falle), ohne `zicsr` kein `csrr`/`csrw`. |
| `-mabi=ilp32`           | ABI          | Aufrufkonvention: `int`/`long`/Zeiger = 32 Bit, keine Hardware-Floats. Legt auch fest, dass `unsigned` == 32 Bit ist (siehe CP1.2). |
| `-O1`                   | Optimierung  | leichte Optimierung — im Projekt gewählt. `volatile` schützt dabei die Register. |
| `-Os`                   | Optimierung  | auf **Codegröße** optimiert — nötig, wenn das 16-KiB-BRAM eng wird. |
| `-ffreestanding`        | Umgebung     | kein Hosted-C: `main` ist nicht besonders, keine Annahme über eine Laufzeitumgebung. |
| `-nostdlib`             | Bibliothek   | **keine** libc dazulinken → kein `printf`, kein `malloc` (CP1.11). |
| `-nostartfiles`         | Startcode    | **kein** fremdes `crt0.o` — wir liefern `start_main.S` selbst. |
| `-fomit-frame-pointer`  | Optimierung  | kein `fp`-Register pro Funktion → spart Befehle/Platz (in `build_sd_board.sh`). |
| `-Wl,-T,link_board.ld`  | Linker       | reicht `-T link_board.ld` an den Linker durch → unser Speicherlayout. |

Zum **`-Wl,`-Präfix**: `gcc` ruft den Linker auf, aber Linker-Optionen muss man
explizit durchreichen. `-Wl,-T,link_board.ld` heißt „gib dem Linker (`-Wl`) die Option
`-T link_board.ld`". `-T` ist die Linker-Option „nimm dieses Linker-Skript".

💡 **`-O1` vs. `-Os` im Projekt.** Die Board-Firmware baut mit `-O1`. Wird das BRAM zu
klein (die Firmware **muss** unter 16384 Byte bleiben, siehe `build_sd_board.sh`:
`muss < 16384 fuer BRAM`), schaltet man auf `-Os` um. `-Os` ist `-O2` minus die
Optimierungen, die Code *größer* machen. Siehe die `-O`-Tabelle in
[G8.3](G8-compiler-linker.md).

## CP2.4 Freestanding vs. hosted

Der Unterschied zwischen **hosted** (gewöhnliches PC-Programm) und **freestanding**
(bare-metal) ist grundlegend:

| | **hosted** (PC) | **freestanding** (bare-metal) |
|---|---|---|
| libc vorhanden? | ja (`printf`, `malloc`, …) | **nein** (`-nostdlib`) |
| Startcode | verstecktes `crt0.o` | **du** (`start_main.S`, `-nostartfiles`) |
| `main` | wird von `crt0` gerufen, Rückkehr = `exit` | darf **nie** zurückkehren |
| Heap / `malloc` | ja (`sbrk` an das OS) | **nein** (feste Puffer) |
| Standard-I/O | `stdin`/`stdout` über das OS | selbst gebautes `putc` über UART |
| Umgebung | Betriebssystem | nacktes Silizium |

`-ffreestanding` sagt dem Compiler, dass er **keine** dieser Hosted-Annahmen machen
darf. Zusammen mit `-nostdlib -nostartfiles` bedeutet das: **Du bist für alles
verantwortlich, was sonst libc und Laufzeit liefern.** Genau deshalb braucht jede
Firmware die zwei nächsten Bausteine.

## CP2.5 Der Startcode: `start_main.S`

Nach dem Reset springt die CPU zu Adresse `0x0`. Dort muss der allererste Code stehen —
und das ist bewusst Assembler, kein C, weil C einen **funktionierenden Stack** braucht,
den es an dieser Stelle noch nicht gibt. Der echte, vollständige Startcode des Projekts
(`start_main.S`) ist 16 Zeilen lang:

```asm
    .section .text.init      /* eigene Section, die der Linker GANZ nach vorn legt */
    .global _start
_start:
    la   sp, _stack_top      /* 1. Stackpointer ans obere RAM-Ende (Symbol aus .ld) */
    la   t0, _sbss           /* 2. BSS-Anfang                                       */
    la   t1, _ebss           /*    BSS-Ende                                         */
1:  bgeu t0, t1, 2f          /*    fertig, wenn t0 >= t1                            */
    sw   zero, 0(t0)         /*    wortweise 0 schreiben                            */
    addi t0, t0, 4           /*    4 Byte weiter                                    */
    j    1b                  /*    Schleife                                         */
2:  call main                /* 3. nach main() springen                            */
3:  j    3b                  /*    main kehrt nie zurück -> Endlosschleife          */
```

Drei Aufgaben, mehr nicht — und jede hängt an einem Symbol aus dem Linker-Skript:

1. **Stack setzen** (`la sp, _stack_top`): Erst jetzt existiert ein gültiger
   Stackpointer. `_stack_top` definiert das Linker-Skript als oberstes RAM-Ende.
2. **`.bss` nullen** (Schleife `_sbss`…`_ebss`): Weil `.bss (NOLOAD)` **nicht** in der
   `firmware.hex` steht (CP1.10, [G8.9](G8-compiler-linker.md)), sind uninit. Globals
   sonst Zufallswerte. Die Schleife arbeitet wortweise — darum die `ALIGN(4)` im Skript.
3. **`main` rufen** (`call main`). Danach `3: j 3b`, denn bare-metal gibt es kein `exit`.

Dieser Startcode ist **wiederverwendbar**: Du schreibst ihn nie neu, sondern übernimmst
`start_main.S` unverändert und lieferst nur deine `.c`-Datei — genau wie `board_boot.c`,
`fat32_demo.c` und alle Demos es tun.

> **Namensgleichheit ist Absicht.** `start_main.S` *benutzt* vier Symbole, die es nicht
> selbst definiert: `_stack_top`, `_sbss`, `_ebss` (aus dem Linker-Skript) und `main`
> (aus deiner `.c`). Der Linker verbindet beide Seiten. Startcode und Linker-Skript sind
> **ein Paar** — vollständige Herleitung in [G8.8](G8-compiler-linker.md).

## CP2.6 Das Linker-Skript: `link_board.ld`

Der Compiler erzeugt `.text` (Code), `.rodata` (Konstanten), `.data` (init. Globals) und
`.bss` (uninit. Globals) — aber *wohin im Speicher* kommt das? Das legt das
**Linker-Skript** fest. Hier der **echte** `link_board.ld` des Projekts, vollständig:

```ld
/* Linker-Script für die Board-Boot-Firmware: 16 KiB Boot-BRAM ab 0x0,
   Stack am oberen Ende. Passt zu soc_core_board (BRAM_WORDS=4096). */
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 16K }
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

Die vier tragenden Teile:

- **`MEMORY { RAM … LENGTH = 16K }`** — es gibt *einen* Speicherbereich `RAM` ab `0x0`,
  **16 KiB** groß (`(rwx)` = lesen/schreiben/ausführen). Die 16K passen exakt zum
  Boot-BRAM von `soc_core_board` (`BRAM_WORDS=4096` × 4 Byte).
- **`ENTRY(_start)`** — Einstiegssymbol ist `_start`, genau das Label aus `start_main.S`.
- **`. = 0x0; .text : { *(.text.init) *(.text*) }`** — der **Positionszähler** `.` wird
  auf 0 gesetzt; `*(.text.init)` steht **zuerst**, damit `_start` garantiert bei Adresse
  0 landet, wo die CPU nach dem Reset hinspringt. Danach alle übrigen `.text`.
- **`.bss (NOLOAD) … _sbss/_ebss`** und **`_stack_top = ORIGIN + LENGTH`** — definieren
  die Symbole, die der Startcode zum Nullen und für den Stack braucht.

⚠️ **Die `LENGTH`-Falle (real).** Das Projekt hat **drei** fast gleiche Skripte, die
sich nur in `LENGTH` unterscheiden:

| Skript          | `LENGTH` | wofür                                    |
|-----------------|----------|------------------------------------------|
| `link_board.ld` | 16K      | Board-Boot-Firmware, 16-KiB-Boot-BRAM    |
| `link_m9.ld`    | 128K     | M9-Boot-Firmware, 128-KiB-BRAM           |
| `link_mmu.ld`   | 512K     | MMU-Test, Platz für Seitentabellen       |

Nimmst du das falsche Skript, landet `_stack_top` **außerhalb** des echten Speichers:
Setzt `link_mmu.ld` (512K) den Stack auf `0x80000`, das BRAM ist aber nur 16K groß, dann
zeigt `sp` ins Nichts und der **erste Funktionsaufruf stürzt ab**. Jede Firmware braucht
ihr **passendes** Skript. (Mehr in [G8.11](G8-compiler-linker.md) und
[S12.3](S12-bare-metal-workflow.md).)

## CP2.7 Die libgcc-Falle: Mul/Div ohne HW-Unterstützung

Dies ist die heimtückischste Bau-Falle — sie verbindet `-march` mit `-nostdlib`.

Schreibst du im C-Code eine **Division** oder ein **Modulo** (`v / 10u`, `v % 10u` — wie
in der Dezimalausgabe `pd()`), dann braucht die CPU dafür einen Hardware-Divisionsbefehl.
Den gibt es **nur mit der M-Extension**. Fehlt das `m` im `-march`, erzeugt der Compiler
stattdessen einen **Aufruf an eine libgcc-Hilfsroutine** (`__divsi3`, `__udivsi3`,
`__mulsi3`). Diese Routinen stecken in libgcc — und die ist mit `-nostdlib` **nicht
dabei**. Ergebnis:

```text
undefined reference to `__udivsi3'
undefined reference to `__divsi3'
```

Der Fehler erscheint beim **Linken**, nicht beim Compilieren — und verwirrt, weil der
C-Code „ganz normal" aussieht. Zwei Auswege:

- **M-Extension einschalten** (so macht es das Projekt): `-march=rv32ima_zicsr` enthält
  das `m`. Dann wird `v / 10u` zu einem echten `div`-Befehl, keine Hilfsroutine, kein
  undefined reference. **Das ist der Normalfall hier.**
- **Division vermeiden**, falls man wirklich auf reinem RV32I (ohne M) bauen muss:
  Zehnerpotenzen von Hand, Schiebe-Multiplikation (`x<<1`, `x<<2`), keine `%`/`/`.

```c
/* Diese Funktion braucht die M-Extension (v/=10u, v%10u): */
static void pd(unsigned v){
    char b[10]; int n=0;
    if(!v){ pc('0'); return; }
    while(v){ b[n++]='0'+v%10u; v/=10u; }  /* % und / -> HW-Div dank 'm' im -march */
    while(n) pc(b[--n]);
}
```

⚠️ **Dieselbe Falle beim Multiplizieren.** `a * b` auf großen Zahlen erzeugt ohne `m`
einen `__mulsi3`-Aufruf. Mit `rv32ima` ist auch das ein echter `mul`-Befehl.
(Hintergrund zur M-Extension: [Kapitel 8](08-m-extension.md).)

## CP2.8 Von der ELF zum rohen Binär: `objcopy`

Der Linker liefert eine **ELF**-Datei (`app.elf`). ELF ist ein reiches Format mit
Abschnitts-Tabellen, Symbolen und Metadaten — für ein Betriebssystem, das es laden soll.
Unser BRAM will aber **nur die rohen Bytes**. Die holt `objcopy` heraus:

```bash
"$TC/riscv-none-elf-objcopy" -O binary app.elf app.bin   # ELF -> rohe Bytes
python3 -I "$MK/bin2hex.py" app.bin firmware.hex          # Bytes -> Hex-Worte
```

- **`objcopy -O binary`** wirft alle ELF-Metadaten weg und schreibt genau die geladenen
  Abschnitte (`.text`, `.rodata`, `.data`) als Byte-Folge. **`.bss` fällt dabei weg** —
  es ist `NOLOAD` (CP1.10) und existiert nur als Adressraum, nicht als Datei-Inhalt. Das
  ist der Grund, warum der Startcode BSS nullen **muss**.
- **`bin2hex.py`** (im Minikernel-Verzeichnis `../01-minikernel/`) setzt je vier Bytes
  little-endian zu einem 32-Bit-Wort zusammen und schreibt ein Wort je Zeile — das
  Format, das Verilogs `$readmemh` liest (siehe [CP4](CP4-c-uebertragung-zielsystem.md)
  und [S12.6](S12-bare-metal-workflow.md)). `python3 -I` startet Python *isoliert*, damit
  garantiert das echte `bin2hex.py` läuft und kein gleichnamiges Skript daneben.

```mermaid
flowchart LR
    SA["start_main.S"] --> GCC
    CC["app.c"] --> GCC
    LDS["link_board.ld"] -.-> GCC
    GCC["gcc — cpp cc1 as ld"] --> ELF["app.elf"]
    ELF -->|objcopy -O binary| BIN["app.bin — rohe Bytes, ohne .bss"]
    BIN -->|bin2hex.py| HEX["firmware.hex — Hex-Worte"]
```

## CP2.9 Diagnose der Bauerei: Map-Datei, Symbole, Größe

Wenn das Bauen schiefgeht oder die Firmware zu groß wird, helfen vier Werkzeuge. Alle
liegen in `~/oss-cad-suite/bin` neben dem Compiler.

**`nm` — welche Symbole gibt es, welche fehlen?**

```bash
"$TC/riscv-none-elf-nm" app.elf | sort     # alle Symbole mit Adresse und Typ
```

Die Buchstaben verraten den Typ: `T` = Code (.text), `D` = init. Daten (.data),
`B` = BSS, `R` = read-only, **`U` = undefined** (von außen gebraucht, noch nicht
aufgelöst). Ein `U __udivsi3` ist genau die libgcc-Falle aus CP2.7. So prüfst du vor dem
Linken, welche Symbole eine Objektdatei noch braucht:

```bash
"$TC/riscv-none-elf-nm" app.o | grep ' U '   # was braucht app.o von außen?
```

**Map-Datei — wohin kam jedes Byte?** Der Linker schreibt auf Wunsch eine Landkarte:

```bash
"$TC/riscv-none-elf-gcc" … -Wl,-T,link_board.ld -Wl,-Map,app.map … app.c -o app.elf
```

In `app.map` steht, bei welcher Adresse jeder Abschnitt und jedes Symbol liegt und wie
groß alles ist — unschätzbar, wenn `_stack_top` oder eine Variable „nicht dort ist, wo
du denkst".

**`size` — passt es ins BRAM?** `build_sd_board.sh` prüft `muss < 16384 fuer BRAM`.
Schnell geprüft mit:

```bash
"$TC/riscv-none-elf-size" app.elf   # text/data/bss und Summe in Bytes
wc -c < app.bin                     # exakte Größe der rohen Firmware (so im Skript)
```

Ist `text + data + bss` größer als die `LENGTH` des Linker-Skripts (16K), passt die
Firmware nicht — dann hilft `-Os` (CP2.3) oder weniger Code.

**`objdump -d` — der erzeugte Maschinencode.** Das wichtigste Debug-Werkzeug (Details in
[CP3](CP3-c-debuggen.md)):

```bash
"$TC/riscv-none-elf-objdump" -d app.elf      # Disassembly: C -> echte RISC-V-Befehle
```

## CP2.10 Zusammenfassung

- **Zwei Compiler:** `riscv-none-elf-gcc` (bare-metal, newlib, in `~/oss-cad-suite/bin`)
  für alle Firmware; `riscv64-linux-gnu-gcc` nur für den Kernel. Das Triplet `…-elf-` =
  ohne OS, `…-linux-gnu-` = für Linux.
- **Vier Phasen** hinter einem `gcc`-Aufruf (cpp → cc1 → as → ld); mit `-E`/`-S`/`-c`
  kann man nach jeder anhalten und nachsehen.
- **Flags mit Grund:** `-march=rv32ima_zicsr` (I+M+A+CSR), `-mabi=ilp32` (32-Bit-ABI),
  `-O1`/`-Os` (Größe!), `-ffreestanding -nostdlib -nostartfiles` (kein OS/libc/crt0),
  `-fomit-frame-pointer` (spart Platz), `-Wl,-T,link_board.ld` (eigenes Layout).
- **freestanding ≠ hosted:** keine libc, kein `crt0`, kein Heap, `main` kehrt nie zurück
  — du lieferst Startcode und I/O selbst.
- **Startcode** `start_main.S` (16 Zeilen): Stack setzen, `.bss` nullen, `main` rufen —
  wiederverwendbar, hängt über Symbole am Linker-Skript.
- **Linker-Skript** `link_board.ld`: `MEMORY` (16K RAM ab 0x0), `SECTIONS`
  (`.text.init` zuerst → `_start` bei 0), `_sbss`/`_ebss`, `_stack_top` oben. Falsche
  `LENGTH` → Stack ins Nichts → Absturz.
- **libgcc-Falle:** `/` und `%` ohne `m` im `-march` erzeugen `__udivsi3`-Aufrufe, die
  mit `-nostdlib` als `undefined reference` fehlen → entweder M-Extension (so im Projekt)
  oder Division von Hand.
- **ELF → Binär:** `objcopy -O binary` (wirft `.bss`/Metadaten weg), dann `bin2hex.py`
  (little-endian Hex-Worte für `$readmemh`).
- **Diagnose:** `nm` (Symbole, `U` = fehlt), Map-Datei (`-Wl,-Map`), `size`/`wc -c`
  (passt es ins BRAM?), `objdump -d` (erzeugter Code).

Das Programm ist jetzt gebaut. Ob es *richtig* läuft, klärt der nächste Teil:
**[CP3 — Debuggen hardwarenah](CP3-c-debuggen.md).**

---

*Siehe auch: [G8 – Compiler & Linker](G8-compiler-linker.md),
[Kapitel 4 – Die Toolchain](04-toolchain.md),
[S12 – Bare-Metal-Workflow](S12-bare-metal-workflow.md),
[Kapitel 8 – M-Extension](08-m-extension.md).*
