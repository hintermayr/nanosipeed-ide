# V8 – Der Boot-Vorgang Takt für Takt: vom Reset bis S-Mode

[Kapitel 17](17-boot-chain.md) hat die **Boot-Chain als Ganzes** gezeigt – das
Platzproblem, das serielle Laden, das Lade-Layout. Dieses Kapitel macht etwas
anderes: Es verfolgt den Boot **Takt für Takt**, vom allerersten Befehl nach dem
Reset bis zu dem Augenblick, in dem der Prozessor zum ersten Mal in S-Mode läuft.
Wir zitieren dabei ausschließlich echten Projektcode – Assembler, C und Verilog –
und benennen jede Adresse und jedes CSR beim realen Namen.

Die drei Dateien, die diesen Weg bilden:
- `start_main.S` – der Assembler-Startcode (Stack, `.bss`, Sprung nach C),
- `boot_linux.c` – die M-Mode-SBI-Firmware mit Kernel-Loader,
- `soc_linux_top32.v` / `rv32ima_mmu_core.v` – die Hardware, die den Reset-Vektor
  und die Adress-Dekodierung festlegt.

Wo V4 einen *einzelnen laufenden* SBI-Aufruf seziert und V5 den Trap-Pfad, zeigt V8
die *Inbetriebnahme davor*: Wie kommt das System überhaupt in den Zustand, in dem
V4 und V5 beginnen können?

## V8.1 Takt 0 – der Reset

Beim Anlegen der Versorgungsspannung (bzw. beim Drücken des Reset-Tasters) zieht das
FPGA die Reset-Leitung `resetn` auf 0. Der Prozessorkern reagiert darauf in seiner
zentralen Zustandsmaschine. In `rv32ima_mmu_core.v`:

```verilog
if (!resetn) begin
    state<=S_FETCH; pc<=32'd0; mem_valid<=1'b0; mem_wstrb<=4'b0; mem_instr<=1'b0;
```

Zwei Dinge stehen hier fest – und sie entscheiden alles Weitere:

1. **`pc<=32'd0`** – der Programmzähler wird auf **0x0000_0000** gesetzt. Das ist
   unser **Reset-Vektor**. Es gibt keine Boot-ROM-Indirektion, keinen
   Reset-Vektor-Trick wie bei großen CPUs: Der erste Befehl steht schlicht an
   Adresse 0.
2. **`state<=S_FETCH`** – die Maschine beginnt im Fetch-Zustand, holt also sofort
   den Befehl, auf den `pc` zeigt.

## V8.2 Warum 0x0 auf unseren Boot-Code zeigt

Dass der PC auf 0 zeigt, nützt nur, wenn an Adresse 0 auch unser Code liegt. Das
regelt die **Adress-Dekodierung** des SoC. In `soc_linux_top32.v` wird der
Adressraum in Slaves zerlegt:

```verilog
wire is_ram   = (mem_addr < (BRAM_WORDS*4));
wire is_sdram = (mem_addr[31] == 1'b1);
wire is_clint = (mem_addr[31:16] == 16'h0201);
wire is_plic  = (mem_addr[31:24] == 8'h0C);
wire is_utx   = (mem_addr == 32'h0200_0008);
wire is_ustat = (mem_addr == 32'h0200_000C);
wire is_urx   = (mem_addr == 32'h0200_0014);
```

Mit `BRAM_WORDS = 32768` deckt `is_ram` den Bereich **0x0000_0000 …
0x0001_FFFF** ab – also **128 KiB Boot-BRAM ab Adresse 0**. Dieses BRAM ist ein
echter Block-RAM im FPGA, der beim Konfigurieren direkt mit unserem Firmware-Image
vorgeladen wird:

```verilog
(* syn_ramstyle = "block_ram" *)
reg [31:0] bram [0:BRAM_WORDS-1];
initial if (BRAM_INIT != "") $readmemh(BRAM_INIT, bram);
```

