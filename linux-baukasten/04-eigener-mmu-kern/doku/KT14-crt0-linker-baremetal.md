# KT14 – Bare-metal-Startup: `crt0.S` und das Linker-Skript

Bevor `main()` läuft, muss jemand den Prozessor in einen brauchbaren Zustand bringen: Stack
anlegen, den Global Pointer setzen, bei Adresse 0 starten. Das ist der **Startup-Code**
`crt0.S`. Dieser Anhang erklärt ihn Zeile für Zeile – inklusive des Bugs, der das Projekt am
meisten Nerven gekostet hat.

## KT14.1 – Warum es überhaupt Startup-Code braucht

Ein bare-metal-Programm (ohne Betriebssystem) startet „nackt": Der Prozessor springt nach dem
Reset auf eine feste Adresse (bei uns **0**) und führt aus, was dort liegt. Es gibt keinen
Loader, der den Stack setzt oder Register initialisiert. Genau das macht `crt0.S` – das `c`
steht für *C runtime*, `rt0` für „die allererste Stufe".

## KT14.2 – `crt0.S` komplett

```asm
# crt0.S – minimaler Startup. _start MUSS bei Adresse 0 liegen (Boot-PC).
.section .text.init
.globl _start
_start:
.option push
.option norelax              # der gp-Ladebefehl darf NICHT gp-relaxt werden
    la   gp, __global_pointer$   # Global Pointer setzen  (siehe KT14.3!)
.option pop
    li   sp, 0x2000          # Stackpointer: 8 KiB BRAM, wächst nach unten
    call main                # ins C-Programm springen
1:  j    1b                  # danach: für immer anhalten
```

- **`.section .text.init` + `_start` bei 0:** Das Linker-Skript legt diesen Abschnitt an den
  Anfang, damit der Boot-PC (Adresse 0) genau hier landet.
- **`li sp, 0x2000`:** Der Stack beginnt oben im 8-KiB-BRAM und wächst nach unten. Ohne das
  würde jede C-Funktion mit Lokalvariablen ins Leere schreiben.
- **`call main`:** Sprung ins C-Programm. Kommt `main` je zurück, fängt die Endlosschleife
  `1: j 1b` den Kern ab (es gibt kein OS, zu dem man zurückkönnte).

## KT14.3 – Der teuerste Bug: der Global Pointer

Die unscheinbarste Zeile – `la gp, __global_pointer$` – ist die wichtigste. Hier die
Geschichte dahinter:

Der Compiler legt **kleine** (auch `const`-)Arrays in die Sektionen `.sdata`/`.sbss` („small
data") und greift darauf **gp-relativ** zu: `lw rd, offset(gp)`. Das spart Befehle (eine
12-Bit-Verschiebung statt einer vollen 32-Bit-Adresse). Aber: **Ist `gp` nicht gesetzt**
(also 0), landen diese Zugriffe bei Adresse 0 – mitten im **Programmcode** – und lesen Müll:

```
Beispiel: ein const-Array liest statt seiner Daten den Opcode 0x00000013 (= NOP)!
```

Symptom: Das Netz rechnet völligen Unsinn, obwohl der Code „richtig" aussieht. Die Ursache war
ein nicht initialisierter `gp`. Die Heilung ist die eine `la gp, __global_pointer$`-Zeile –
und das `.option norelax` drumherum, damit der Linker diesen einen Ladebefehl nicht „wegoptimiert"
(gp-relaxt), bevor `gp` überhaupt existiert.

> ⚠️ **Lehre fürs Leben:** Wenn ein bare-metal-Programm „zufälligen" Unsinn rechnet, obwohl die
> Logik stimmt, verdächtige zuerst `gp`, `sp` und das Daten-Layout – nicht den Algorithmus.

## KT14.4 – Das Linker-Skript

Das Linker-Skript (`link_board.ld` bzw. `-Ttext=0` in der Co-Sim) bestimmt, **wo** was im
Speicher liegt. Minimal:

```ld
ENTRY(_start)
SECTIONS {
  . = 0x0;                       /* alles ab Adresse 0 (Boot-PC) */
  .text : { *(.text.init) *(.text*) }   /* Code, _start zuerst */
  .rodata : { *(.rodata*) }             /* Konstanten */
  __global_pointer$ = . + 0x800;        /* gp zeigt in die Mitte von sdata */
  .sdata : { *(.sdata*) }               /* "small data" (gp-relativ) */
  .data  : { *(.data*) }
  .bss   : { *(.sbss*) *(.bss*) }       /* nullinitialisiert */
}
```

Zwei Dinge sind kritisch: `.text.init` (mit `_start`) **muss** bei 0 liegen, und
`__global_pointer$` wird so gesetzt, dass es mittig in `.sdata` zeigt (so deckt die
±2-KiB-Verschiebung möglichst viele Variablen ab).

## KT14.5 – Der Compiler-Aufruf und die `rv32im`-Lehre

```bash
riscv-none-elf-gcc -march=rv32im -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Ttext=0 -I. crt0.S cnn_test.c -o cnn_test.elf
```

- **`-nostdlib -nostartfiles`:** keine Standardbibliothek, kein eingebauter Startup – wir
  bringen `crt0.S` selbst mit.
- **`-ffreestanding`:** „es gibt kein OS" – der Compiler nimmt nichts an.
- **`-march=rv32im`:** Das `m` (Multiply) ist **Pflicht**, sobald `variable × variable`
  vorkommt (jedes Punktprodukt!). Ohne `m` ruft gcc eine Software-Multiplikation `__mulsi3`
  auf – die aber in `-nostdlib` **fehlt** → Linkfehler oder, schlimmer, stiller Absturz. Die
  NPU-Co-Sim-Programme brauchen daher immer mindestens `rv32im` (für das Board mit CSR:
  `rv32ima_zicsr`).

## KT14.6 – Vom ELF zum BRAM-Hex

```bash
riscv-none-elf-objcopy -O binary cnn_test.elf cnn_test.bin   # reine Bytes
python3 bin2hex.py cnn_test.bin cnn_test.hex                 # ein 32-Bit-Wort je Zeile (hex)
```

`bin2hex.py` schreibt je ein 32-Bit-Wort pro Zeile – genau das Format, das `$readmemh` ins
BRAM lädt ([KT13](KT13-cosim-testbench-innen.md), [T3](T3-prozessor-architektur.md)). Damit
schließt sich der Kreis: C → ELF → Binär → Hex → BRAM → der Kern führt es aus.

> 🦣 **Die Lehre dieses Anhangs.** Bare-metal heißt: Man ist selbst der Loader. Vier Zeilen
> Assembler (gp, sp, call, halt) und ein kleines Linker-Skript genügen – aber jede davon muss
> stimmen. Der nicht gesetzte Global Pointer ist der Klassiker, der stundenlang „unmöglichen"
> Unsinn produziert. Und `-march=rv32im` ist keine Kür, sondern Pflicht, sobald man
> multipliziert.
