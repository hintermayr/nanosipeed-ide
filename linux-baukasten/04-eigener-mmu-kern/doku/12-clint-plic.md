# Kapitel 12 – CLINT & PLIC: Timer und Interrupts (M6)

Der Prozessor kann jetzt alles rechnen und übersetzen – aber er hat kein
**Zeitgefühl** und bekommt nichts von der Außenwelt mit. Meilenstein M6 ergänzt
zwei kleine, aber unverzichtbare Peripheriebausteine: **CLINT** (Timer +
Software-Interrupt) und **PLIC** (externe Interrupts). Dateien: `clint.v`,
`plic.v`.

## 12.1 Warum ein Timer? Der Herzschlag des Betriebssystems

Ein Betriebssystem muss die CPU regelmäßig „zurückholen", um zwischen Prozessen
umzuschalten (Scheduling) und die Zeit zu führen. Dafür braucht es einen **Timer-
Interrupt**: ein Signal, das in festen Abständen die CPU unterbricht. Ohne ihn
könnte ein Nutzerprogramm die CPU für immer belegen.

Man unterscheidet grob drei Interrupt-Quellen, die ein RISC-V-Kern kennen muss:
- **Timer** – „die Zeit ist um" (CLINT, `mtime`/`mtimecmp`),
- **Software** – „ein anderer Kontext oder Kern will mich wecken" (CLINT, `msip`),
- **Extern** – „ein Gerät meldet sich" (PLIC, z. B. UART, Netzwerk, Tastatur).

Genau diese drei bedienen CLINT und PLIC gemeinsam.

## 12.2 Die CLINT

Die **CLINT** (Core-Local Interruptor) liefert zwei Dinge:
- den **Maschinen-Timer** (`mtime` und `mtimecmp`),
- den **Software-Interrupt** (`msip`).

**Der Timer** besteht aus zwei 64-Bit-Zählern:
- `mtime` – zählt ununterbrochen hoch (bei uns +1 pro Takt, also mit 27 MHz).
- `mtimecmp` – ein Vergleichswert, den Software setzt.

Die Regel: **Sobald `mtime ≥ mtimecmp`, feuert der Timer-Interrupt** (das Bit
`MTIP` in `mip`). Will man „in 1 ms wieder geweckt werden", setzt man
`mtimecmp = mtime + (27000)` (27 MHz → 27000 Takte = 1 ms).

```verilog
always @(posedge clk) begin
    mtime <= mtime + 1;                 // Zeit läuft
    mtip  <= (mtime >= mtimecmp);       // Interrupt, wenn Vergleichswert erreicht
end
```

📐 **Diagramm – der Timer feuert:**

```
   mtime      0 ─── steigt ───► ... ─────► mtimecmp ──► ...
                                              │
   mtip   ___________________________________▔▔▔▔▔▔▔▔  ← Interrupt ab hier
```

Der `msip`-Teil ist noch einfacher: Ein einziges Bit, das Software setzt und löscht.
Es dient dazu, einen **Software-Interrupt** auszulösen – in einem Mehrkernsystem, um
einen anderen Kern zu wecken (Inter-Processor Interrupt), bei uns vor allem als
testbarer, jederzeit auslösbarer Interrupt.

**Speicherlage der CLINT** (Basis 0x0201_0000):

| Offset | Register | Breite | Bedeutung |
|--------|----------|--------|-----------|
| `+0x0000` | `msip` | 32 Bit | Bit 0 = Software-Interrupt an/aus |
| `+0x4000` | `mtimecmp` | 64 Bit | Vergleichswert (zwei 32-Bit-Wörter) |
| `+0xBFF8` | `mtime` | 64 Bit | laufende Zeit (zwei 32-Bit-Wörter) |

⚠️ **Falle (real).** `mtimecmp` ist nach Reset **all-ones** (größtmöglich), damit
der Timer nicht sofort feuert. Will man ihn nutzen, muss man das **obere** Wort auf
0 setzen – sonst bleibt der Vergleichswert riesig und der Timer feuert nie. Dieser
Fehler kostete beim ersten Timer-Test eine Weile Suche.

💡 **Hintergrund – das 64-Bit-Schreiben.** Weil `mtime` und `mtimecmp` 64 Bit breit
sind, der Bus aber 32 Bit, schreibt man sie in **zwei Hälften**. Die saubere
Reihenfolge: erst das obere Wort auf all-ones (oder einen sicher großen Wert) setzen,
dann das untere Wort, dann das obere auf den echten Wert. So wird die Vergleichs-
bedingung nie versehentlich für einen Bruchteil einer Mikrosekunde wahr.

## 12.3 Der PLIC

