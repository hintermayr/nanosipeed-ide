# V13 – Ein Timer-Interrupt von Ende zu Ende (CLINT → Handler) Takt für Takt

[V5](V5-trap-irq-detail.md) hat den Trap- und Interrupt-Pfad des Kerns seziert,
[G11](G11-interrupts-konzept.md) das Prinzip „Interrupt" von Grund auf erklärt und
[K5](K5-code-clint-plic.md) die CLINT-Hardware Register für Register. Hier machen
wir etwas anderes: Wir spielen **einen einzigen periodischen Timer-Tick lückenlos
durch** – von der Taktflanke, an der `mtime` den Vergleichswert erreicht, bis zu dem
Moment, in dem der C-Handler den Timer neu scharf stellt und die Hardware mit `mret`
zurückkehrt. Jede Adresse, jedes Register, jeder Funktionsname ist aus dem echten
Projektcode zitiert: [`test_m6.c`](../test_m6.c) (der selbstprüfende CLINT/PLIC-Test)
und [`clint.v`](../clint.v). Nichts ist erfunden.

Das ist also nicht die Theorie – die steht nebenan –, sondern **das durchgerechnete
Beispiel** mit konkreten Zahlen: Basis `0x02010000`, Increment `400`, Vergleichswert
`mtime+400`, und die berüchtigte all-ones-Falle, die den Timer sonst nie feuern
lässt.

## V13.1 Ziel: ein periodischer Tick

Wir wollen, dass der Kern in festem Abstand unterbrochen wird, Arbeit erledigt (hier:
einen Zähler hochzählen) und automatisch den nächsten Tick plant. Der Mechanismus hat
genau vier Zustände, die sich im Kreis drehen:

1. **Scharf stellen:** `mtimecmp` auf einen Zielwert in der Zukunft setzen.
2. **Warten:** `mtime` läuft frei weiter und zählt jede Taktflanke um 1 hoch.
3. **Feuern:** Sobald `mtime >= mtimecmp`, zieht die CLINT die Leitung `mtip` hoch →
   Maschinen-Timer-Interrupt (`mcause = 0x8000_0007`) → Trap in den Handler.
4. **Rearm:** Der Handler setzt `mtimecmp` neu (wieder in die Zukunft) – damit fällt
   `mtip` sofort wieder, und der Kreis beginnt von vorn.

Ohne Schritt 4 gäbe es genau **einen** Tick und danach einen Dauer-Interrupt, denn
`mtime` bliebe für immer `>= mtimecmp`. Das „periodisch" steckt also allein im Rearm.

## V13.2 Die beteiligten Adressen – alle aus `test_m6.c`

`test_m6.c` definiert die CLINT-Fenster als `volatile`-Zeiger. Das ist die
Speicherkarte, mit der wir im Folgenden arbeiten:

```c
#define CLINT       0x02010000u
#define MSIP        (*(volatile unsigned*)(CLINT+0x0000u))
#define MTIMECMP_L  (*(volatile unsigned*)(CLINT+0x4000u))
#define MTIMECMP_H  (*(volatile unsigned*)(CLINT+0x4004u))
#define MTIME_L     (*(volatile unsigned*)(CLINT+0xBFF8u))
```

| Name | Adresse | Bedeutung |
|------|---------|-----------|
| `CLINT` | `0x0201_0000` | Basis des Core-Local Interruptors |
| `MSIP` | `0x0201_0000` | Software-Interrupt (hier nicht der Timer) |
| `MTIMECMP_L` | `0x0201_4000` | Vergleichswert, unteres 32-Bit-Wort |
| `MTIMECMP_H` | `0x0201_4004` | Vergleichswert, oberes 32-Bit-Wort |
| `MTIME_L` | `0x0201_BFF8` | laufender Zähler, unteres Wort |

