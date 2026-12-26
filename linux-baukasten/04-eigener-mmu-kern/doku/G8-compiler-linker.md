# G8 – Vom C-Code zum Programm: Compiler, Linker und Linker-Skript

Wir schreiben `main()` in C, und am Ende liegt eine `firmware.hex` im Boot-BRAM
unseres RISC-V. Dazwischen liegen *vier* Werkzeuge, die den Text Schritt für Schritt
in Maschinencode verwandeln. Dieses Kapitel öffnet die Kette und zeigt, was jedes
Werkzeug tut – mit besonderem Blick auf den **Linker** und sein **Linker-Skript**,
denn dort entscheidet sich, *wohin im Speicher* unser Programm kommt. Alles hier ist
die Grundlage für den Bare-Metal-Build in [Kapitel 15](15-bare-metal.md) und den
großen Linux-Build in [Kapitel S8](S8-linux-build-make-detail.md).

## G8.1 Die Übersetzungskette im Überblick

Ein einziger Aufruf von `gcc firmware.c -o firmware.elf` sieht aus wie *ein*
Vorgang. Tatsächlich laufen hintereinander **vier Programme**, jedes mit eigener
Aufgabe und eigenem Zwischenformat:

```mermaid
flowchart LR
    C[".c<br/>Quelltext"] -->|Präprozessor<br/>cpp| I[".i<br/>reiner C-Text"]
    I -->|Compiler<br/>cc1| S[".s<br/>Assembler-Code"]
    S -->|Assembler<br/>as| O[".o<br/>Objektdatei"]
    O -->|Linker<br/>ld| ELF[".elf<br/>ausführbar"]
    H[".h / start_main.S"] -.-> I
    L["link_mmu.ld"] -.-> ELF
```

| Phase | Werkzeug | Eingabe → Ausgabe | Was passiert |
|-------|----------|-------------------|--------------|
| Präprozessor | `cpp` | `.c` → `.i` | `#include`, `#define`, `#ifdef` auflösen |
| Compiler | `cc1` | `.i` → `.s` | C → Assembler, Optimierung |
| Assembler | `as` | `.s` → `.o` | Assembler → Maschinencode (Objekt) |
| Linker | `ld` | `.o…` → `.elf` | Objekte zusammenfügen, Adressen vergeben |

💡 **Hintergrund – warum vier Stufen?** Jede Stufe hat *eine* klar umrissene
Aufgabe und ein genormtes Zwischenformat. Das macht die Kette austauschbar: Man kann
am `.s` von Hand nachsehen, ein `.o` aus Assembler *und* eines aus C mischen, oder
einen anderen Linker einsetzen. Genau das nutzen wir: Unser Startcode
`start_main.S` geht als Assembler in die Kette, `board_boot.c` als C – der Linker
verbindet beide erst am Schluss.

## G8.2 Der Präprozessor – reines Textersetzen

Der Präprozessor versteht **kein C**. Er arbeitet rein textuell und erledigt alles,
was mit `#` beginnt:

- `#include <x.h>` → fügt den kompletten Inhalt der Datei ein,
- `#define UART_TX (*(volatile unsigned*)0x02000008)` → ersetzt jedes Vorkommen,
- `#ifdef … #endif` → lässt Code-Teile weg oder stehen.

Aus unserem Firmware-Code mit seinen `#define`-Registeradressen (siehe
[Kapitel 15](15-bare-metal.md)) wird so eine `.i`-Datei, in der **alle Makros schon
aufgelöst** sind und alle eingebundenen Header wörtlich drinstehen. Der Compiler
sieht nur noch reinen C-Text ohne ein einziges `#`.

🔧 **Selbst nachsehen.** Mit `gcc -E firmware.c` stoppt die Kette nach dem
Präprozessor und gibt die `.i` auf den Bildschirm. So sieht man genau, was ein
`#define` wirklich erzeugt – unbezahlbar bei kaputten Makros.

## G8.3 Der Compiler – von C zu Assembler

Jetzt kommt das Herzstück: Der Compiler übersetzt den reinen C-Text in
**Assembler-Code für unsere Architektur**. Aus

