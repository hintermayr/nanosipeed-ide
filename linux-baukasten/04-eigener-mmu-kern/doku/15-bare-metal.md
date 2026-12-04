# Kapitel 15 – Bare-Metal-Programmierung des Kerns

Unser Prozessor läuft – jetzt muss er *Programme* ausführen. „Bare-Metal" heißt:
Programmieren **ohne Betriebssystem, ohne Standardbibliothek**, direkt auf der
nackten Hardware. Dieses Kapitel zeigt, wie das geht – es ist die Grundlage für die
Firmware (SBI) in [Kapitel 16](16-sbi.md).

## 15.1 Was „kein Betriebssystem" bedeutet

Normale C-Programme verlassen sich auf vieles: `printf`, `malloc`, einen
Startup-Code, der `main()` aufruft, einen Stack, der schon steht. All das stellt
sonst das Betriebssystem bzw. die C-Bibliothek bereit. Bare-Metal gibt es **nichts
davon**. Wir müssen:
- selbst dafür sorgen, dass der **Stack** steht,
- selbst **nach `main()` springen**,
- jede **Ein-/Ausgabe** selbst machen (direkt auf die UART-Register),
- auf `malloc`, `printf` & Co. **verzichten** (oder sie minimal selbst bauen).

## 15.2 Der Startup-Code (`start.S`)

Nach dem Reset beginnt die CPU bei Adresse 0. Dort muss der erste Code stehen, der
das Nötigste einrichtet. Das ist ein winziges Assembler-Stück:

```asm
    .section .text.init      # kommt an den Anfang (Adresse 0)
    .global _start
_start:
    la   sp, _stack_top      # 1. Stackpointer setzen
    la   t0, _sbss           # 2. den BSS-Bereich (uninit. Globals) nullen
    la   t1, _ebss
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  call main                # 3. nach main() springen
3:  j    3b                  # main kehrt nie zurück
```

Drei Aufgaben: **Stack setzen**, **BSS nullen**, **`main` aufrufen**. Danach läuft
C-Code.

💡 **Hintergrund – warum BSS nullen?** Uninitialisierte globale Variablen (`int
zaehler;`) müssen laut C-Standard 0 sein. Das Betriebssystem täte das sonst; bare-
metal müssen wir es selbst. Vergisst man es, enthalten solche Variablen Zufallswerte
– ein subtiler, gemeiner Fehler.

## 15.3 Das Linker-Skript (`link.ld`) – wohin kommt was?

Der Compiler erzeugt Code und Daten, aber *wohin im Speicher* kommen sie? Das legt
das **Linker-Skript** fest. Es definiert die Speicherbereiche und ordnet die
Programmabschnitte zu:

```
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 16K }
SECTIONS {
    . = 0x00000000;
    .text   : { *(.text.init) *(.text*) } > RAM   # Code
    .rodata : { *(.rodata*) } > RAM                # Konstanten
    .data   : { *(.data*) } > RAM                  # initialisierte Globals
    .bss    : { _sbss = .; *(.bss*) _ebss = .; } > RAM  # uninit. Globals
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);        # Stack oben
}
```

- `.text` bei Adresse 0 (dort startet die CPU),
- der **Stack** wächst von oben nach unten (`_stack_top` am Ende des RAM),
- `_sbss`/`_ebss` markieren den BSS-Bereich, den `start.S` nullt.

⚠️ **Falle (real).** Das Linker-Skript muss zur **tatsächlichen RAM-Größe** passen.
Setzt man `LENGTH=512K`, aber das BRAM ist nur 16K groß, landet der Stackpointer
außerhalb des echten Speichers → Absturz. Jede Firmware hat darum ihr passendes
Linker-Skript (`link_board.ld` = 16K, `link_mmu.ld` = 512K).

## 15.4 Ein- und Ausgabe: direkt auf die Register

Ohne `printf` schreibt man Zeichen, indem man direkt in das UART-Senderegister
schreibt (die Adresse aus der Speicherkarte):

```c
#define UART_TX   (*(volatile unsigned*)0x02000008)
#define UART_STAT (*(volatile unsigned*)0x0200000C)

void putc(char c){
    while (UART_STAT & 1) { }     // warten, bis Sender frei (Bit0 = busy)
    UART_TX = (unsigned char)c;   // Zeichen senden
}
void puts(const char* s){ while (*s) putc(*s++); }
```

