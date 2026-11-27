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

**Speicherlage der CLINT** (Basis 0x0201_0000):
- `+0x0000` `msip` (Software-Interrupt),
- `+0x4000` `mtimecmp`,
- `+0xBFF8` `mtime`.

⚠️ **Falle (real).** `mtimecmp` ist nach Reset **all-ones** (größtmöglich), damit
der Timer nicht sofort feuert. Will man ihn nutzen, muss man das **obere** Wort auf
0 setzen – sonst bleibt der Vergleichswert riesig und der Timer feuert nie. Dieser
Fehler kostete beim ersten Timer-Test eine Weile Suche.

## 12.3 Der PLIC

Der **PLIC** (Platform-Level Interrupt Controller) sammelt **externe**
Interrupts (von Geräten, z. B. UART) und reicht den wichtigsten an die CPU weiter.
Er regelt:
- **Priorität** jeder Quelle,
- **Freigabe** (enable) je Quelle,
- **Schwelle** (threshold): nur Interrupts über der Schwelle kommen durch,
- **Claim/Complete**: Die CPU „nimmt" den Interrupt (claim → erfährt die Quelle)
  und meldet nach der Bearbeitung „fertig" (complete).

Unser PLIC ist minimal gehalten (ein Kontext, Quellen 1..7) – für unser System mit
SBI-Konsole wird er kaum gebraucht, gehört aber zu einem vollständigen SoC.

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

## 12.6 Delegierter Supervisor-Timer – was Linux nutzt

Der Linux-Kernel läuft in S-Mode und will seinen **Supervisor-Timer-Interrupt**
direkt bekommen. Aber den *Maschinen*-Timer (CLINT) darf nur M-Mode stellen. Die
Lösung ist ein Zusammenspiel von M6 und der Firmware (M8/[Kapitel 16](16-sbi.md)):
Der Kernel bittet per SBI um einen Timer; die M-Mode-Firmware stellt die CLINT und
reicht den Maschinen-Timer-Interrupt als **Supervisor-Timer-Interrupt** an S weiter
(über Delegation + das `STIP`-Bit). Für den Kernel sieht es aus wie ein normaler
Timer – obwohl darunter unsere SBI die Arbeit macht.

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
begleitet.

## 12.8 Zusammenfassung

- M6 bringt **CLINT** (Maschinen-Timer `mtime`/`mtimecmp` + Software-IRQ `msip`)
  und **PLIC** (externe Interrupts, Priorität/Enable/Threshold/Claim).
- Der Timer feuert, sobald **`mtime ≥ mtimecmp`** – das ist der Herzschlag fürs
  Scheduling.
- CLINT/PLIC treiben die **Interrupt-Leitungen** des Kerns; daraus werden Traps.
- Der **delegierte Supervisor-Timer** (via SBI) ist genau das, was Linux braucht.
- **Falle:** `mtimecmp`-Hochwort nach Reset nullen, sonst feuert der Timer nie.
- Verifiziert **selbstprüfend: 3/3**.

Jetzt hat der Kern Rechenkraft, Speicherverwaltung und Zeitgefühl. Was fehlt, ist
*genug Speicher* – die 8 MB SDRAM. Die holen wir im nächsten Kapitel.

---

*Weiter mit [Kapitel 13 – SDRAM: Physik und Controller (M7/M9b.2)](13-sdram.md).*