`$readmemh(BRAM_INIT, bram)` lädt `firmware.hex` (den Parameter `BRAM_INIT`) schon
beim Synthesebeginn in den Block-RAM. Das heißt: In dem Moment, in dem der Kern nach
dem Reset von Adresse 0 liest, **liegt unser erster Befehl dort bereits bereit** – er
wurde mit dem Bitstream in die FPGA-Blockspeicher eingebrannt. Es gibt keinen
separaten Ladevorgang für die Firmware; sie *ist* der initiale Inhalt des BRAM.

> Das vollständige Bild der Adresskarte und der Bus-Anbindung steht in
> [Kapitel 14](14-soc-top.md) und in der Vertiefung V7; hier interessiert nur: 0x0
> = BRAM = unser Code.

Der erste gelesene 32-Bit-Wert (`bram[0]`) ist damit der erste ausgeführte Befehl.
Welcher das ist, legt der Linker fest – und dort geht es weiter.

## V8.3 Der Startcode `start_main.S` – Befehl für Befehl

Der Linker (`link_m9.ld`) sorgt dafür, dass der Startcode ganz am Anfang des BRAM
landet:

```ld
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 128K }
ENTRY(_start)
SECTIONS {
    . = 0x00000000;
    .text   : { *(.text.init) *(.text*) } > RAM
    ...
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
```

`*(.text.init)` wird als Erstes platziert, und genau in diese Sektion legt der
Startcode sein `_start`. Damit ist garantiert: **Adresse 0 = `_start`.** Außerdem
definiert der Linker `_stack_top` am oberen BRAM-Ende (0x0002_0000, also 128 KiB).

Der komplette Startcode aus `start_main.S`:

```asm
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

Takt für Takt gelesen:

- **`la sp, _stack_top`** – der erste sinnvolle Befehl setzt den **Stackpointer**.
  Vorher ist `sp` undefiniert; jede C-Funktion braucht aber einen gültigen Stack.
  Er zeigt ans obere BRAM-Ende (128 KiB) und wächst von dort nach unten.
- **`la t0, _sbss` / `la t1, _ebss`** – Anfang und Ende des `.bss`-Bereichs, den der
  Linker markiert hat.
- **Die Schleife `1:` … `j 1b`** nullt den gesamten `.bss` wortweise (`sw zero`).
  Der Kommentar im Quelltext erklärt, warum das nötig ist: *„Das Nullen ist nötig,
  weil firmware.hex nur die geladenen Abschnitte abdeckt – uninitialisierte
  C-Globals wären sonst undefiniert."* Globals wie `volatile unsigned mctx[20]`
  müssen definiert bei 0 starten.
- **`2: call main`** – der Sprung in den C-Code. Ab hier läuft `main()` aus
  `boot_linux.c`.
- **`3: j 3b`** – eine Endlosschleife als Fangnetz, falls `main` je zurückkehrt
  (tut es nicht, aber ein RISC-V-Startcode lässt den PC nie ins Leere laufen).

💡 **Beachte:** Der Kommentarkopf nennt „PicoRV32", doch gebaut wird gegen unseren
eigenen `rv32ima_mmu_core` – der Startcode ist bewusst so minimal, dass er für jeden
RV32-Kern passt. Es gibt hier **keine** CSR-Initialisierung; der Kern startet
implizit in **M-Mode** (die höchste Privilegstufe), wie es die RISC-V-Spezifikation
nach Reset vorschreibt. Die privilegierte Einrichtung macht erst `main`.

## V8.4 `main()` – die M-Mode-Initialisierung der SBI

Jetzt läuft C-Code in M-Mode. `main()` in `boot_linux.c` richtet die
SBI-Runtime ein, bevor irgendetwas geladen wird:

```c
void main(void){
    CSRW(mscratch,(unsigned)mctx);
    CSRW(mtvec,(unsigned)&m_trap);
    CSRW(mideleg,0x222);        /* SSIP(1)+STIP(5)+SEIP(9) an S delegieren */
    CSRW(medeleg,(1u<<12)|(1u<<13)|(1u<<15)|(1u<<8)|(1u<<0)|(1u<<4)|(1u<<6));
    load_and_boot();
    for(;;){}
}
```

Jede Zeile ist ein Baustein der Firmware-Grundeinrichtung:

| Befehl | Wirkung |
|--------|---------|
| `CSRW(mscratch, mctx)` | `mscratch` bekommt die Adresse des Rettungsbereichs `mctx[20]`. Das Trap-Trampolin tauscht später gegen `mscratch`, um ein freies Register zu gewinnen (siehe V4/V5). |
| `CSRW(mtvec, &m_trap)` | `mtvec` zeigt auf den Trap-Handler `m_trap`. Ab jetzt landet **jeder** Trap/Interrupt in M-Mode bei unserem Trampolin. |
| `CSRW(mideleg, 0x222)` | **Interrupt-Delegation**: die Bits 1 (SSIP), 5 (STIP), 9 (SEIP) – Supervisor-Software-, -Timer- und -Extern-Interrupt – werden direkt an S-Mode durchgereicht. 0x222 = 0b10_0010_0010. |
| `CSRW(medeleg, …)` | **Exception-Delegation**: Page Faults (12/13/15), U-ecall (8), misaligned (0/4/6) gehen an S-Mode. |

Der Quelltext kommentiert die `medeleg`-Maske sehr genau:

```c
/* Page Faults (12/13/15) an S delegieren -> relocate_enable_mmu-Trick des
   Kernels funktioniert (bewusster Page Fault -> stvec -> virtueller Raum).
   Plus U-ecall(8)/misaligned(0,4,6). mdiag faengt nur NICHT-delegierte
   Exceptions (illegal 2, access 1/5/7) = echte Crashes. */