💡 **Hintergrund – `volatile`.** Das Schlüsselwort `volatile` sagt dem Compiler:
„Diese Speicherstelle kann sich außerhalb deiner Kontrolle ändern, optimiere
Zugriffe darauf nicht weg." Ohne `volatile` könnte der Compiler z. B. die
Busy-Warteschleife „wegoptimieren", weil er nicht sieht, dass die Hardware
`UART_STAT` ändert. Bei Hardware-Registern ist `volatile` Pflicht.

## 15.5 Zahlen ausgeben ohne Bibliothek

`printf("%d")` gibt es nicht. Eine Dezimalausgabe baut man selbst:
```c
void putd(unsigned v){
    char b[10]; int n = 0;
    if (!v) { putc('0'); return; }
    while (v) { b[n++] = '0' + v % 10u; v /= 10u; }   // Ziffern rückwärts
    while (n) putc(b[--n]);                            // und wieder vorwärts
}
```
Hier nutzen wir `%` und `/` – was nur geht, weil der Kern die **M-Extension** hat
([Kapitel 8](08-m-extension.md)). Auf dem reinen RV32I-Kern (M1) musste man sogar
das umgehen.

## 15.6 Der Build einer Firmware

So entsteht aus C + Startup eine ladbare Firmware:
```bash
# 1. kompilieren + linken (bare-metal)
riscv-none-elf-gcc -march=rv32ima_zicsr -mabi=ilp32 -O1 \
    -ffreestanding -nostdlib -nostartfiles \
    -Wl,-T,link_board.ld start.S firmware.c -o firmware.elf
# 2. in rohes Binärformat
riscv-none-elf-objcopy -O binary firmware.elf firmware.bin
# 3. in Hex-Worte für $readmemh
python3 bin2hex.py firmware.bin firmware.hex
```
Die `firmware.hex` wird beim Bitstream-Bau ins BRAM eingebettet (oder in der
Simulation geladen). Damit startet der Kern nach dem Reset direkt unsere Firmware.

## 15.7 Inline-Assembler: wenn C nicht reicht

Manches geht nur in Assembler – z. B. ein CSR schreiben oder ein `ecall` auslösen.
Dafür gibt es **Inline-Assembler** in C:
```c
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))
CSRW(mtvec, (unsigned)&handler);   // mtvec = Adresse des Trap-Handlers
```
Das brauchen wir ständig in der SBI: CSRs setzen, Traps behandeln, `mret` ausführen.
Inline-Assembler ist die Brücke zwischen bequemem C und der nackten Hardware.

## 15.8 Ein vollständiges Mini-Beispiel

Alles zusammen – eine Firmware, die „Hallo" sagt und dann blinkt (konzeptionell):
```c
#define GPIO (*(volatile unsigned*)0x02000000)
void main(void){
    puts("Hallo vom eigenen RISC-V!\n");
    unsigned i = 0;
    for (;;){
        GPIO = i++ & 0x3F;        // LEDs zählen
        for (volatile int d = 0; d < 1000000; d++){}  // grobe Verzögerung
    }
}
```
Genau so sind unsere Board-Testprogramme (`board_boot.c`, `board_sdram.c`) gebaut –
nur mit mehr Prüfungen.

## 15.9 Zusammenfassung

- **Bare-Metal** = kein OS, keine libc: Stack, Startup und I/O macht man selbst.
- **`start.S`** setzt Stack, nullt BSS, ruft `main()`.
- Das **Linker-Skript** legt fest, *wohin* Code/Daten/Stack kommen (muss zur
  RAM-Größe passen!).
- **I/O** per direktem Zugriff auf Hardware-Register – immer **`volatile`**.
- `printf`/`malloc` fehlen; einfache Varianten baut man selbst (Dezimalausgabe
  nutzt die M-Extension).
- **Inline-Assembler** schlägt die Brücke zu CSRs, Traps und `ecall`.

Mit diesem Handwerkszeug können wir die eigentliche Firmware bauen: die **SBI**, das
Bindeglied zwischen Hardware und Betriebssystem.

---

*Weiter mit [Kapitel 16 – SBI: die Firmware-Schnittstelle (M8/M9b.4)](16-sbi.md).*
