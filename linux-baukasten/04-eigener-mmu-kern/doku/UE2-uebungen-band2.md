# UE2 – Übungen, Aufgaben und Lösungen (Band 2)

Dieses Übungskapitel begleitet **Band 2 – „Ich baue ein Betriebssystem Linux für
meinen FPGA-Prozessor"**. Es ist zum *Selbstprüfen* gedacht: Lies zuerst nur den
**Aufgabe**-Block, arbeite selbst (rechne, schreibe Code, zeichne das Speicherbild)
und klappe erst danach den **Lösung**-Block auf. Jede Lösung zeigt den
**Begründungs- oder Rechenweg**, nicht bloß das Ergebnis.

Die Aufgaben sind nach Themen gruppiert und innerhalb jeder Gruppe von
**leicht → mittel → anspruchsvoll** sortiert. Die 💡-Hinweise verweisen auf das
Kapitel, in dem der Stoff ausführlich steht. Mindestens drei Aufgaben verlangen
**echten Code** (Kernelmodul, MMIO-Funktion in C, Linker-Script, Kontextwechsel);
dort ist die Musterlösung ein vollständiger, kompilierbarer Ausschnitt.

> **So arbeitest du.** Papier neben die Tastatur. Bei Code-Aufgaben erst selbst
> tippen, dann vergleichen – die Musterlösung ist *eine* richtige Form, nicht die
> einzige. Fehlermeldungen sind Teil des Lernens: wenn dein Linker „region `ram`
> overflowed" sagt, hast du gerade Aufgabe 1 verstanden.

---

## Gruppe A – Bare-Metal: Linker-Script und Startup

💡 Stoff: [15 – Bare-Metal](15-bare-metal.md), [S12 – Bare-Metal-Workflow](S12-bare-metal-workflow.md),
[CP1 – C hardwarenah](CP1-c-hardwarenah-grundlagen.md).

### A.1 – Die vier Sektionen zuordnen *(leicht)*

**Aufgabe.** Ordne jede der folgenden C-Zeilen der Sektion zu, in der ihr Inhalt
im ELF landet: `.text`, `.rodata`, `.data`, `.bss`. Begründe kurz.

```c
int zaehler = 0;                 // (a)
int schwelle = 42;               // (b)
const char *name = "FPGA";       // (c)
void blink(void) { /* ... */ }   // (d)
static char puffer[4096];        // (e)
```

**Lösung.**

| Zeile | Sektion | Begründung |
|-------|---------|------------|
| (a) `zaehler = 0` | `.bss` | Globale Variable, mit **Null** initialisiert → braucht keinen Platz im Image, nur eine Größenangabe. |
| (b) `schwelle = 42` | `.data` | Globale Variable mit **Nicht-Null**-Wert → der Wert `42` muss im Image stehen. |
| (c) `"FPGA"` | `.rodata` | Der String-Inhalt ist konstant → schreibgeschützte Daten. Der *Zeiger* `name` selbst liegt (initialisiert) in `.data`. |
| (d) `blink` | `.text` | Ausführbarer Maschinencode. |
| (e) `puffer[4096]` | `.bss` | Uninitialisiert → 4 KiB nur als Reservierung, nicht als Nullbytes im Image. |

**Kernaussage:** `.bss` kostet **keinen** Platz in der `.bin`-Datei, nur im RAM zur
Laufzeit. Genau deshalb muss `start.S` die `.bss` selbst nullen – im Image steht
dort nichts, was man laden könnte.

### A.2 – Image-Größe gegen RAM-Größe rechnen *(mittel)*

**Aufgabe.** Ein Programm hat `.text` = 18 KiB, `.rodata` = 2 KiB, `.data` = 1 KiB,
`.bss` = 100 KiB, und du willst 64 KiB Stack. Der Bare-Metal-RAM (hier: ein Block
im SDRAM) ist 256 KiB groß.

1. Wie groß ist die `.bin`-Datei, die geladen wird?
2. Wie viel RAM belegt das Programm zur Laufzeit?
3. Passt es? Wie viel Luft bleibt?

**Lösung.**

*(1) Image-Größe* = alles, was tatsächlich Bytes im Image hat. `.bss` und Stack
sind nur Reservierungen und stehen **nicht** im Image:

```
.text + .rodata + .data = 18 + 2 + 1 = 21 KiB  → die .bin ist 21 KiB groß
```

*(2) RAM zur Laufzeit* = Image-Teile im RAM **plus** `.bss` **plus** Stack:

```
21 KiB (text/rodata/data) + 100 KiB (.bss) + 64 KiB (Stack) = 185 KiB
```

*(3)* `256 − 185 = 71 KiB` frei. Es passt. Die 71 KiB sind der Puffer für Heap,
tiefere Rekursion o. ä. – wird der Stack größer als gedacht, wächst er nach unten in
diese Reserve (bzw. in die `.bss`, wenn man das Layout falsch legt → genau der Fehler
aus A.3).

### A.3 – Linker-Script und `start.S` schreiben *(anspruchsvoll)*

**Aufgabe.** Schreibe (a) ein minimales Linker-Script für einen Kern mit RAM ab
`0x8000_0000`, Länge 256 KiB, und (b) den passenden `start.S`, der den Stack an das
**obere** Ende des RAM setzt, die `.bss` nullt und nach `main` springt. Das Script
muss die Symbole bereitstellen, die `start.S` dafür braucht.

**Lösung.**