```c
unsigned add(unsigned a, unsigned b){ return a + b; }
```

wird RISC-V-Assembler – ungefähr:

```asm
add:
    add  a0, a0, a1      # a0 = a + b  (Argumente in a0/a1, Rückgabe in a0)
    ret                  # Rücksprung
```

Der Compiler muss dabei die **Aufrufkonvention** (ABI) einhalten: Welches Register
hält welches Argument, wo liegt der Rückgabewert, welche Register muss eine Funktion
retten? Genau das legt das Flag `-mabi=ilp32` fest, das in jedem unserer
Build-Skripte steht.

### Optimierung

Der Compiler erzeugt den Assembler nicht naiv, sondern **optimiert** ihn. Die
Stufe bestimmt das `-O`-Flag:

| Flag | Bedeutung | Einsatz im Projekt |
|------|-----------|--------------------|
| `-O0` | keine Optimierung, 1:1-Übersetzung | Debugging |
| `-O1` | moderate Optimierung, schnell übersetzt | **unsere Firmware** |
| `-O2` | aggressiver, längere Übersetzung | typisch für Anwendungen |
| `-Os` | auf **Codegröße** optimiert | wenn BRAM knapp ist |

Unsere Board-Firmware baut mit `-O1` (siehe `build_board.sh`), der RV32IMA-Kern
ohne Zicsr sogar mit `-Os`, weil das 16-KiB-BRAM eng ist.

⚠️ **Falle – die wegoptimierte Warteschleife.** Optimierung darf Code umstellen und
„unnötige" Zugriffe streichen. Bei Hardware-Registern ist das fatal: Eine
Busy-Warteschleife auf `UART_STAT` würde der Compiler als „liest immer dasselbe"
wegwerfen. Darum **muss** jeder Registerzugriff `volatile` sein (siehe
[Kapitel 15.4](15-bare-metal.md)). `volatile` ist die Bremse, die dem Optimierer
sagt: Hände weg von diesen Zugriffen.

## G8.4 Der Assembler – von Text zu Maschinencode

Der Assembler (`as`) übersetzt den Assembler-*Text* in echte **Maschinenbefehle**,
also die 32-Bit-Wörter, die unser RV32I-Kern aus [Kapitel K1](K1-code-rv32i.md)
dekodiert. Aus `add a0, a0, a1` wird das Bitmuster, das der Kern in `K1.3` in
`opcode/rd/f3/rs1/rs2/f7` zerlegt.

Das Ergebnis ist eine **Objektdatei** (`.o`). Sie enthält aber noch *keine*
endgültigen Adressen. Der Assembler weiß nicht, wo `main` am Ende liegt oder an
welche Adresse `_stack_top` fällt – das ist Sache des Linkers. Darum hinterlässt er
an diesen Stellen **Platzhalter** und eine Liste:

- eine **Symboltabelle**: welche Namen definiert diese Datei (`add`, `main`), welche
  braucht sie von außen (`_sbss`, `_stack_top`)?
- **Relozierungen** (relocations): „an dieser Stelle im Code muss später die Adresse
  von Symbol X eingesetzt werden."

💡 **Zwei Welten in einem `.o`.** Eine Objektdatei ist nach **Abschnitten**
(sections) sortiert: `.text` für Code, `.rodata` für Konstanten, `.data` für
initialisierte Globals, `.bss` für uninitialisierte Globals. Diese Namen tauchen
gleich im Linker-Skript wieder auf – sie sind das Scharnier zwischen Compiler und
Linker.

## G8.5 Der Linker – Teile zu einem Ganzen

Der Linker (`ld`) ist der spannendste Schritt. Er bekommt **mehrere** `.o`-Dateien
und macht daraus **eine** ausführbare `.elf`. Drei Aufgaben:

```mermaid
flowchart TB
    subgraph Eingabe
        A["start_main.o<br/>.text .bss"]
        B["board_boot.o<br/>.text .rodata .data .bss"]
    end
    A --> M
    B --> M
    LD["link_mmu.ld<br/>(Bauplan)"] --> M
    M["Linker ld"] --> R1["1. Abschnitte sammeln<br/>alle .text zusammen, alle .data…"]
    R1 --> R2["2. Symbole auflösen<br/>_stack_top, main, _sbss…"]
    R2 --> R3["3. Adressen vergeben<br/>jedes Byte bekommt seinen Platz"]
    R3 --> ELF["firmware.elf"]
```

1. **Abschnitte zusammenfügen.** Alle `.text`-Teile aller `.o` werden zu *einem*
   `.text` verkettet, ebenso `.data`, `.bss` usw.
2. **Symbole auflösen.** `start_main.o` ruft `main` auf – der Linker trägt die echte
   Adresse von `main` aus `board_boot.o` ein. Fehlt ein Symbol, gibt es den
   berüchtigten Fehler `undefined reference to …`.
3. **Adressen vergeben.** Jeder Abschnitt bekommt eine feste Startadresse, und alle
   Platzhalter aus Schritt G8.4 werden mit echten Zahlen gefüllt.

Aber nach **welchen Regeln** vergibt der Linker Adressen? Woher weiß er, dass unser
Code bei `0x00000000` beginnen muss und der Stack ganz oben im RAM sitzt? Das steht
im **Linker-Skript**.

## G8.6 Das Linker-Skript – der Bauplan des Speichers

Das Linker-Skript (`.ld`) ist der Bauplan, nach dem der Linker den Adressraum füllt.
Es hat zwei Hauptteile: **`MEMORY`** (welche Speicherbereiche gibt es?) und
**`SECTIONS`** (welcher Abschnitt kommt wohin?). Sehen wir uns das **echte**
Projekt-Skript `link_mmu.ld` komplett an:

```ld
/* Linker-Script für den MMU-Test: 512 KiB RAM (Platz für 4-KB-ausgerichtete
   Seitentabellen und Scratch-Seiten bei 0x10000/0x11000). */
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

Nur **16 Zeilen** – und sie bestimmen das gesamte Speicherlayout unserer Firmware.
Gehen wir sie durch.

### Der Speicherbereich: `MEMORY`

```ld
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 512K }
```

Hier gibt es *einen* Speicherbereich namens `RAM`, der bei Adresse `0x00000000`
beginnt und `512K` groß ist. `(rwx)` heißt: lesbar, schreibbar, ausführbar. Für den
MMU-Test sind die 512 KiB bewusst so groß gewählt – der Kommentar sagt es: Platz für
„4-KB-ausgerichtete Seitentabellen und Scratch-Seiten bei 0x10000/0x11000".

### Der Einstiegspunkt: `ENTRY`

```ld
ENTRY(_start)
```

`ENTRY` legt das **Einsprungsymbol** fest: `_start`. Das ist exakt das Label aus
unserem `start_main.S` (siehe G8.8). Es sagt dem Linker, welche Funktion der *erste*
auszuführende Code ist – und genau dieses Symbol markiert die ELF als Startpunkt.

### Die Platzierung: `SECTIONS`

```ld
    . = 0x00000000;
    .text   : { *(.text.init) *(.text*) } > RAM
```

Der **Positionszähler** `.` (der Punkt) ist die „aktuelle Adresse". Er wird auf
`0x00000000` gesetzt – dort muss der erste Code liegen, weil unser Kern nach dem
Reset bei PC 0 startet ([Kapitel K1.9](K1-code-rv32i.md): „Beim Reset startet alles
bei PC 0 im Fetch"). Danach füllt der Linker den `.text`-Abschnitt: Zuerst
`*(.text.init)`, dann `*(.text*)`.

📐 **Warum `.text.init` zuerst?** Die Reihenfolge ist Absicht. Unser Startcode steht
in `.section .text.init`, und weil dieser Abschnitt im Skript **als Erstes** genannt
ist, landet `_start` ganz vorn – bei Adresse 0. So trifft der Prozessor nach dem
Reset als allererstes unseren Startup. Ohne diesen Trick könnte `main` oder sonst
etwas vorn liegen, und der Kern spränge ins Leere.

```ld
    .rodata : { *(.rodata*) *(.srodata*) } > RAM
    .data   : { *(.data*) *(.sdata*) } > RAM