Der **PLIC** (Platform-Level Interrupt Controller) sammelt **externe**
Interrupts (von Geräten, z. B. UART) und reicht den wichtigsten an die CPU weiter.
Er regelt:
- **Priorität** jeder Quelle,
- **Freigabe** (enable) je Quelle,
- **Schwelle** (threshold): nur Interrupts über der Schwelle kommen durch,
- **Claim/Complete**: Die CPU „nimmt" den Interrupt (claim → erfährt die Quelle)
  und meldet nach der Bearbeitung „fertig" (complete).

Der **Claim/Complete-Zyklus** ist das Herzstück und läuft so ab: Mehrere Geräte
können gleichzeitig anstehen. Liest die CPU das **Claim-Register**, nennt der PLIC
die Nummer der höchstprioren anstehenden Quelle *und* markiert sie als „in
Bearbeitung" (sie feuert also nicht erneut, solange sie läuft). Nach der Behandlung
schreibt die CPU dieselbe Nummer ins **Complete-Register** zurück – erst dann darf
diese Quelle wieder einen Interrupt auslösen. Das verhindert, dass ein noch nicht
quittierter Interrupt eine Endlosschleife von Traps erzeugt.

Unser PLIC ist minimal gehalten (ein Kontext, Quellen 1..7) – für unser System mit
SBI-Konsole wird er kaum gebraucht, gehört aber zu einem vollständigen SoC.

**Speicherlage des PLIC** (Basis 0x0C00_0000, vereinfachtes Register-Set):

| Offset | Register | Bedeutung |
|--------|----------|-----------|
| `+0x000004 .. +0x00001C` | `priority[1..7]` | Priorität je Quelle 1..7 |
| `+0x001000` | `pending` | Bitmaske der anstehenden Quellen |
| `+0x002000` | `enable` | Bitmaske der freigegebenen Quellen (Kontext 0) |
| `+0x200000` | `threshold` | Schwelle für Kontext 0 |
| `+0x200004` | `claim/complete` | Lesen = Claim, Schreiben = Complete |

## 12.4 Wie die Interrupts zur CPU kommen

CLINT und PLIC treiben drei Interrupt-Leitungen in den Kern (die wir schon in M4
vorbereitet haben):
```verilog
rv32ima_mmu_core cpu(
    .irq_timer(mtip),      // von der CLINT
    .irq_soft (msip),      // von der CLINT
    .irq_ext  (meip),      // vom PLIC
    ...);
```
Im Kern setzen diese Leitungen die entsprechenden Bits in `mip`. Ist der passende
Interrupt in `mie` freigegeben und global erlaubt (`mstatus.MIE`), löst die CPU
einen **Trap** aus (siehe [Kapitel 10](10-privilegien-csr-traps.md)) – sie springt
in den Handler. So wird aus einem Hardware-Signal ein kontrollierter Sprung in die
Software.

Der ganze Pfad von der Quelle bis zum Trap sieht so aus:

```mermaid
flowchart LR
  TQ["mtime groesser gleich mtimecmp"] --> CL1["CLINT · Leitung mtip"]
  SQ["Schreiben in msip"] --> CL2["CLINT · Leitung msip"]
  EQ["Geraet · z B UART"] --> PL["PLIC · Prioritaet und Claim · Leitung meip"]
  CL1 --> P7["mip Bit 7 · MTIP"]
  CL2 --> P3["mip Bit 3 · MSIP"]
  PL --> P11["mip Bit 11 · MEIP"]
  P7 --> GATE["pro Bit · mie freigegeben · und mstatus MIE global erlaubt"]
  P3 --> GATE
  P11 --> GATE
  GATE -->|Bedingung erfuellt| TRAP["Trap · mcause gesetzt · Sprung in Handler"]
  GATE -->|gesperrt| WAIT["bleibt pending · wartet"]
```

Die drei `mip`-Bits und ihre Partner in `mie` sind die zentrale Schnittstelle:

| Bit | Name | `mip` (pending) | `mie` (enable) | Quelle | mcause bei Trap |
|-----|------|-----------------|----------------|--------|-----------------|
| 3 | Software | MSIP | MSIE | CLINT `msip` | `0x8000_0003` |
| 7 | Timer | MTIP | MTIE | CLINT `mtime`/`mtimecmp` | `0x8000_0007` |
| 11 | Extern | MEIP | MEIE | PLIC | `0x8000_000b` |

Das höchste Bit (31) in `mcause` ist gesetzt, weil es ein **Interrupt** ist (im
Gegensatz zu einer synchronen Exception, bei der Bit 31 = 0 ist).

## 12.5 Die Interrupt-Priorität im Kern