```

💡 Das ist eine bewusste Design-Entscheidung: Alles, was Linux selbst behandeln
kann (Page Faults, User-ecalls), wird **nicht** in M-Mode abgefangen, sondern dem
Kernel über `stvec` zugestellt. Nur echte Katastrophen – unerlaubte Befehle,
Zugriffsfehler – fängt die Firmware (`mdiag`) ab, um sie sichtbar zu machen statt
sie still zu verschlucken. Dieser Delegationsrahmen ist exakt das, was V5 beim
laufenden Trap-Pfad voraussetzt.

Auffällig: Im Vergleich zum verwandten `test_sbi_linux.c` setzt `main()` hier
**noch nicht** `mstatus.MPP` und `mepc` – das passiert erst nach dem Laden, in
`load_and_boot()`. Denn der Einsprungpunkt steht ja erst fest, wenn der Kernel im
SDRAM liegt.

## V8.5 `load_and_boot()` – erst laden, dann übergeben

```c
void load_and_boot(void){
    unsigned ksz, dsz;
    muart_puts("\r\nNSBI (eigene SBI) bereit.\r\n");
    muart_puts("SENDKERNEL\r\n");            /* Host wartet auf diese Zeile */

    ksz = read_u32();                        /* Kernel-Groesse */
    dsz = read_u32();                        /* DTB-Groesse */
    recv((unsigned char*)KERNEL_LOAD, ksz);
    recv((unsigned char*)DTB_LOAD,    dsz);

    muart_puts("\r\nGeladen. Starte Linux (S-Mode)...\r\n");
    ...
}
```

Der Ablauf des **SENDKERNEL-Protokolls** (vgl. Kapitel 17):

1. Die Firmware meldet `NSBI (eigene SBI) bereit.` und dann die Zeile
   **`SENDKERNEL`** – das Startsignal für das Host-Skript auf dem PC.
2. Sie liest zwei 32-Bit-Längenwörter (little-endian) – Kernel- und DTB-Größe:
   ```c
   static unsigned read_u32(void){
       unsigned b0=muart_getc(), b1=muart_getc(), b2=muart_getc(), b3=muart_getc();
       return b0 | (b1<<8) | (b2<<16) | (b3<<24);
   }
   ```
3. Sie empfängt `ksz` Bytes **direkt ins SDRAM** an `KERNEL_LOAD` und `dsz` Bytes an
   `DTB_LOAD`. Die Zieladressen sind feste Konstanten:
   ```c
   #define KERNEL_LOAD 0x80000000u   /* 4-MB-ausgerichtet (setup_vm verlangt PMD-Align) */
   #define DTB_LOAD    0x807F0000u
   ```
   Der Kernel landet am **RAM-Anfang 0x8000_0000**, das DTB bei **0x807F_0000** ganz
   oben im 8-MiB-SDRAM. Weil die SBI im BRAM sitzt, ist das gesamte SDRAM frei.

### ⚠️ Die reale Falle: im `recv()` nichts senden

Die Empfangsschleife ist bewusst minimal gehalten – und der Quelltext erklärt
schonungslos, warum:

```c
/* n Bytes ueber UART an dst empfangen (direkt ins SDRAM).
   WICHTIG: hier NICHTS senden – der Custom-UART hat kein FIFO, ein TX-putc wuerde
   waehrend seiner ~87 us ankommende RX-Bytes verschlucken. Fortschritt zeigt der
   Host. Reine, moeglichst enge Empfangsschleife. */