```

Direkt hinter dem Code kommen die **Konstanten** (`.rodata`, z. B. String-Literale
wie `"Hallo vom eigenen RISC-V!"`) und die **initialisierten Globals** (`.data`,
z. B. `int zaehler = 42;`). Der Zusatz `.srodata`/`.sdata` sind die „small"-Varianten
für Daten, die RISC-V über das `gp`-Register schnell erreicht. Jeder Abschnitt
schließt mit `> RAM` – er wird in den `RAM`-Bereich gelegt, und `.` wandert
entsprechend weiter.

```ld
    .bss (NOLOAD) : {
        . = ALIGN(4); _sbss = .;
        *(.bss*) *(.sbss*) *(COMMON)
        . = ALIGN(4); _ebss = .;
    } > RAM
```

Der `.bss`-Abschnitt sind die **uninitialisierten Globals** (`int zustand;`). Hier
passiert viel:

- `(NOLOAD)` – dieser Abschnitt belegt zwar *Adressraum*, aber es werden **keine
  Daten** in die Datei geschrieben (dazu gleich die große Falle in G8.9).
- `. = ALIGN(4)` – die aktuelle Adresse wird auf ein **Vielfaches von 4**
  aufgerundet, damit die Wort-Schleife im Startcode sauber arbeitet.
- `_sbss = .` und `_ebss = .` – hier definiert das Skript **zwei Symbole**: Anfang
  und Ende des BSS-Bereichs. Der Startcode braucht genau diese beiden Marken, um zu
  wissen, *welchen* Speicher er nullen muss.

### Der Stackpointer

```ld
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
```

Zum Schluss definiert das Skript das Symbol `_stack_top` als **oberstes Ende des
RAM** (`ORIGIN + LENGTH` = `0x0 + 512K`). Der Stack wächst bei RISC-V **nach unten**,
also setzt man den Stackpointer ganz oben an, und er wandert mit jedem `push` Richtung
kleinerer Adressen. Dieses Symbol holt sich der Startcode gleich als allererstes.

### Das fertige Layout

```mermaid
flowchart TB
    subgraph RAM["RAM: 0x00000000 … 0x00080000 (512K)"]
        direction TB
        T[".text<br/>_start, main, Code<br/>ab 0x0"]
        RO[".rodata<br/>Konstanten, Strings"]
        D[".data<br/>init. Globals"]
        BSS[".bss<br/>_sbss … _ebss<br/>uninit. Globals"]
        FREI["… freier RAM …"]
        STACK["Stack<br/>wächst nach unten ↓<br/>_stack_top = 0x80000"]
    end
    T --> RO --> D --> BSS --> FREI --> STACK