*(a) `link.ld`* – wir definieren einen Speicherbereich, legen die Sektionen der
Reihe nach ab und exportieren die Grenzen als Symbole:

```
/* link.ld */
OUTPUT_ARCH(riscv)
ENTRY(_start)

MEMORY
{
    ram (rwxa) : ORIGIN = 0x80000000, LENGTH = 256K
}

SECTIONS
{
    .text : {
        *(.text.init)      /* _start zuerst, damit es auf 0x80000000 liegt */
        *(.text .text.*)
    } > ram

    .rodata : { *(.rodata .rodata.*) } > ram

    .data : {
        *(.data .data.*)
    } > ram

    .bss : {
        __bss_start = .;   /* Symbol: Anfang von .bss */
        *(.bss .bss.*)
        *(COMMON)
        __bss_end = .;     /* Symbol: Ende von .bss  */
    } > ram

    /* Stack-Spitze = oberes RAM-Ende (ORIGIN + LENGTH) */
    __stack_top = ORIGIN(ram) + LENGTH(ram);
}
```

*(b) `start.S`* – die `.text.init`-Sektion sorgt (per Script) dafür, dass `_start`
ganz vorn liegt. Reihenfolge: Stack setzen → `.bss` nullen → `main` aufrufen →
Endlosschleife, falls `main` je zurückkehrt:

```asm
# start.S
    .section .text.init
    .globl _start
_start:
    # 1) Stackpointer auf das obere RAM-Ende (vom Linker gelieferte Adresse)
    la      sp, __stack_top

    # 2) .bss nullen:  for (p = __bss_start; p < __bss_end; p++) *p = 0;
    la      t0, __bss_start
    la      t1, __bss_end
1:  bgeu    t0, t1, 2f          # fertig, wenn t0 >= t1
    sw      zero, 0(t0)         # *(uint32_t*)t0 = 0
    addi    t0, t0, 4
    j       1b
2:
    # 3) nach C springen
    call    main

    # 4) main darf nicht zurückkehren – falls doch, parken
3:  wfi
    j       3b
```

**Begründung der drei Schritte.** Vor Schritt 1 ist `sp` undefiniert – jeder
Funktionsaufruf, der etwas auf den Stack legt, würde irgendwohin schreiben. Schritt 2
ist nötig, weil C-Programme sich darauf verlassen, dass nullinitialisierte Globale
*wirklich* null sind; im Image stehen aber keine Nullbytes (siehe A.1). Schritt 4
fängt den Fall ab, dass `main` ein `return` ausführt: ohne Betriebssystem gibt es
kein „Prozessende", also halten wir die CPU in `wfi` an.

💡 Warum `-nostdlib -ffreestanding`? Siehe Lösung zu A.4.

### A.4 – Warum `-nostdlib` und `-ffreestanding`? *(mittel)*

**Aufgabe.** Erkläre, was jeweils passiert (oder schiefgeht), wenn du diese beiden
Flags **weglässt**, und baue die Kompilierzeile für `start.S` + `main.c` zu `kern.bin`
zusammen.

**Lösung.**

`-ffreestanding` sagt dem Compiler: es gibt **keine Hosted-Umgebung**. Dann darf er
nicht mehr annehmen, dass z. B. `main` wie üblich von der C-Runtime aufgerufen wird,
und ersetzt eine `for`-Schleife, die wie `memcpy` aussieht, auch nicht mehr durch
einen `call memcpy` – denn `memcpy` gäbe es ja gar nicht.

`-nostdlib` sagt dem **Linker**: binde **nicht** `crt0`/`libc`/`libgcc`-Startup dazu.
Ohne das Flag zieht der Linker sein eigenes `_start` hinein, das eine
Betriebssystem-Umgebung erwartet (argc/argv, `exit`, …) – auf Bare Metal stürzt das
sofort ab oder kollidiert mit unserem eigenen `_start` (Symbol doppelt definiert).

Kompilierzeile:

```bash
riscv32-unknown-elf-gcc \
    -march=rv32ima -mabi=ilp32 \
    -ffreestanding -nostdlib -O2 -g \
    -T link.ld \
    start.S main.c \
    -o kern.elf

riscv32-unknown-elf-objcopy -O binary kern.elf kern.bin
```

Das `objcopy` wirft die ELF-Metadaten weg und lässt die **rohen Sektionsbytes** übrig –
genau die 21 KiB aus A.2, die die Firmware ins SDRAM lädt.

---

## Gruppe B – SBI: die M-Mode-Runtime

💡 Stoff: [16 – SBI](16-sbi.md), [K2 – Code SBI](K2-code-sbi.md),
[V4 – SBI-Aufruf im Detail](V4-sbi-aufruf-detail.md).

### B.1 – Was leistet SBI? *(leicht)*

**Aufgabe.** Nenne drei Dienste, die die SBI dem S-Mode-Kernel bereitstellt, und
sage für jeden in einem Satz, warum der Kernel ihn nicht einfach selbst per MMIO
erledigt.

**Lösung.**

| Dienst | Was | Warum nicht direkt |
|--------|-----|--------------------|
| Konsole (`putchar`) | Ein Zeichen auf die UART ausgeben | Die UART-Basisadresse und ihr Protokoll sind board-spezifisch; der Kernel bliebe portabel, wenn die M-Mode-Runtime das kapselt. |
| Timer (`set_timer`) | Nächsten Timer-Interrupt programmieren | Das `mtimecmp`-Register des CLINT ist **nur im M-Mode** zugänglich; der S-Mode-Kernel *kann* es gar nicht schreiben. |
| IPI / Start-HART | Anderen Kern wecken | Betrifft M-Mode-Zustand (`mip.MSIP`), den der S-Mode nicht direkt setzen darf. |