static void recv(unsigned char *dst, unsigned n){
    unsigned i;
    for(i=0;i<n;i++) dst[i]=(unsigned char)muart_getc();
}
```

Würde die Firmware während des Empfangs auch nur einen Fortschrittspunkt
**senden**, blockierte `muart_putc` für die Dauer eines TX-Zeichens (≈ 87 µs bei
115200 Baud) – und in dieser Zeit gingen ankommende RX-Bytes verloren. Ergebnis:
ein korruptes Kernel-Image. Deshalb sendet die Firmware im `recv()` **absolut
nichts**; den Fortschrittsbalken zeigt allein das Host-Skript. Das ist dieselbe
Falle, die Kapitel 17 als „Falle 1 – kein FIFO" beschreibt, hier am konkreten Code.

## V8.6 Der Handoff: `mret` nach S-Mode

Jetzt der entscheidende Augenblick – der Wechsel von „unserem" M-Mode-Code in den
„fremden" S-Mode-Kernel. Aus `load_and_boot()`:

```c
/* nach S-Mode: MPP=S, mepc=Kernel, a0=hartid, a1=DTB */
{ unsigned ms=CSRR(mstatus); ms=(ms&~0x1800u)|0x0800u; CSRW(mstatus,ms); }
CSRW(mepc, KERNEL_LOAD);
{ register unsigned a0r __asm__("a0")=0u;            /* hartid */
  register unsigned a1r __asm__("a1")=DTB_LOAD;      /* dtb phys */
  __asm__ volatile("mret"::"r"(a0r),"r"(a1r)); }
for(;;){}
```

Schritt für Schritt:

- **`ms=(ms&~0x1800u)|0x0800u`** – die beiden Bits `mstatus.MPP` (Bits 12:11, Maske
  0x1800) werden gelöscht und auf `0b01` = **S-Mode** gesetzt (0x0800). `MPP` sagt
  der Hardware, in welchen Modus `mret` zurückkehrt.
- **`CSRW(mepc, KERNEL_LOAD)`** – `mepc` = 0x8000_0000, der Kernel-Einsprungpunkt.
  `mret` lädt den PC aus `mepc`.
- **`a0 = 0`, `a1 = 0x807F_0000`** – die **Linux-Boot-Konvention**: `a0` trägt die
  **Hart-ID** (Prozessor-Nummer, bei uns 0), `a1` die **physische Adresse des
  DTB**. Diese beiden Register werden explizit belegt und dürfen von `mret` nicht
  verändert werden – deshalb die `register __asm__("a0")`-Bindungen und die
  Input-Constraints `::"r"(a0r),"r"(a1r)`.
- **`mret`** – die Hardware setzt `priv` nach S, lädt `pc` aus `mepc` und stellt
  `mstatus.SIE` aus `MPIE` wieder her. Der Kern führt ab 0x8000_0000 den ersten
  Kernel-Befehl aus.

Dass `mret` in Hardware genau das tut, kann man im Kern nachlesen
(`rv32ima_mmu_core.v`, MRET-Pfad):

```verilog
csr_mstatus<=ms_n; pc<=csr_mepc; state<=S_FETCH;
```

Ab diesem Takt läuft der Prozessor in S-Mode und holt seinen nächsten Befehl vom
Kernel. Unser Code läuft nur noch „im Hintergrund": Jeder `ecall` des Kernels landet
über `mtvec`/`m_trap` wieder bei uns – das ist der Mechanismus, den V4 im Detail
verfolgt.

## V8.7 Der ganze Boot in einem Sequenzdiagramm

```mermaid
sequenceDiagram
    participant HW as Hardware (Kern + SoC)
    participant S as start_main.S
    participant M as main() / Loader (M-Mode)
    participant PC as Host (PC)
    participant K as Kernel (S-Mode)
    HW->>HW: resetn=0 -> pc=0, state=S_FETCH
    HW->>S: Fetch bram[0] = _start
    S->>S: sp=_stack_top, .bss nullen
    S->>M: call main
    M->>M: mscratch, mtvec, mideleg, medeleg setzen
    M->>PC: "NSBI bereit" / "SENDKERNEL"
    PC-->>M: Groessen + Kernel + DTB
    M->>M: recv() -> SDRAM @0x80000000 / @0x807F0000
    M->>M: MPP=S, mepc=0x80000000, a0=0, a1=DTB
    M->>HW: mret
    HW->>K: priv->S, pc=0x80000000
    K-->>M: (spaeter) ecall -> mtvec -> m_trap