```

## G8.7 Freistehend bauen: `-nostdlib` und `-nostartfiles`

Ein normales C-Programm auf dem PC wird mit der **C-Standardbibliothek** (libc) und
einem versteckten Startup-Objekt (`crt0.o`) gelinkt. Das `crt0` ist es, das in
Wahrheit zuerst läuft: Es richtet den Stack ein, nullt BSS, ruft `main` – und wenn
`main` zurückkehrt, ruft es `exit`. Auf unserem nackten Kern gibt es **nichts
davon**: kein Betriebssystem, keine libc, kein `crt0`. Darum bauen wir
**freistehend** (freestanding). Die entscheidenden Flags stehen in jedem
Build-Skript, hier real aus `build_board.sh`:

```bash
riscv-none-elf-gcc -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_board.ld start_main.S board_boot.c -o board.elf
```

| Flag | Wirkung |
|------|---------|
| `-ffreestanding` | keine Annahme, dass eine Hosting-Umgebung existiert (`main` ist nicht besonders) |
| `-nostdlib` | **keine** Standardbibliothek dazulinken (kein `printf`, `malloc`) |
| `-nostartfiles` | **kein** `crt0.o` – wir liefern den Startcode selbst |
| `-Wl,-T,link_board.ld` | reiche das eigene **Linker-Skript** an den Linker durch |

💡 **Warum ohne libc?** Die libc setzt eine Welt voraus, die es bare-metal nicht
gibt: Datei-Deskriptoren, `brk`/`sbrk` für den Heap, Systemaufrufe an ein OS. Auf
dem nackten Kern würde sie beim ersten `printf` ins Leere greifen. Statt sie
mühsam zu stützen, lassen wir sie weg und bauen die winzigen Teile, die wir
brauchen, selbst (eine `putc`, eine Dezimalausgabe – siehe
[Kapitel 15.5](15-bare-metal.md)).

⚠️ **Folge von `-nostartfiles`.** Wer `crt0` weglässt, **muss** dessen Arbeit selbst
tun: Stack, BSS, `main`-Aufruf. Vergisst man das, steht beim Eintritt in `main` kein
Stackpointer – und der erste Funktionsaufruf stürzt ab. Genau das leistet
`start_main.S`.

## G8.8 Der eigene Startcode `start_main.S`

Hier ist der **echte** Startcode des Projekts – das, was `crt0` sonst täte, in
zehn Zeilen:

```asm
/* Startup für PicoRV32: Stackpointer setzen, .bss nullen, main() aufrufen.
   Das Nullen ist nötig, weil firmware.hex nur die geladenen Abschnitte abdeckt –
   uninitialisierte C-Globals (z. B. Tastaturzustand) wären sonst undefiniert. */
    .section .text.init
    .global _start
_start:
    la   sp, _stack_top
    la   t0, _sbss
    la   t1, _ebss
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  call main
3:  j    3b
```

Drei Aufgaben, und jede hängt direkt am Linker-Skript:

1. **Stack setzen** – `la sp, _stack_top`. Lädt die Adresse des Symbols
   `_stack_top`, das `link_mmu.ld` als `ORIGIN(RAM)+LENGTH(RAM)` definiert hat
   (G8.6). Erst jetzt existiert ein gültiger Stackpointer.
2. **BSS nullen** – die Schleife läuft von `_sbss` bis `_ebss` (beides Symbole aus
   dem Linker-Skript!) und schreibt wortweise `zero` hinein. `bgeu t0, t1, 2f`
   bricht ab, sobald `t0` das Ende erreicht.
3. **`main` rufen** – `call main`. Der Linker hat die echte Adresse von `main`
   eingesetzt (G8.5). `3: j 3b` ist die Endlosschleife danach: `main` kehrt
   bare-metal nie zurück (es gibt kein `exit`).

📐 **Das Zusammenspiel der Symbole.** `start_main.S` *benutzt* vier Symbole, die es
selbst gar nicht definiert: `_stack_top`, `_sbss`, `_ebss` und `main`. Drei davon
kommen aus dem **Linker-Skript**, eines aus `board_boot.c`. Der Linker ist der
Vermittler, der all das in G8.5 zusammenbringt. Startcode und Linker-Skript sind
*ein Paar* – man kann das eine nicht ohne das andere verstehen.

## G8.9 Die reale Falle: `.bss` steht nicht in der `firmware.hex`

Hier ist der subtilste und wichtigste Punkt des ganzen Kapitels. Erinnern wir uns an
den Weg von der ELF zur ladbaren Firmware (aus `build_board.sh`):

```bash
riscv-none-elf-objcopy -O binary board.elf board.bin   # ELF -> rohes Binär
python3 bin2hex.py board.bin firmware.hex              # Binär -> Hex-Wörter
```

Die `firmware.hex` wird ins BRAM eingebettet und ist nach dem Reset der Speicher­
inhalt. Nun die Pointe: Im Linker-Skript steht `.bss (NOLOAD)`. Das heißt, der
`.bss`-Abschnitt **belegt Adressraum, enthält aber keine Daten in der Datei**. In der
`board.bin` und damit in der `firmware.hex` ist für BSS also **nichts** gespeichert –
und was im BRAM an diesen Adressen nach dem Reset steht, ist **undefiniert**
(irgendein Startwert der Block-RAM-Zellen).

```mermaid
flowchart LR
    subgraph ELF["board.elf (beschreibt alles)"]
        t1[".text"] --- r1[".rodata"] --- d1[".data"] --- b1[".bss NOLOAD<br/>nur Adressen"]
    end
    ELF -->|objcopy -O binary| BIN
    subgraph BIN["firmware.hex (nur geladene Daten)"]
        t2[".text"] --- r2[".rodata"] --- d2[".data"]
        gap["⚠ kein .bss!"]
    end
    BIN -->|Reset: ins BRAM| HW["BSS-Adressen = Zufall<br/>→ Startcode MUSS nullen"]