Diese Offsets sind kein Zufall, sondern die SiFive/QEMU-Konvention; `clint.v` sagt es
im Kopfkommentar selbst: „0x0000 msip, 0x4000/0x4004 mtimecmp(lo/hi), 0xBFF8/0xBFFC
mtime(lo/hi)". Der obere Teil des Zählers (`MTIME_H` bei `0xBFFC`) wird im Test gar
nicht gelesen – bei einem Takt-Zähler, der pro Takt um 1 wächst, reicht für den
kurzen Simulationslauf das untere Wort.

## V13.3 Wo die Werte herkommen – `clint.v` in Zahlen

Der eigentliche Zähler und der Vergleich leben in `clint.v`. Zwei Zeilen tragen die
ganze Timer-Logik:

```verilog
reg [63:0] mtime, mtimecmp;
...
mtime <= mtime + 64'd1;        // jeder Takt: +1
...
assign mtip = (mtime >= mtimecmp);
```

`mtime` ist also ein simpler 64-Bit-Zähler, der mit jeder steigenden Taktflanke um 1
wächst (Kommentar im Code: „mtime zählt 1/Takt (für die Simulation schnell genug)").
Das Interrupt-Signal `mtip` ist reine Kombinatorik: ein `>=`-Vergleich, der **wahr
bleibt**, solange der Zähler den Vergleichswert erreicht oder überschritten hat. Es
gibt keine Flanke, kein Latch – `mtip` ist genau dann 1, wenn `mtime >= mtimecmp`.

Das Schreiben der Vergleichsregister dekodiert `clint.v` über die unteren Adressbits:

```verilog
wire [15:0] off = addr[15:0];
...
if (wen) case (off)
    16'h4000: mtimecmp[31:0]  <= wdata;
    16'h4004: mtimecmp[63:32] <= wdata;
    ...
```

Ein Schreiben auf `MTIMECMP_L` (Offset `0x4000`) landet also in den unteren 32 Bit
von `mtimecmp`, ein Schreiben auf `MTIMECMP_H` (`0x4004`) in den oberen. Genau diese
beiden Schreibzugriffe braucht der C-Code – mehr nicht.

## V13.4 ⚠️ Die all-ones-Falle

Jetzt der Projektfakt, über den jeder stolpert, der die CLINT zum ersten Mal
anfasst. `clint.v` initialisiert `mtimecmp` auf **lauter Einsen**:

```verilog
initial begin mtime=0; mtimecmp=64'hFFFFFFFFFFFFFFFF; msip=0; end
...
if (!resetn) begin mtime<=0; mtimecmp<=64'hFFFFFFFFFFFFFFFF; msip<=0; end
```

Das ist bewusst so: `mtimecmp = 0xFFFF_FFFF_FFFF_FFFF` ist der größtmögliche 64-Bit-
Wert, also `mtip = (mtime >= mtimecmp)` praktisch nie wahr. Der Timer ist nach Reset
**stumm**, bis Software ihn scharf stellt – genau richtig, damit nicht schon beim
Hochfahren ein Tick hereinplatzt.

Die Falle: Schreibt man aus C nur das untere Wort (`MTIMECMP_L = MTIME_L + 400`),
bleibt das **obere** Wort auf `0xFFFF_FFFF` stehen. Dann ist `mtimecmp` ≈
`0xFFFF_FFFF_0000_0190` – immer noch astronomisch groß, und `mtime` (das bei 0 startet
und pro Takt um 1 wächst) erreicht diesen Wert im Leben nicht. **Der Timer feuert nie.**

Darum macht `test_m6.c` **zuerst** das obere Wort null und erst dann das untere:

```c
CSRS(mie, (1u<<7));        /* MTIE */
MTIMECMP_H = 0u;           /* oberes Wort nullen (Init = all-ones!) */
MTIMECMP_L = MTIME_L + INC;
```

Der Kommentar im Quelltext sagt es wörtlich: *„oberes Wort nullen (Init = all-ones!)"*.
Nach `MTIMECMP_H = 0` ist der Vergleichswert `0x0000_0000_0000_0190` (= 400 plus der
aktuelle `mtime`-Stand), und das erreicht `mtime` in ein paar hundert Takten locker.

💡 **Merksatz.** Bei einem 64-Bit-`mtimecmp`, das nach Reset all-ones ist, gilt
*immer*: erst `*_H` setzen (oder nullen), dann `*_L`. Die Reihenfolge ist auch sonst
die sichere – in der echten RISC-V-Praxis schreibt man beim Hochzählen zuerst `H` auf
einen garantiert-großen Wert, damit es während des Zwei-Wort-Schreibens keinen
versehentlichen Früh-Tick gibt.

## V13.5 Der Aufbau in `main()` – Schritt für Schritt

So richtet `test_m6.c` den Timer ein. Jede Zeile hat ihren Zweck:

```c
void main(void){
    ps("M6\n");
    CSRW(mtvec, (unsigned)&m_isr);   /* 1: Handler-Adresse eintragen   */
    CSRS(mstatus, (1u<<3));          /* 2: globales MIE (mstatus.MIE=1) */

    /* --- Timer-Interrupt --- */
    CSRS(mie, (1u<<7));              /* 3: MTIE freigeben (mie Bit 7)   */
    MTIMECMP_H = 0u;                 /* 4: all-ones-Falle entschärfen   */
    MTIMECMP_L = MTIME_L + INC;      /* 5: scharf stellen (INC=400)     */
    while (tcount < 3u) { }          /* 6: auf 3 Ticks warten           */
    CSRC(mie, (1u<<7));              /* 7: Timer wieder aus             */
    CHK(tcount >= 3u);
    ...
```

Die drei CSR-Makros sind dünne Inline-Assembler-Hüllen:

```c
#define CSRS(csr,v) __asm__ volatile("csrs "#csr",%0"::"r"(v))  // Bits setzen
#define CSRC(csr,v) __asm__ volatile("csrc "#csr",%0"::"r"(v))  // Bits löschen
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))  // ganzes CSR schreiben
```

Was jeder Schritt bewirkt – und wie er in die vier Bedingungen aus [V5.7](V5-trap-irq-detail.md)
einzahlt (anstehend, freigegeben, global erlaubt, Ebene passt):

| # | Code | CSR/Register | Wirkung |
|---|------|--------------|---------|
| 1 | `CSRW(mtvec, &m_isr)` | `mtvec` | Trap-Handler-Adresse (direkter Modus, [V5.5](V5-trap-irq-detail.md)) |
| 2 | `CSRS(mstatus, 1<<3)` | `mstatus.MIE` | **global erlaubt** – M-Interrupts scharf (Bedingung 3) |
| 3 | `CSRS(mie, 1<<7)` | `mie.MTIE` | **freigegeben** – Timer-Bit (Bedingung 2) |
| 4 | `MTIMECMP_H = 0` | `mtimecmp[63:32]` | all-ones-Falle entschärfen |
| 5 | `MTIMECMP_L = MTIME_L+400` | `mtimecmp[31:0]` | Vergleichswert in die nahe Zukunft |

Nach Schritt 5 sind alle Weichen gestellt. Jetzt ist es nur noch eine Frage von
Takten, bis `mtime` den Vergleichswert erreicht.

📐 **Rechnung zum Vergleichswert.** Angenommen, beim Lesen von `MTIME_L` steht der
Zähler auf `mtime = N`. Dann schreibt Schritt 5 `mtimecmp = N + 400`. Zwischen dem
Lesen und dem Feuern vergehen also mindestens ~400 Takte. Bei dem simplen 1/Takt-
Zähler bedeutet das: Der Trap kommt nach rund 400 Simulations-Takten – klein genug,
dass der selbstprüfende Lauf in Sekunden drei Ticks sieht, groß genug, dass der
Handler sauber zu Ende läuft, bevor der nächste Tick ansteht.

## V13.6 Der Moment des Feuerns – `mtip` wird 1

Jetzt zoomen wir auf die eine Taktflanke, an der der Zähler sein Ziel erreicht.
`clint.v` rechnet rein kombinatorisch:

```verilog
assign mtip = (mtime >= mtimecmp);
```

Solange `mtime < N+400`, ist `mtip = 0`. In dem Takt, in dem `mtime` von `N+399` auf
`N+400` springt, wird `mtime >= mtimecmp` wahr und **`mtip` geht auf 1**. Diese
Leitung ist in `tb_m6.v` direkt mit dem CPU-Eingang `irq_timer` verdrahtet:

```verilog
clint u_clint(.clk(clk), ..., .mtip(mtip), .msip_o(msip));
rv32ima_mmu_core cpu (..., .irq_timer(mtip), .irq_soft(msip), .irq_ext(meip));
```

Im Kern spiegelt die Logik aus [V5.4](V5-trap-irq-detail.md) `irq_timer` in das
Standard-`mip`-Bit 7 (MTIP):

```verilog
wire [31:0] mip_live = (csr_mip & ~32'h00000888)
                     | ...
                     | (irq_timer ? 32'h00000080 : 0)   // Bit 7 = MTIP
                     | ...
```

Und erst jetzt greifen die vier Bedingungen aus V5.7 ineinander:

- **anstehend:** `mip_live[7] = 1` (weil `irq_timer = mtip = 1`). ✅
- **freigegeben:** `mie[7] = 1` (Schritt 3 oben). ✅
- **global erlaubt:** Kern läuft in M mit `mstatus.MIE = 1` (Schritt 2). ✅
- **Ebene passt:** Maschinen-Timer wird nicht delegiert (`mideleg[7]=0`) → immer M. ✅

`irq_act = mip_live & mie` hat damit Bit 7 gesetzt, `irq_num = 7`, `take_irq = 1`.
Der Kern nimmt den Interrupt an der nächsten `S_FETCH`-Grenze an.

## V13.7 Der Trap-Eintritt – was die Hardware in einer Flanke tut

Das ist der inline-Pfad aus [V5.7](V5-trap-irq-detail.md), hier mit unseren konkreten
Werten. In einer einzigen Taktflanke schreibt der Kern:

| CSR/Register | vorher | nachher |
|--------------|--------|---------|
| `mepc` | – | `pc` des Befehls, der *gleich* geholt worden wäre |
| `mcause` | – | `0x8000_0007` (int=1, cause=7 = Machine Timer) |
| `mtval` | – | 0 |
| `mstatus.MPIE` | = altes MIE (=1) | gesichert |
| `mstatus.MIE` | 1 | **0** (keine verschachtelten Ticks im Handler) |
| `mstatus.MPP` | – | M (vorherige Ebene) |
| `priv` | M | M |
| `pc` | laufendes Programm | `mtvec` → `m_isr` |

⚠️ **`mepc` ist der aktuelle `pc`, nicht `pc+4`.** Beim Interrupt wurde noch kein
Befehl ausgeführt (wir sind am Anfang von `S_FETCH`), darum `mepc <= pc` – der
unterbrochene Befehl wird nach `mret` ganz normal nachgeholt. Das ist der Unterschied
zum `ecall` aus [V4](V4-sbi-aufruf-detail.md), wo der Handler `mepc += 4` rechnen muss.
Hier **darf** der Handler `mepc` nicht anfassen, sonst überspränge er einen Befehl.

Weil die Hardware `mstatus.MIE` beim Eintritt auf 0 zieht, ist der Handler gegen
weitere Timer-Ticks geschützt, bis `mret` `MIE` aus `MPIE` wiederherstellt. Das ist
wichtig: Es gibt genau einen Handler-Durchlauf pro Tick.

## V13.8 Der C-Handler – `m_isr` mit `interrupt("machine")`

Jetzt läuft `m_isr`. Das GCC-Attribut `interrupt("machine")` sorgt dafür, dass der
Compiler **selbst** den Prolog (alle benutzten Register retten), den Epilog
(wiederherstellen) und am Ende ein **`mret`** statt eines normalen `ret` erzeugt – ein
reiner C-Interrupt-Handler, ohne handgeschriebenes Assembler-Trampolin wie in
[V4](V4-sbi-aufruf-detail.md):

```c
void __attribute__((interrupt("machine"))) m_isr(void){
    unsigned c; __asm__ volatile("csrr %0, mcause":"=r"(c));
    if (c & 0x80000000u) {                 /* oberstes Bit: Interrupt? */
        unsigned code = c & 0xffu;
        if (code==7u) {                     /* Maschinen-Timer         */
            tcount++;
            MTIMECMP_L = MTIME_L + INC;      /* neu scharf stellen      */
        } else if (code==3u) {              /* Maschinen-Software      */
            MSIP = 0u; sflag = 1u;
            CSRC(mie, (1u<<3));
        } else if (code==11u) {             /* extern (PLIC)           */
            ...
        }
    }
}
```

Der Timer-Zweig ist winzig und macht genau zwei Dinge:

1. **`tcount++`** – die „Nutzlast". In einem echten Betriebssystem stünde hier das
   Fortschalten der Systemzeit und der Scheduler-Tick; hier ist es der Zähler, an dem
   der Test den Erfolg misst (`tcount` ist `volatile`, damit die `while`-Schleife in
   `main` die Änderung sieht).
2. **`MTIMECMP_L = MTIME_L + INC`** – der **Rearm**. Der Handler liest den *jetzigen*
   `mtime`-Stand und legt den nächsten Vergleichswert wieder `INC = 400` Takte in die
   Zukunft.

🔧 **Warum der Rearm `mtip` sofort fallen lässt.** In dem Moment, in dem
`MTIMECMP_L = MTIME_L + 400` geschrieben ist, ist `mtimecmp` wieder größer als der
aktuelle `mtime` → `(mtime >= mtimecmp)` wird falsch → **`mtip` geht auf 0**. Täte der
Handler das nicht, bliebe `mtip` dauernd 1, und nach dem `mret` (das `MIE` wieder auf 1
setzt) stünde sofort der nächste Trap an – eine Endlos-Trap-Schleife, in der kein
Vordergrund-Code mehr liefe. Der Rearm ist also nicht Kür, sondern Pflicht.

Beachte auch: Der Handler prüft **erst** `c & 0x80000000u` (ist es überhaupt ein
Interrupt und keine Exception?) und **dann** `code = c & 0xff`. Genau die Kodierung
aus [V5.3](V5-trap-irq-detail.md): oberstes Bit = int-Flag, untere Bits = Ursache. Für
den Maschinen-Timer ist das `0x8000_0007`, also `code == 7`.

## V13.9 Die Rückkehr – `mret`

Am Ende von `m_isr` steht kein sichtbares `return` mit Hardware-Bezug – das `mret`
hat der Compiler wegen `interrupt("machine")` eingefügt. Es dreht die Sicherung aus
V13.7 exakt um (siehe [V5.6](V5-trap-irq-detail.md)):

| Register | Aktion bei `mret` |
|----------|-------------------|
| `mstatus.MIE` | ← `MPIE` (war 1) → Interrupts wieder scharf |
| `mstatus.MPIE` | ← 1 |
| `mstatus.MPP` | ← U (Spec: niedrigste Ebene) |
| `pc` | ← `mepc` → der unterbrochene Befehl läuft nach |

Danach ist der Kern exakt im Zustand von vor dem Tick – nur dass `tcount` um 1 höher
steht und `mtimecmp` schon den nächsten Termin trägt. Sobald `mtime` wieder `+400`
Takte weiter ist, feuert `mtip` erneut, und der Kreis aus V13.1 schließt sich.

## V13.10 Der ganze Ablauf als Sequenz

```mermaid
sequenceDiagram
    participant T as CLINT (mtime/mtimecmp)
    participant HW as Kern (Trap-Logik, S_FETCH)
    participant ISR as m_isr (C, M-Mode)
    participant M as main (Vordergrund)
    M->>T: MTIMECMP_H=0; MTIMECMP_L = mtime+400 (scharf stellen)
    Note over T: mtime zählt 1/Takt hoch ...
    T->>T: mtime >= mtimecmp -> mtip = 1
    T->>HW: irq_timer = 1 (-> mip_live Bit 7 = MTIP)
    HW->>HW: take_irq, irq_num=7: mepc<-pc, mcause<-0x80000007
    HW->>HW: MPIE<-MIE, MIE<-0, MPP<-M; pc<-mtvec
    HW->>ISR: Sprung nach m_isr (GCC-Prolog rettet Register)
    ISR->>ISR: mcause lesen, Bit31 & code==7 -> Timer
    ISR->>ISR: tcount++
    ISR->>T: MTIMECMP_L = mtime+400 (REARM -> mtip faellt auf 0)
    ISR->>HW: GCC-Epilog + mret
    HW->>M: MIE<-MPIE, pc<-mepc (weiter, als waere nichts gewesen)
    Note over T: mtime laeuft weiter bis zum naechsten +400 ...
```

## V13.11 Dasselbe als Zeit-/Takt-Diagramm

Die waagerechte Achse ist die Zeit in `mtime`-Takten; angenommen, `main` liest beim
Scharfstellen `mtime = N`:

```
 mtime:   N        N+200       N+400                 N+800
          |----------|-----------|----------->|---------|----------->
                                 ^feuert                ^feuert
 mtimecmp: ========= N+400 ===============>|== N+800 ===========>|
                                           ^Rearm im ISR         ^Rearm
 mtip:    ______________________________|‾|_________________|‾|______
                                        (1 Takt, dann Rearm) (1 Takt)
 mstatus
   .MIE:  ‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾|___|‾‾‾‾‾‾‾‾‾‾‾‾‾|___|‾‾‾‾‾‾
                                        (0 im Handler)     (0 im Handler)
 tcount:  0 ----------------------------> 1 -------------> 2 ------->
```

Lesart: `mtimecmp` ist eine Treppe, die bei jedem Tick um `INC = 400` nach oben
springt (der Rearm). `mtip` ist nur einen winzigen Moment 1 – vom Erreichen des
Vergleichswerts bis der Handler `mtimecmp` neu setzt. `mstatus.MIE` fällt beim
Trap-Eintritt auf 0 und kommt mit `mret` zurück auf 1. `tcount` steigt pro Tick um 1;
genau das wartet `main` mit `while (tcount < 3u)` ab. Der Abstand zwischen zwei
feuernden Flanken ist konstant `INC` Takte – **das ist das „periodisch".**

## V13.12 Der Weg bis zum S-Mode (bei Linux)

Im Test läuft alles in M-Mode: Der Maschinen-Timer trifft direkt `m_isr`. Unter Linux
ist der Timer-Tick der des **Scheduler**, und der soll in **S-Mode** ankommen, nicht
bei der Firmware. Dafür gibt es zwei Wege, beide schon in diesem Projekt angelegt:

- **Delegation** ([V5.8](V5-trap-irq-detail.md)): Steht `mideleg[5]` (Supervisor-Timer),
  landet ein Supervisor-Timer-Interrupt (`scause = 0x8000_0005`) direkt in `stvec`,
  und der Kernel kehrt mit `sret` selbst zurück – ganz ohne M-Firmware.
- **SBI-Weiterleitung** ([V4.7](V4-sbi-aufruf-detail.md), [Kapitel 16](16-sbi.md)): Der
  Maschinen-Timer bleibt in M, die SBI-Firmware schaltet ihn im Handler ab und setzt
  stattdessen das **Supervisor-Timer-Bit `mip.STIP`** für den Kernel. Der Kernel
  programmiert seinen nächsten Tick über den SBI-Ruf `set_timer` (`mtimecmp` setzen) –
  das ist exakt der Rearm aus V13.8, nur dass ihn jetzt die Firmware im Auftrag des
  Kernels macht.

Der Kern-Mechanismus bleibt in beiden Fällen identisch zu dem, was wir hier
durchgespielt haben: `mtime` erreicht `mtimecmp` → `mtip` → Trap → Rearm. Nur die
Zieladresse (`mtvec` vs. `stvec`) und der Programmierer des nächsten Termins (ISR vs.
SBI) unterscheiden sich. Details stehen in [V4](V4-sbi-aufruf-detail.md) und
[Kapitel 16](16-sbi.md); hier genügt die Einordnung.

## V13.13 Selbstprüfend verifiziert

Das ist kein Gedankenexperiment. `sim_m6.sh` baut `test_m6.c` gegen `tb_m6.v`
(CPU + RAM + UART + CLINT + PLIC) und lässt es laufen. `main` zählt mit:

```c
while (tcount < 3u) { }        /* auf 3 Timer-Ticks warten */
CSRC(mie, (1u<<7));            /* Timer aus */
CHK(tcount >= 3u);             /* Tick 1 von 3 */
```

`CHK` erhöht `total` und bei Erfolg `pass`; am Ende druckt der Test `PASS pass/total`.
Der Timer-Tick ist der erste der drei Checks (Timer, Software, extern/PLIC). Erwartete
Ausgabe laut `sim_m6.sh`:

```
M6
PASS 3/3
```

Die `3/3` heißen: Alle drei Interrupt-Arten feuern und werden korrekt bedient – der
Timer-Pfad, den dieses Kapitel durchgespielt hat, ist Teil davon und bestätigt, dass
der Rearm funktioniert (sonst bliebe `tcount` bei 1 und der Lauf liefe in den TIMEOUT
aus `tb_m6.v`).

## V13.14 Zusammenfassung

- Ein periodischer Tick ist der Kreis **scharf stellen → warten → feuern → rearm**.
  Das „periodisch" steckt allein im Rearm (`MTIMECMP_L = MTIME_L + 400`).
- Die CLINT liegt bei **`0x0201_0000`**; `mtimecmp` bei `+0x4000/+0x4004`, `mtime` bei
  `+0xBFF8`. `mtime` zählt 1/Takt, `mtip = (mtime >= mtimecmp)` ist reine Kombinatorik.
- **⚠️ all-ones-Falle:** `mtimecmp` startet als `0xFFFF_FFFF_FFFF_FFFF`. Ohne
  `MTIMECMP_H = 0` bleibt der Vergleichswert astronomisch – der Timer feuert nie.
  Darum: erst `*_H`, dann `*_L`.
- Freigabe: `mtvec` → Handler, `mstatus.MIE` (global), `mie.MTIE` (Bit 7). Dann
  greifen die vier Bedingungen aus [V5.7](V5-trap-irq-detail.md): `irq_num = 7`,
  `mcause = 0x8000_0007`.
- Der C-Handler **`m_isr`** mit `interrupt("machine")` liefert Prolog/Epilog/`mret`
  vom Compiler; er prüft `mcause`, zählt `tcount++` und stellt mit dem Rearm `mtip`
  sofort wieder auf 0.
- Unter Linux geht derselbe Tick per **Delegation** (→ `stvec`) oder **SBI**
  (`mip.STIP`, `set_timer`) in den S-Mode – Mechanismus identisch, nur Ziel und
  Programmierer wechseln.
- **Verifiziert:** `sim_m6.sh` → `PASS 3/3`.

---

*Siehe auch [V5 – Trap-/Interrupt-Pfad Takt für Takt](V5-trap-irq-detail.md) (die
Maschinerie), [G11 – Interrupts, das Konzept](G11-interrupts-konzept.md) (das
Prinzip), [K5 – CLINT & PLIC im Code](K5-code-clint-plic.md) (die Hardware-Register)
und [Kapitel 12 – CLINT & PLIC](12-clint-plic.md) (die Übersicht).*