```

## V8.8 Die Boot-Chain und der Privileg-/Adress-Übergang

Der Boot ist zugleich ein Weg durch die **Privilegstufen** und durch den
**Adressraum**. Die folgende Übersicht hält beides nebeneinander:

```
   Stufe      wo läuft Code        aktiver Speicher          Übergang
   ─────────  ──────────────────   ───────────────────────   ──────────────
   [Reset]    Hardware             pc = 0x0000_0000          (resetn)
      │
   M-Mode     _start, main()       BRAM 0x0 … 0x1_FFFF       call / normal
      │       Loader               (+ SDRAM als Datenziel)
      │                                                       ── mret ──►
   S-Mode     Linux-Kernel         SDRAM ab 0x8000_0000       (später MMU/Sv32 an)
      │       (Runtime)            DTB @ 0x807F_0000
      │                                                       ── sret ──►
   U-Mode     Init / Userspace     virtuell (Sv32)           (noch offen)
```

Als Zustandsdiagramm der Privilegwechsel:

```mermaid
stateDiagram-v2
    [*] --> M_Mode: Reset (pc=0)
    M_Mode --> S_Mode: mret (MPP=S, mepc=Kernel)
    S_Mode --> M_Mode: ecall / Trap (mtvec) -> V4/V5
    M_Mode --> S_Mode: mret (zurueck in den Kernel)
    S_Mode --> U_Mode: sret (Userspace, noch offen)
    U_Mode --> S_Mode: ecall / Trap (stvec)
```

Der Weg ist also: **Reset → Firmware (M) → Kernel/Runtime (S) → (U)**. Jeder
Abwärtsschritt im Privileg geschieht per `mret` bzw. `sret`; jeder Trap zurück nach
oben läuft über `mtvec`/`stvec`. Die Firmware bleibt die ganze Zeit in M-Mode
präsent – sie ist nach dem Handoff nicht „weg", sondern wartet als SBI auf die
`ecall`s des Kernels (das ist der Pfad, den V4 und V5 im Detail beleuchten).

## V8.9 Realität am Board: Was läuft, was noch stumm bleibt

Ehrlich und ohne Beschönigung – so verhält sich der Code auf dem echten Board:

- ✅ **Reset und Startcode laufen.** Die Firmware startet aus dem BRAM, der Stack
  steht, `.bss` ist genullt.
- ✅ **Die M-Mode-Einrichtung läuft.** `mscratch`, `mtvec`, `mideleg`, `medeleg`
  sind gesetzt; die SBI-Runtime ist bereit.
- ✅ **Der Loader funktioniert.** Die Firmware meldet `NSBI (eigene SBI) bereit.`
  und `SENDKERNEL`, empfängt Kernel-Image und DTB fehlerfrei ins SDRAM (dank der
  „nichts senden im recv()"-Regel) und meldet `Geladen. Starte Linux (S-Mode)...`.
- ✅ **Der Handoff läuft.** Das `mret` nach S-Mode mit `a0`=hartid und `a1`=DTB wird
  ausgeführt – der Prozessor springt nach 0x8000_0000.
- ⚠️ **Danach bleibt der Kernel (noch) stumm.** Firmware und Handoff tragen bis zum
  Kernel-Einsprung, aber es erscheint kein Linux-Boot-Log. Das ist der aktuell
  **offene Debug-Punkt**.

Zur Diagnose ist bereits Infrastruktur eingebaut. `sbi_c` meldet den allerersten
`ecall` des Kernels:

```c
static int first = 1;
if (first) { first = 0;
    muart_puts("\r\n[SBI: erster ecall eid="); muart_puthex(eid); muart_puts("]\r\n"); }