```

Der C-Standard verlangt aber: Jede uninitialisierte globale Variable ist beim
Programmstart **0**. Auf dem PC erledigt das der Loader/`crt0`. Bei uns gibt es keinen
Loader – also **muss der Startcode es tun**. Genau dafür ist die BSS-Null-Schleife in
`start_main.S` (G8.8) da, und genau das sagt der Kommentar in der Datei:

> „Das Nullen ist nötig, weil firmware.hex nur die geladenen Abschnitte abdeckt –
> uninitialisierte C-Globals (z. B. Tastaturzustand) wären sonst undefiniert."

⚠️ **Der gemeine Fehler.** Lässt man die Null-Schleife weg, *läuft die Firmware
meistens trotzdem* – in der Simulation sind BRAM-Zellen oft mit 0 initialisiert, auf
echter Hardware nicht. Dann hat eine globale `int zaehler;` plötzlich einen
Zufallswert, und der Fehler tritt **nur auf dem Board**, nur manchmal, und nur bei
bestimmten Variablen auf. Solche Fehler kosten Stunden. Die Regel lautet darum
hart: *Wer `.bss (NOLOAD)` im Skript hat, muss BSS im Startcode nullen.*

## G8.10 Statisch vs. dynamisch gelinkt

Bisher haben wir **statisch** gelinkt: Alle `.o` werden fest in *eine* ELF
eingebacken, es gibt keine externen Abhängigkeiten zur Laufzeit. Es geht auch anders:

| | statisch | dynamisch |
|---|----------|-----------|
| Bibliotheken | fest einkopiert (`libc.a`) | zur Laufzeit geladen (`libc.so`) |
| Lader nötig? | nein | ja (`ld.so` löst Symbole beim Start) |
| Dateigröße | größer | kleiner (teilt sich `.so`) |
| Bare-Metal | **einzig möglich** | unmöglich (kein Lader, kein OS) |

Für unseren nackten Kern ist die Frage gar keine: Es gibt keinen dynamischen Lader,
keine `.so`-Dateien, kein Dateisystem beim Boot – also **immer statisch**.

💡 **Bezug Linux.** Auch im Linux-Teil taucht das wieder auf: Das allererste
Userspace-Programm, das der Kernel startet (`/init`), wird **statisch** gelinkt. Es
läuft, *bevor* irgendein Lader oder eine gemeinsame Bibliothek verfügbar ist – ein
dynamisch gelinktes `/init` fände seine `libc.so` nicht und der Kernel würde mit
Panik abbrechen. Der ganze Weg vom C-Quelltext bis zum fertigen Kernel-Image mit
statischem `/init` ist Thema von [Kapitel S8](S8-linux-build-make-detail.md).

## G8.11 Die drei Linker-Skripte des Projekts

Dass das Linker-Skript zur **echten RAM-Größe** passen muss, zeigt sich daran, dass
unser Projekt *drei* nahezu identische Skripte hat – sie unterscheiden sich nur in der
`LENGTH`:

| Skript | `LENGTH` | wofür |
|--------|----------|-------|
| `link_board.ld` | 16K | Board-Boot-Firmware, 16-KiB-Boot-BRAM |
| `link_m9.ld` | 128K | M9-Boot-Firmware, 128-KiB-BRAM |
| `link_mmu.ld` | 512K | MMU-Test, Platz für Seitentabellen |

Der Aufbau (MEMORY, SECTIONS, `.text.init` zuerst, BSS mit `_sbss`/`_ebss`,
`_stack_top` oben) ist in allen drei **gleich** – nur die Größe des `RAM`-Bereichs
ändert sich.

⚠️ **Falle (real).** Nimmt man das falsche Skript, landet `_stack_top` außerhalb des
echten Speichers. Setzt `link_mmu.ld` (512K) den Stack auf `0x80000`, das BRAM ist
aber nur 16K groß, dann zeigt der Stackpointer ins Nichts – der erste Funktionsaufruf
schreibt in nicht existierenden Speicher, und die Firmware stürzt sofort ab. Jede
Firmware braucht darum ihr **passendes** Linker-Skript. Vergleiche die gleiche Warnung
in [Kapitel 15.3](15-bare-metal.md).

## G8.12 Die ganze Kette an einem Beispiel

Fügen wir alles zusammen. So entsteht aus `start_main.S` + `board_boot.c` die
`firmware.hex` (real aus `build_board.sh`):

```bash
# 1. Präprozessor + Compiler + Assembler + Linker in einem Aufruf (freistehend)
riscv-none-elf-gcc -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_board.ld start_main.S board_boot.c -o board.elf
# 2. ELF -> rohes Binär (nur die geladenen Abschnitte, .bss fällt weg!)
riscv-none-elf-objcopy -O binary board.elf board.bin
# 3. Binär -> Hex-Wörter fürs BRAM ($readmemh)
python3 bin2hex.py board.bin firmware.hex
```

```mermaid
flowchart LR
    SA["start_main.S"] --> GCC
    CC["board_boot.c"] --> GCC
    LD["link_board.ld"] -.-> GCC
    GCC["gcc<br/>cpp→cc1→as→ld"] --> ELF["board.elf"]
    ELF -->|objcopy| BIN["board.bin"]
    BIN -->|bin2hex.py| HEX["firmware.hex"]
    HEX -->|ins BRAM| CPU["eigener RISC-V"]