Mehrere Interrupts können gleichzeitig anstehen. RISC-V gibt eine Reihenfolge vor
(extern > Software > Timer, M vor S). Der Kern wählt den höchstprioren
freigegebenen und nicht delegierten Interrupt:
```verilog
if      (irq_m[11]) irq_num = 11;   // Maschinen-extern
else if (irq_m[3])  irq_num = 3;    // Maschinen-Software
else if (irq_m[7])  irq_num = 7;    // Maschinen-Timer
else if (irq_s[9])  irq_num = 9;    // Supervisor-extern
// ... usw.
```
Diese `if/else`-Kette ist die Prioritätslogik in Reinform: Das erste zutreffende
Bit gewinnt, der Rest bleibt stehen und kommt beim nächsten Durchlauf dran. Weil
Maschinen-Interrupts vor Supervisor-Interrupts geprüft werden, kann die Firmware
(M-Mode) immer die Kontrolle behalten, selbst wenn der Kernel (S-Mode) gerade einen
Supervisor-Interrupt bearbeiten würde.

## 12.6 Delegierter Supervisor-Timer – was Linux nutzt

Der Linux-Kernel läuft in S-Mode und will seinen **Supervisor-Timer-Interrupt**
direkt bekommen. Aber den *Maschinen*-Timer (CLINT) darf nur M-Mode stellen. Die
Lösung ist ein Zusammenspiel von M6 und der Firmware (M8/[Kapitel 16](16-sbi.md)):
Der Kernel bittet per SBI um einen Timer; die M-Mode-Firmware stellt die CLINT und
reicht den Maschinen-Timer-Interrupt als **Supervisor-Timer-Interrupt** an S weiter
(über Delegation + das `STIP`-Bit). Für den Kernel sieht es aus wie ein normaler
Timer – obwohl darunter unsere SBI die Arbeit macht.

Schematisch:

```mermaid
flowchart LR
  K["Linux-Kernel in S-Mode"] -->|SBI set-timer| FW["M-Mode-Firmware · SBI"]
  FW -->|setzt mtimecmp| CLINT["CLINT"]
  CLINT -->|MTIP feuert| FW2["M-Mode-Trap-Handler"]
  FW2 -->|loescht MTIE · setzt STIP| DELEG["Delegation an S-Mode"]
  DELEG -->|erscheint als Supervisor-Timer| K
```

## 12.7 Verifikation: selbstprüfend, 3/3

Der Test (`test_m6.c`) nutzt einen C-Interrupt-Handler (GCC-Attribut
`interrupt("machine")`, das automatisch Kontext rettet und `mret` macht) und prüft
drei Interrupts:
- **Timer** (mcause 0x8000_0007),
- **Software** (0x8000_0003),
- **Externer PLIC-Interrupt** (0x8000_000b) mit Claim/Complete.

🔧 **Praxis:**
```bash
./sim_m6.sh      # erwartet: PASS 3/3
```

💡 **Hintergrund – `interrupt("machine")`.** Dieses GCC-Attribut macht aus einer
normalen C-Funktion einen vollwertigen Interrupt-Handler: Der Compiler fügt am
Anfang das Retten aller benutzten Register ein und am Ende ein `mret`. So kann man
Interrupt-Handler bequem in C schreiben – ein Werkzeug, das uns bis zur SBI
begleitet. Ein typischer Timer-Handler, kommentiert:
```c
// Maschinen-Interrupt-Handler: Compiler rettet Register und macht mret selbst
void __attribute__((interrupt("machine"))) trap_handler(void) {
    unsigned long cause;
    asm volatile("csrr %0, mcause" : "=r"(cause));
    if (cause == 0x80000007UL) {        // Maschinen-Timer-Interrupt
        // naechsten Weckruf setzen: mtimecmp = mtime + 27000 (= 1 ms)
        volatile uint64_t *mtime    = (uint64_t*)0x0200BFF8;
        volatile uint64_t *mtimecmp = (uint64_t*)0x02004000;
        *mtimecmp = *mtime + 27000;     // sonst feuert der Timer sofort erneut
    }
}
```

## 12.8 Zusammenfassung

- M6 bringt **CLINT** (Maschinen-Timer `mtime`/`mtimecmp` + Software-IRQ `msip`)
  und **PLIC** (externe Interrupts, Priorität/Enable/Threshold/Claim).
- Der Timer feuert, sobald **`mtime ≥ mtimecmp`** – das ist der Herzschlag fürs
  Scheduling.
- CLINT/PLIC treiben die **Interrupt-Leitungen** des Kerns; die setzen `mip`-Bits
  (3/7/11), und mit `mie` + `mstatus.MIE` werden daraus **Traps**.
- Der **PLIC-Claim/Complete-Zyklus** verhindert wiederholtes Feuern derselben
  Quelle.
- Der **delegierte Supervisor-Timer** (via SBI) ist genau das, was Linux braucht.
- **Falle:** `mtimecmp`-Hochwort nach Reset nullen, sonst feuert der Timer nie.
- Verifiziert **selbstprüfend: 3/3**.

Jetzt hat der Kern Rechenkraft, Speicherverwaltung und Zeitgefühl. Was fehlt, ist
*genug Speicher* – die 8 MB SDRAM. Die holen wir im nächsten Kapitel.

---

*Weiter mit [Kapitel 13 – SDRAM: Physik und Controller (M7/M9b.2)](13-sdram.md).*