Der rote Faden: SBI ist die **Firmware-Schicht unter dem Kernel**, so wie BIOS/UEFI
auf dem PC. Sie macht genau die Dinge, die höchste Privilegstufe brauchen.

### B.2 – Einen `ecall` von Hand aufsetzen *(mittel)*

**Aufgabe.** Der Kernel will das Zeichen `'A'` (0x41) über die SBI-Konsole ausgeben.
Der Aufruf ist `sbi_console_putchar` mit **EID = 0x01**, **FID = 0x00**, Zeichen in
`a0`. Schreibe die Assembler-Sequenz und erkläre, in welchem Register EID und FID
stehen und was `ecall` auslöst.

**Lösung.**

Konvention: **`a7` = EID** (Extension ID), **`a6` = FID** (Function ID), Argumente
ab **`a0`**. `ecall` löst eine **Environment-Call-Exception** aus; da der Kernel im
S-Mode läuft, landet die Ausführung im **M-Mode**-Trap-Handler der SBI-Firmware
(`mcause` = „ecall from S-mode").

```asm
    li      a0, 0x41        # Argument: das Zeichen 'A'
    li      a6, 0x00        # FID  = 0  (console_putchar)
    li      a7, 0x01        # EID  = 1  (Legacy-Konsole)
    ecall                   # -> Sprung in die M-Mode-Runtime
    # Rückkehr: a0 = Fehlercode (0 = ok), a1 = Rückgabewert
```

Ablauf Schritt für Schritt: CPU wechselt nach M-Mode, sichert PC in `mepc`, springt
zu `mtvec`. Die Firmware liest `a7`/`a6`, erkennt „Konsole, putchar", holt das
Zeichen aus `a0`, schreibt es in das UART-Sende-Register (MMIO), und kehrt mit
`mret` zurück – die CPU setzt bei `mepc + 4` im S-Mode fort.

### B.3 – Warum eine M-Mode-Runtime statt direktem MMIO im S-Mode? *(anspruchsvoll)*

**Aufgabe.** Ein Student fragt: „Mein Kernel läuft doch eh privilegiert – warum
nicht die UART und den Timer direkt im S-Mode ansteuern und das SBI-Geraffel
weglassen?" Gib drei technisch stichhaltige Gründe.

**Lösung.**

1. **Hardware-Zugriffsrechte.** `mtime`/`mtimecmp` und die Interrupt-Delegation
   (`mideleg`, `medeleg`) liegen in **M-Mode-CSRs**. Der S-Mode kann `mtimecmp` nicht
   schreiben – ohne eine M-Mode-Runtime gäbe es gar keinen periodischen Timer-Tick,
   also keinen Scheduler. Das ist kein Komfort, sondern eine Architekturgrenze.

2. **Portabilität / ABI.** SBI ist ein **stabiles Binär-Interface**. Derselbe
   Linux-Kernel bootet auf unserem FPGA-SoC *und* auf QEMU *und* auf echtem Silizium,
   solange jeweils eine SBI-Firmware (OpenSBI, oder unsere Mini-Runtime) die
   board-spezifischen Adressen kapselt. Direkter MMIO-Zugriff würde den Kernel an
   *unsere* Adressen festnageln.

3. **Trennung von Fehlern und Rechten.** Fehlertraps, Soft-Reset, das Starten
   weiterer HARTs (SMP) brauchen M-Mode. Die Runtime ist eine kleine, auditierbare
   Schicht; ein Fehler im großen Kernel reißt nicht gleich die unterste Ebene mit.

Analogie: SBI ist für RISC-V-Linux das, was auf x86 das BIOS/UEFI + ACPI ist – die
dünne Schicht, die „wo liegt die Konsole, wie ticke ich die Zeit" beantwortet, damit
der Kernel generisch bleiben kann.

---

## Gruppe C – Boot-Chain und Device-Tree

💡 Stoff: [17 – Boot-Chain](17-boot-chain.md), [V8 – Boot-Vorgang im Detail](V8-boot-vorgang-detail.md).

### C.1 – Reihenfolge der Boot-Schritte *(leicht)*

**Aufgabe.** Bringe diese Ereignisse in die richtige Reihenfolge und sage, in
welchem Privilegmodus der Kernel **nach** dem Sprung läuft:
(A) Sprung zum Kernel-Entry, (B) Firmware/SBI initialisiert UART und Timer,
(C) Kernel-Image und DTB ins SDRAM kopieren, (D) CPU startet im M-Mode im ROM/BRAM.

**Lösung.**

Reihenfolge: **D → B → C → A**.

```
D  CPU startet im M-Mode, PC zeigt ins Boot-ROM/BRAM
B  SBI-Firmware richtet Konsole, Timer, Trap-Delegation ein
C  Firmware legt Kernel-Image und DTB an feste SDRAM-Adressen
A  Firmware setzt a0=hartid, a1=DTB-Adresse und springt (mret) nach S-Mode
```

Nach dem Sprung läuft der Kernel im **S-Mode** (Supervisor). Die Firmware hat per
`mret` von M- nach S-Mode heruntergeschaltet und dabei die beiden
Übergabe-Argumente in `a0`/`a1` abgelegt – das ist die RISC-V-Boot-Konvention.

### C.2 – Kernel + DTB im SDRAM platzieren *(mittel)*

**Aufgabe.** SDRAM beginnt bei `0x8000_0000`. Die Firmware lädt den Kernel nach
`0x8020_0000` und will den DTB **hinter** dem Kernel-Image ablegen. Der Kernel ist
3,0 MiB groß. (a) An welche Adresse legst du den DTB sinnvoll? (b) Welche beiden
Register bekommt der Kernel beim Sprung, und was steht drin?

**Lösung.**

*(a)* Kernel belegt `0x8020_0000 … 0x8020_0000 + 0x300000 = 0x8050_0000`. Den DTB
legt man dahinter, **ausgerichtet** (der Kernel erwartet den DTB oft 8-Byte- bzw.
Page-aligned) und mit etwas Abstand, damit der Kernel beim Dekomprimieren/Relozieren
nicht auf den DTB läuft. Praktische Wahl: nächste 2-MiB-Grenze, also `0x8060_0000`:

```
0x8000_0000  SDRAM-Anfang (hier evtl. Firmware/Reserve)
0x8020_0000  Kernel-Image (3,0 MiB) ... bis 0x8050_0000
0x8060_0000  DTB  (2-MiB-aligned, mit Puffer hinter dem Kernel)
```

*(b)* Beim Sprung nach S-Mode:

| Register | Inhalt |
|----------|--------|
| `a0` | **HART-ID** des bootenden Kerns (meist 0) |
| `a1` | **physische Adresse des DTB**, hier `0x8060_0000` |

Der Kernel liest den DTB über die Adresse in `a1`, bevor seine eigene MMU steht – der
DTB muss also physisch und erreichbar liegen, nicht erst nach Paging.

### C.3 – Eine minimale `.dts` schreiben *(anspruchsvoll)*

**Aufgabe.** Schreibe einen minimalen Device-Tree-Quelltext (`.dts`) für unseren
SoC: 1 CPU mit ISA `rv32ima`, 64 MiB RAM ab `0x8000_0000`, eine SBI-Konsole als
`chosen`, Kernel-Kommandozeile `console=hvc0 earlycon`. Erkläre, wozu die Knoten
`memory`, `cpu`/`riscv,isa` und `chosen/bootargs` da sind.

**Lösung.**

```dts
/dts-v1/;

/ {
    #address-cells = <1>;
    #size-cells = <1>;
    compatible = "nanosipeed,rv32-soc";
    model = "FPGA RV32IMA SoC";

    chosen {
        bootargs = "console=hvc0 earlycon";
        /* hvc0 = SBI-Konsole; earlycon gibt Boot-Meldungen aus,
           bevor der richtige Konsolentreiber steht             */
    };

    cpus {
        #address-cells = <1>;
        #size-cells = <0>;
        timebase-frequency = <1000000>;   /* mtime-Takt, z.B. 1 MHz */

        cpu@0 {
            device_type = "cpu";
            reg = <0>;
            compatible = "riscv";
            riscv,isa = "rv32ima";        /* genau unsere Erweiterungen */
            mmu-type = "riscv,sv32";
            status = "okay";

            cpu_intc: interrupt-controller {
                #interrupt-cells = <1>;
                interrupt-controller;
                compatible = "riscv,cpu-intc";
            };
        };
    };

    memory@80000000 {
        device_type = "memory";
        reg = <0x80000000 0x04000000>;    /* Basis 0x8000_0000, Länge 64 MiB */
    };
};
```

**Wozu die Knoten:**

- **`memory`** sagt dem Kernel, *wo und wie viel* RAM physisch existiert. Steht hier
  die falsche Länge, legt der Kernel Seiten in nicht vorhandenen RAM → Absturz beim
  ersten Zugriff. `0x04000000` = 64 MiB.
- **`cpu` / `riscv,isa`** beschreibt, *welche* Befehlssatz-Erweiterungen die CPU hat.
  `rv32ima` = Basis-Integer + Mul/Div (`m`) + Atomics (`a`). **Kein `c`** (keine
  komprimierten Befehle) – muss zur Hardware und zur Kernel-Config passen (siehe D.1).
  `mmu-type = sv32` schaltet Linux' Paging-Code für unser Format frei.
- **`chosen/bootargs`** ist die **Kernel-Kommandozeile**: `console=hvc0` leitet die
  Konsole auf die SBI-Hypervisor-Konsole, `earlycon` macht Ausgaben schon im frühen
  Boot sichtbar – unverzichtbar, wenn man nicht weiß, warum der Boot still hängt.

Übersetzen mit `dtc`:

```bash
dtc -I dts -O dtb -o soc.dtb soc.dts
```

---

## Gruppe D – Linux-Kernel bauen und früher Boot

💡 Stoff: [18 – Linux-Anforderungen](18-linux-anforderungen.md),
[19 – Kernel bauen](19-kernel-bauen.md), [20 – Linux-Boot intern](20-linux-boot-intern.md),
[S8 – Build-Make-Detail](S8-linux-build-make-detail.md).

### D.1 – Kritische Config-Optionen *(leicht)*

**Aufgabe.** Für `rv32ima` auf unserem SoC: welche drei Konfigurationspunkte sind
kritisch, damit der Kernel überhaupt lädt und „redet"? Begründe jeweils.

**Lösung.**

| Option | Einstellung | Warum |
|--------|-------------|-------|
| 32-Bit-Basis | `CONFIG_ARCH_RV32I=y` | Unsere CPU ist RV32, nicht RV64. Ein RV64-Kernel hat die falsche Wortbreite und falsches `sv`-Format. |
| Komprimierte Befehle | `CONFIG_RISCV_ISA_C` **aus** | Unser Kern implementiert kein `c`. Mit RVC im Kernel-Code würde die erste komprimierte Instruktion eine „Illegal Instruction"-Exception werfen. |
| Früh-Konsole | `earlycon` (+ SBI-Konsole) | Ohne frühe Konsole ist jeder Hänger vor dem Treiber-Init ein stiller Tod – man sähe gar nichts. |

Die ISA-Zeile im Kernel-Build (`-march`) muss zur Hardware **und** zur `.dts`
(`riscv,isa`) passen: alle drei sagen `rv32ima`.

### D.2 – Image-Größe und `dtc` *(mittel)*

**Aufgabe.** (a) Welche Ausgabedatei des Kernel-Builds lädst du aufs Board – `vmlinux`
oder `Image`? Warum? (b) Du erzeugst den DTB aus C.3. Wie prüfst du schnell, dass der
DTB gültig ist, bevor du ihn aufs Board schiebst?

**Lösung.**

*(a)* Du lädst **`arch/riscv/boot/Image`**, nicht `vmlinux`. `vmlinux` ist das
*ELF* mit Symbolen und Debug-Infos (riesig, für `gdb`/`objdump` gedacht). `Image` ist
das **rohe, ladbare Binär** – das, was die Firmware an die Kernel-Ladeadresse kopiert
(analog zu `objcopy -O binary` bei Bare Metal, A.4). Faustregel: `vmlinux` zum
*Debuggen*, `Image` zum *Booten*.

*(b)* Hin- und Rückübersetzen und vergleichen:

```bash
dtc -I dts -O dtb -o soc.dtb soc.dts      # bauen
dtc -I dtb -O dts -o rueck.dts soc.dtb    # zurück nach .dts lesen
less rueck.dts                            # memory/isa/bootargs prüfen
```

Wenn `dtc` beim Bauen ohne Warnung durchläuft und `rueck.dts` die erwarteten
`reg`-Werte (64 MiB, Basis `0x8000_0000`) und `riscv,isa = "rv32ima"` zeigt, ist der
DTB strukturell in Ordnung. Ein häufiger Fehler: `reg` als eine Zahl statt als
`<basis länge>`-Paar – das fällt beim Rücklesen sofort auf.

### D.3 – Die ersten zwei Hürden im frühen Boot *(anspruchsvoll)*

**Aufgabe.** Erkläre, was im frühen Linux-Boot (`head.S`) passiert, und warum
ausgerechnet **Paging** und **Konsole** die ersten beiden Hürden sind. Skizziere die
Reihenfolge: Relocation, `satp` setzen, Trap-Vektor.

**Lösung.**

Ablauf im frühen Boot:

```
1. Einsprung (S-Mode):  a0=hartid, a1=DTB-Adresse (physisch)
2. Relocation / PC-relative Zugriffe: Code läuft noch auf physischen Adressen
3. Frühe Seitentabelle aufbauen (identity map + Kernel-Virtuell-Adressen)
4. satp = (MODE=Sv32 | PPN der Root-Tabelle)   -> MMU an
5. Sprung auf die virtuelle Adresse (jetzt läuft der Kernel "oben")
6. stvec = Adresse des Trap-Handlers           -> Traps gehen jetzt irgendwohin Sinnvolles
7. earlycon/Konsole, DTB parsen, start_kernel()
```

**Warum Paging die erste Hürde ist:** Der Kernel ist für **virtuelle** Adressen
gelinkt (bei RV32 typisch der obere Adressraum). Solange die MMU aus ist, läuft er
aber physisch. Der Moment, in dem `satp` die Sv32-Tabelle scharf schaltet (Schritt 4)
und der Kernel auf seine virtuelle Adresse springt (Schritt 5), ist messerscharf: ist
die frühe Seitentabelle auch nur um eine Seite falsch (fehlende Identity-Map des
gerade laufenden Codes), **verschwindet der Code unter den eigenen Füßen** – die CPU
holt den nächsten Befehl von einer nicht gemappten Adresse und trappt ins Nichts.
Deshalb braucht es eine Identity-Map für den Übergang.

**Warum Konsole die zweite Hürde ist:** Direkt nach dem MMU-Übergang ist noch kein
Treiber geladen. Geht jetzt irgendetwas schief (falsches `satp`, falscher
Trap-Vektor), siehst du **nichts** – es sei denn, `earlycon` steht und redet über
SBI. Darum ist die SBI-Konsole + `earlycon` (D.1, C.3) die Lebensversicherung:
Schritt 6 setzt `stvec`, damit ein Fehler wenigstens im Handler landet, und
`earlycon` macht die Panik-Meldung sichtbar. Ohne beides debuggt man blind.

Merksatz: **Erst das Pflaster (Trap-Vektor + Konsole), dann das Risiko (MMU an).** In
der Praxis dreht Linux das teils um und verlässt sich auf eine sorgfältig korrekte
frühe Tabelle – genau deshalb ist dieser Code so heikel.

---

## Gruppe E – Kernel-Programmierung (mit Code)

💡 Stoff: [KP1 – Kernel-Grundlagen](KP1-kernel-programmierung-grundlagen.md),
[KP2 – Module](KP2-kernel-module-programmieren.md),
[KP3 – Zeichengeräte](KP3-kernel-zeichengeraete.md),
[KP4 – Treiber/Hardware](KP4-kernel-treiber-hardware.md),
[S7 – Kernel-Modul](S7-kernel-modul.md).

### E.1 – Ein ladbares Kernelmodul schreiben *(leicht)*

**Aufgabe.** Schreibe ein vollständiges „Hello"-Kernelmodul mit `init`- und
`exit`-Funktion, das beim Laden und Entladen je eine Zeile per `printk` ausgibt.
Nenne dazu die zwei Kommandos zum Laden/Entladen und wo die Ausgabe landet.

**Lösung.**

```c
// hello.c
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/init.h>

static int __init hello_init(void)
{
    printk(KERN_INFO "hello: Modul geladen\n");
    return 0;                 // 0 = Erfolg; !=0 bricht das Laden ab
}

static void __exit hello_exit(void)
{
    printk(KERN_INFO "hello: Modul entladen\n");
}

module_init(hello_init);      // registriert die Lade-Funktion
module_exit(hello_exit);      // registriert die Entlade-Funktion

MODULE_LICENSE("GPL");        // ohne Lizenz: "module taints kernel"
MODULE_AUTHOR("Baukasten");
MODULE_DESCRIPTION("Minimales Hello-Modul");
```

Laden / entladen / sehen:

```bash
sudo insmod hello.ko      # ruft hello_init() auf
sudo rmmod  hello         # ruft hello_exit() auf
dmesg | tail              # printk-Ausgaben landen im Kernel-Ringpuffer
```

**Begründung.** `__init`/`__exit` markieren Code, den der Kernel nach dem Laden wieder
freigeben darf. `printk` schreibt in den **Kernel-Ringpuffer** (sichtbar mit
`dmesg`), nicht nach stdout – im Kernel gibt es kein `printf`/kein stdout. Fehlt
`MODULE_LICENSE`, lädt das Modul zwar, „verunreinigt" aber den Kernel (Taint-Flag).

### E.2 – Ein Zeichengerät mit `read`/`write` *(mittel)*

**Aufgabe.** Erweitere das Modul zu einem **Zeichengerät**, das einen 128-Byte-Puffer
hält: `write` speichert, `read` gibt zurück. Zeige die `file_operations`-Struktur und
die beiden Handler. Erkläre, warum man `copy_to_user`/`copy_from_user` braucht statt
`memcpy`.

**Lösung.**

```c
#include <linux/fs.h>
#include <linux/uaccess.h>     // copy_to_user / copy_from_user
#include <linux/miscdevice.h>

static char   kbuf[128];
static size_t kbuf_len;

static ssize_t mydev_read(struct file *f, char __user *ubuf,
                          size_t count, loff_t *ppos)
{
    // am Ende des Inhalts? -> 0 signalisiert EOF
    if (*ppos >= kbuf_len)
        return 0;
    if (count > kbuf_len - *ppos)
        count = kbuf_len - *ppos;

    if (copy_to_user(ubuf, kbuf + *ppos, count))
        return -EFAULT;        // Userzeiger ungültig

    *ppos += count;
    return count;              // Zahl der tatsächlich gelieferten Bytes
}

static ssize_t mydev_write(struct file *f, const char __user *ubuf,
                           size_t count, loff_t *ppos)
{
    if (count > sizeof(kbuf))
        count = sizeof(kbuf);

    if (copy_from_user(kbuf, ubuf, count))
        return -EFAULT;

    kbuf_len = count;
    return count;              // so viele Bytes "verbraucht"
}

static const struct file_operations mydev_fops = {
    .owner = THIS_MODULE,
    .read  = mydev_read,
    .write = mydev_write,
};

static struct miscdevice mydev = {
    .minor = MISC_DYNAMIC_MINOR,
    .name  = "mydev",          // erscheint als /dev/mydev
    .fops  = &mydev_fops,
};
// in init: misc_register(&mydev);  // in exit: misc_deregister(&mydev);
```

Test von der Shell:

```bash
echo "hallo FPGA" > /dev/mydev
cat /dev/mydev        # -> hallo FPGA
```

**Warum `copy_to_user`/`copy_from_user`?** Der `ubuf`-Zeiger kommt aus einem
**User-Prozess** – er ist eine *virtuelle* Adresse in einem anderen Adressraum und
könnte ungültig oder böswillig sein (z. B. auf Kernel-Speicher zeigen). Ein nacktes
`memcpy` würde entweder faulten oder dem User erlauben, beliebigen Kernel-Speicher zu
lesen/überschreiben. Die `copy_*`-Funktionen **prüfen** den Zeiger und fangen
Page-Faults ab; schlägt der Zugriff fehl, liefern sie ≠ 0 und wir geben `-EFAULT`
zurück.

### E.3 – Treiber-Grundidee: MMIO per `ioremap` *(anspruchsvoll)*

**Aufgabe.** Skizziere einen Minimaltreiber, der ein Hardware-Register unseres SoC
liest/schreibt. Das Status-Register liege physisch bei `0x1000_0000`, das
Daten-Register bei `0x1000_0004`. Zeige `ioremap`, `readl`/`writel` und den
`iounmap`-Aufbau. Erkläre, warum man im Kernel **nicht** einfach
`*(volatile uint32_t*)0x10000000` schreibt.

**Lösung.**

```c
#include <linux/io.h>          // ioremap, readl, writel, iounmap

#define HW_BASE   0x10000000u
#define HW_SIZE   0x8u
#define REG_STATUS 0x0
#define REG_DATA   0x4

static void __iomem *regs;     // gemappter Kernel-Zeiger

static int __init drv_init(void)
{
    // physischen MMIO-Bereich in den Kernel-Adressraum mappen
    regs = ioremap(HW_BASE, HW_SIZE);
    if (!regs)
        return -ENOMEM;

    u32 st = readl(regs + REG_STATUS);     // Register lesen
    printk(KERN_INFO "drv: status=0x%08x\n", st);

    writel(0x41, regs + REG_DATA);         // Register schreiben
    return 0;
}

static void __exit drv_exit(void)
{
    iounmap(regs);             // Mapping wieder freigeben
}

module_init(drv_init);
module_exit(drv_exit);
MODULE_LICENSE("GPL");
```

**Warum nicht `*(volatile uint32_t*)0x10000000`?** Zwei Gründe:

1. **Der Kernel läuft mit MMU an (Paging).** `0x1000_0000` ist eine *physische*
   Adresse; im Kernel-Adressraum ist sie gar nicht gemappt. Ein direkter Zugriff
   trifft eine nicht gemappte virtuelle Adresse → Page-Fault/Oops. `ioremap` legt
   erst ein Mapping an und gibt den **virtuellen** Zeiger (`regs`) zurück, über den
   man zugreifen darf.
2. **`ioremap` mappt `uncached`/`device`.** Die MMIO-Seite wird so eingerichtet, dass
   der Cache sie nicht puffert und Zugriffe nicht umgeordnet werden – genau das, was
   `readl`/`writel` zusätzlich mit den nötigen Barrieren absichern. Ein nacktes
   `volatile` auf eine zufällig gemappte, *cachebare* Seite würde Reihenfolge und
   Sichtbarkeit der Register-Zugriffe nicht garantieren.

Kurz: `volatile` reicht auf **Bare Metal** (E-Gruppe F.1, da ist der Zeiger die echte
physische Adresse). Im **Kernel mit Paging** braucht man zusätzlich `ioremap`, um
die Adresse überhaupt erreichbar und korrekt (uncached) zu machen.

---

## Gruppe F – C hardwarenah und Mini-Kernel (mit Code)

💡 Stoff: [CP1 – C hardwarenah](CP1-c-hardwarenah-grundlagen.md),
[CP3 – Debuggen](CP3-c-debuggen.md), [K12 – Mini-Kernel](K12-code-minikernel.md).

### F.1 – `volatile` und feste Breiten *(leicht)*

**Aufgabe.** (a) Warum muss ein MMIO-Zeiger `volatile` sein? (b) Warum `uint32_t`
statt `unsigned int` für ein 32-Bit-Register? (c) Was ist am folgenden Code falsch?

```c
uint32_t *uart = (uint32_t*)0x02000000;
while ((uart[5] & 0x20) == 0) { }   // auf "sendebereit" warten
uart[0] = 'X';
```

**Lösung.**

*(a)* Ohne `volatile` darf der Compiler annehmen, dass sich `uart[5]` nicht von
selbst ändert, und die Schleife zu `if (einmal lesen) endlosschleife` „optimieren" –
er liest das Register **nur einmal**. Hardware-Register ändern sich aber durch die
Hardware. `volatile` zwingt bei **jedem** Zugriff einen echten Speicherzugriff.

*(b)* `unsigned int` ist nur „mindestens 16 Bit", die Breite ist plattformabhängig.
Ein Register ist **exakt** 32 Bit. `uint32_t` garantiert genau 32 Bit – sonst stimmen
Offsets und Bit-Masken womöglich nicht.

*(c)* Es fehlt das `volatile`: Der Code muss heißen

```c
volatile uint32_t *uart = (volatile uint32_t*)0x02000000;
```

Sonst kann die Warteschleife zur Endlosschleife optimiert werden (siehe a).

### F.2 – MMIO-Registerfunktionen mit Bit-Manipulation *(mittel)*

**Aufgabe.** Schreibe für ein GPIO-Peripherial drei `static inline`-Funktionen in C:
ein Bit **setzen**, **löschen** und **prüfen**, jeweils sauber mit `volatile` und
`uint32_t`. Das Ausgaberegister liege bei `0x0300_0000`. Zeige außerdem, wie man Bit 3
setzt, ohne die anderen Bits zu stören.

**Lösung.**

```c
#include <stdint.h>

#define GPIO_OUT (*(volatile uint32_t *)0x03000000)

// Bit n setzen (die anderen Bits bleiben, wie sie sind)
static inline void bit_set(volatile uint32_t *reg, unsigned n)
{
    *reg |= (1u << n);           // ODER mit der Maske -> nur Bit n wird 1
}

// Bit n löschen
static inline void bit_clear(volatile uint32_t *reg, unsigned n)
{
    *reg &= ~(1u << n);          // UND mit invertierter Maske -> nur Bit n wird 0
}

// Bit n prüfen (0 oder 1)
static inline int bit_test(volatile uint32_t *reg, unsigned n)
{
    return (*reg >> n) & 1u;     // Bit n nach ganz rechts, Rest ausmaskieren
}

void beispiel(void)
{
    bit_set(&GPIO_OUT, 3);       // Bit 3 setzen, Bits 0-2,4-31 unverändert
    if (bit_test(&GPIO_OUT, 3))
        bit_clear(&GPIO_OUT, 3); // wieder löschen
}
```

**Begründung der Masken.**

| Operation | Ausdruck | Wirkung |
|-----------|----------|---------|
| Setzen | `x |= (1<<n)` | Bit n → 1, Rest unverändert (ODER mit 0 ändert nichts). |
| Löschen | `x &= ~(1<<n)` | `~(1<<n)` hat überall 1 außer an n; UND lässt alles stehen, nur Bit n wird 0. |
| Prüfen | `(x>>n)&1` | Bit n an Position 0 schieben, alles andere wegmaskieren. |

Wichtig: Beim Setzen/Löschen eines einzelnen Bits **nie** `reg = (1<<n)` schreiben –
das würde alle anderen Bits auf 0 setzen (Read-Modify-Write ist der Punkt).

### F.3 – Kooperativer Kontextwechsel im Mini-Kernel *(anspruchsvoll)*

**Aufgabe.** Erkläre kooperatives Multitasking mit `yield()`, schreibe den Kern des
Kontextwechsels (Register sichern/laden) in RISC-V-Assembler für zwei Tasks und
begründe, warum man für den *einfachen* Mini-Kernel **Round-Robin** statt
prioritätsbasiertem Scheduling nimmt. Welche Register müssen gesichert werden?

**Lösung.**

**Kooperativ** heißt: ein Task läuft, bis er **selbst** `yield()` aufruft – es gibt
keinen Timer-Interrupt, der ihm die CPU wegnimmt. Das macht den Kontextwechsel
einfach: er passiert nur an genau definierten Stellen (im `yield`), und man muss nur
die Register sichern, die über einen Funktionsaufruf hinweg leben müssen – die
**Callee-saved**-Register plus `ra` und `sp`. Die temporären (`t0..t6`, `a0..a7`)
sind laut ABI an einer `call`-Grenze ohnehin „verloren", der aufrufende Task hat sie
schon selbst gesichert, falls er sie braucht.

Zu sichern pro Task: `ra`, `sp`, `s0..s11` (= 14 Register bei RV32).

```asm
# void ctx_switch(uint32_t *alt_sp, uint32_t *neu_sp);
#   a0 = Adresse, wohin der alte sp gespeichert wird
#   a1 = Adresse, von der der neue sp geladen wird
#
# Jeder Task hat seinen eigenen Stack; wir legen die Callee-saved-Register
# auf den Stack des ALTEN Tasks und holen sie vom Stack des NEUEN.
    .globl ctx_switch
ctx_switch:
    addi    sp, sp, -56          # Platz fuer 14 Woerter (14*4=56)
    sw      ra,  0(sp)
    sw      s0,  4(sp)
    sw      s1,  8(sp)
    sw      s2, 12(sp)
    sw      s3, 16(sp)
    sw      s4, 20(sp)
    sw      s5, 24(sp)
    sw      s6, 28(sp)
    sw      s7, 32(sp)
    sw      s8, 36(sp)
    sw      s9, 40(sp)
    sw      s10,44(sp)
    sw      s11,48(sp)

    sw      sp, 0(a0)            # alten sp im Task-Control-Block ablegen
    lw      sp, 0(a1)            # sp des neuen Tasks laden  <-- Wechsel!

    lw      ra,  0(sp)           # Register des neuen Tasks zurueckholen
    lw      s0,  4(sp)
    lw      s1,  8(sp)
    lw      s2, 12(sp)
    lw      s3, 16(sp)
    lw      s4, 20(sp)
    lw      s5, 24(sp)
    lw      s6, 28(sp)
    lw      s7, 32(sp)
    lw      s8, 36(sp)
    lw      s9, 40(sp)
    lw      s10,44(sp)
    lw      s11,48(sp)
    addi    sp, sp, 56
    ret                          # springt ins ra des NEUEN Tasks
```

Der `yield()` in C ruft nur `ctx_switch` mit den passenden Stackpointer-Slots auf:

```c
struct task { uint32_t *sp; };
struct task tasks[2];
int cur = 0;

void yield(void)
{
    int alt = cur;
    cur = (cur + 1) % 2;                 // Round-Robin: reihum
    ctx_switch(&tasks[alt].sp, &tasks[cur].sp);
}
```

**Warum Round-Robin?** Beim kooperativen Mini-Kernel ist Fairness ohnehin
Selbstdisziplin (jeder Task muss `yield` rufen). Round-Robin – „reihum, jeder gleich"
– ist dann die **einfachste korrekte** Regel: eine Index-Erhöhung modulo
Taskanzahl, kein Prioritäts-Vergleich, keine Verhungerns-Gefahr, keine
Datenstruktur außer dem Index. Prioritäten bräuchten eine Warteschlange, eine
Alterungs-Logik gegen Starvation und – damit sie etwas nützen – einen
**präemptiven** Timer-Interrupt, der einem Task die CPU auch gegen seinen Willen
entzieht. Das ist der nächste Ausbauschritt (Timer-IRQ + Scheduler), aber bewusst
*nicht* der erste: erst der Mechanismus (Kontextwechsel), dann die Politik
(Scheduling-Strategie).

💡 Den vollständigen, lauffähigen Mini-Kernel mit genau diesem Kontextwechsel findest
du in [K12 – Mini-Kernel-Code](K12-code-minikernel.md).

---

*Ende UE2. Wer alle drei Code-Aufgaben (A.3, E.2/E.3, F.3) selbst zum Laufen
gebracht hat, hat die Werkzeuge beisammen, um Band 2 praktisch nachzubauen – vom
`start.S` bis zum Kontextwechsel.*