```

Und `mdiag` macht jede **nicht** delegierte M-Mode-Exception sichtbar, statt sie
still zu überspringen:

```c
void mdiag(void){
    unsigned c,e,t;
    __asm__ volatile("csrr %0,mcause":"=r"(c));
    __asm__ volatile("csrr %0,mepc":"=r"(e));
    __asm__ volatile("csrr %0,mtval":"=r"(t));
    muart_puts("\r\n[M-TRAP] mcause="); muart_puthex(c);
    ...
    for(;;) __asm__ volatile("wfi");
}
```

Bleibt der Kernel stumm, ohne dass `[SBI: erster ecall …]` oder `[M-TRAP …]`
erscheint, dann kommt der Kernel gar nicht erst bis zu seinem ersten `ecall` – er
hängt also in seiner eigenen frühen Boot-Phase (Dekompression,
`relocate_enable_mmu`, Konsolen-Init), bevor er die SBI überhaupt braucht. Erscheint
dagegen `[M-TRAP …]`, verrät `mcause`/`mepc`/`mtval` die Absturzstelle. Dieser
Haken ist bewusst dokumentiert; der nächste Schritt ist, am echten Board zu
beobachten, welche der beiden Meldungen (wenn überhaupt) kommt.

## V8.10 Zusammenfassung

- Der **Reset** setzt `pc=0` (`rv32ima_mmu_core.v`); Adresse 0 ist das mit
  `firmware.hex` vorgeladene **Boot-BRAM** (`is_ram`, `BRAM_WORDS=32768` = 128 KiB).
  Der erste gelesene Befehl *ist* unser Code.
- Der **Startcode** `start_main.S` setzt den Stackpointer, nullt `.bss` und ruft
  `main()` – minimal, CSR-frei, der Kern ist nach Reset ohnehin in M-Mode.
- **`main()`** richtet die SBI ein: `mscratch`, `mtvec=m_trap`, `mideleg=0x222`,
  `medeleg` (Page Faults + U-ecall + misaligned an S). Das ist der Delegationsrahmen,
  den V5 voraussetzt.
- **`load_and_boot()`** meldet `SENDKERNEL`, liest Größen und empfängt Kernel
  (@0x8000_0000) und DTB (@0x807F_0000) ins SDRAM – im `recv()` wird **nichts
  gesendet**, weil der UART kein FIFO hat.
- Der **Handoff** ist ein `mret` nach S-Mode: `MPP=S` (0x0800 in `mstatus`),
  `mepc=0x8000_0000`, `a0`=hartid, `a1`=DTB – die Linux-Boot-Konvention.
- Die Chain **Reset → M → S → (U)** trägt am Board **bis zum Handoff**; danach bleibt
  der Kernel aktuell stumm – ein ehrlich benannter, mit `[SBI …]`/`[M-TRAP …]`
  instrumentierter offener Debug-Punkt.

---

*Siehe auch die Boot-Chain als Überblick in [Kapitel 17](17-boot-chain.md), den
SoC-Aufbau und die Adresskarte in [Kapitel 14](14-soc-top.md) (und Vertiefung V7),
den laufenden SBI-Aufruf in [V4](V4-sbi-aufruf-detail.md) sowie den Trap-/IRQ-Pfad
in [V5](V5-trap-irq-detail.md). Zurück zum [Inhaltsverzeichnis](00-index.md).*