```

Der eine `gcc`-Aufruf durchläuft intern alle vier Stufen aus G8.1. Das
Linker-Skript steuert den letzten, der `objcopy` wirft `.bss` raus (G8.9), und
`bin2hex.py` macht daraus die Hex-Wörter, die der Kern nach dem Reset als sein eigenes
Programm vorfindet.

## G8.13 Zusammenfassung

- Die **Übersetzungskette** hat vier Stufen: Präprozessor (`.c`→`.i`), Compiler
  (`.i`→`.s`), Assembler (`.s`→`.o`), Linker (`.o…`→`.elf`).
- Der **Compiler** übersetzt C nach Assembler und **optimiert** (`-O1` im Projekt);
  `volatile` schützt Registerzugriffe vor der Optimierung.
- Der **Assembler** macht echten Maschinencode, lässt aber Adressen als Platzhalter
  mit Symboltabelle und Relozierungen.
- Der **Linker** fügt Abschnitte zusammen, löst Symbole auf und vergibt Adressen –
  nach dem **Linker-Skript**.
- Das **Linker-Skript** (`link_mmu.ld`) legt mit `MEMORY`/`SECTIONS` fest: Code bei
  `0x0` (`.text.init` zuerst), `.bss` mit `_sbss`/`_ebss`, `_stack_top` oben.
- **Freistehend** (`-nostdlib -nostartfiles`): keine libc, kein `crt0`; der eigene
  Startcode `start_main.S` setzt Stack, nullt BSS, ruft `main`.
- **Die Falle:** `.bss (NOLOAD)` steht **nicht** in der `firmware.hex` – der
  Startcode **muss** BSS selbst nullen, sonst Zufallswerte auf echter Hardware.
- **Statisch** gelinkt ist bare-metal Pflicht; auch Linux' `/init` ist statisch
  ([Kapitel S8](S8-linux-build-make-detail.md)).

Damit ist der Weg vom C-Code zum lauffähigen Programm vollständig – das Handwerkszeug
für jede Firmware, die wir auf den eigenen RISC-V bringen.

---

*Weiter mit [Kapitel 15 – Bare-Metal-Programmierung des Kerns](15-bare-metal.md).*
