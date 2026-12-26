# Forwarding für rv32ima_mmu_pipe.v – Messung, Entwurf, offene Design-Entscheidung

## Warum (gemessen, nicht geraten)

Der End-zu-Ende-INT8-CNN-Benchmark (`../kern_mit_neuraler_CPU/`, läuft durch den echten
`soc_pipe_top` + diesen Kern) wurde mit einem Profiling-Zähler auf `u_core.stall`
vermessen:

```
216 128 Takte gesamt
 97 276 Takte  = reine Interlock-Bubbles   -> ~45 %
  1 032 Takte  = EX-Stalls (MDU/PTW, bleibt)
 ~32 200 Takte = NPU-MMIO (~14 %)
 ~11 000 Takte = test-only Prüfsumme (~4 %)
```

**~45 % der Laufzeit steht die Pipeline wegen Datenhazards still.** Das ist der mit
Abstand größte Einzelposten und gilt für **jede** Last auf dem Kern (nicht nur das CNN).
Forwarding ist damit der breiteste Durchsatz-Hebel – größer als jede NPU-Interface-HW
(Batch-Modus: ~0 %) und jede MHz-Jagd (Fmax-Deckel 50 MHz < Multi-Cycle 68).

## Die Interlock-Logik heute (ohne Forwarding)

`rv32ima_mmu_pipe.v`, ~Zeile 961:

```verilog
assign stall = id_valid && (hz1 || hz2);
// hz1/hz2: rs1/rs2 (ID) == idex_rd (EX) | exmem_rd (MEM) | memwb_rd (WB), bei reg_write
```

ID stallt, bis **alle drei** Stufen vor ihr das Quellregister geschrieben haben. Dadurch
sind `idex_rv1/idex_rv2` (in ID gelesen, am ID/EX-Rand gelatcht) beim EX-Gebrauch immer
final – das ist die Annahme, auf der der ganze Kern ruht.

## Entwurf (klassisches EX-Forwarding)

Pro Quelloperand des Befehls in EX (`idex_rs1`/`idex_rs2`) einen Mux vor die ALU:

```
fwd_rv1 = (exmem_reg_write && exmem_rd==idex_rs1 && idex_rs1!=0) ? exmem_alu
        : (memwb_reg_write && memwb_rd==idex_rs1 && idex_rs1!=0) ? wb_data
        : idex_rv1;   // MEM hat Vorrang vor WB (neuer)
```

Interlock NUR noch für echten **Load-Use** behalten (Produzent in EX ist ein LOAD – dessen
Daten sind erst nach MEM da; 1 Bubble bleibt). MDU/AMO laufen weiter über `ex_stall`/
`mem_stall` (unverändert). Damit fällt der Großteil der ~45 % weg.

## OFFENE DESIGN-ENTSCHEIDUNG (der Haken)

**Forwarding kollidiert mit der Fmax-kritischen dTLB-Optimierung.** Diese berechnet die
Lade/Speicher-Adresse schon in ID vor:

```verilog
idex_data_va <= rv1 + imm;   // Zeile 227 – holt den 32-Bit-Carry-Addierer aus EX
```

Das setzt voraus, dass `rv1` in ID final ist – was nur der Interlock garantiert. Mit
Forwarding ist `rv1` erst in EX bekannt (als `fwd_rv1`). Also müsste die Adresse wieder in
EX gerechnet werden: `data_va = fwd_rv1 + imm`. Genau dieser 32-Bit-Addierer wurde durch
die dTLB-Opt aus EX entfernt (44,41 → 50,21 MHz, siehe [[pipeline-soc-core]] / S15). Er
würde zurückkehren und läge dann **vor** dem dTLB-Lookup im kritischen Pfad.

### Zwei Auswege – eine echte CPI-vs-Fmax-Abwägung (vom Nutzer zu entscheiden):

1. **Forwarding voll, Adresse zurück nach EX.** Maximaler CPI-Gewinn (~45 % Bubbles weg),
   aber der Adress-Addierer ist wieder im EX-dTLB-Pfad → Fmax fällt vermutlich Richtung
   44 MHz zurück. Für das Board-Ziel 43,875 MHz gerade noch ok (Marge wird knapp).

2. **Nur Load-Use-Adresse interlocken, ALU-Forwarding sonst.** Loads/Stores, deren
   Basisregister `rs1` von einem direkt davor liegenden Befehl kommt, weiter interlocken
   (dann bleibt `idex_data_va` aus ID gültig) – aber für alle ALU/Branch/CSR-Operanden
   forwarden. Kompromiss: der Großteil der Bubbles (ALU-Ketten wie `pack4`, Index-Arithmetik)
   fällt weg, der Adress-Pfad bleibt schnell. Weniger CPI-Gewinn als (1), aber Fmax-neutral.

Außerdem konsumieren `idex_rv1`/`idex_rv2` noch an weiteren Stellen, die mitgezogen werden
müssen: `opA/opB_reg` (ALU, ~247), `csr_src/zimm` (CSR, ~305), Branch-Target (~599),
Misalign-Low-Bits (~607), MDU-Operanden, Store-Daten (`idex_rv2`). Jede muss den
geforwardeten Wert sehen – konsistent, sonst subtile Bugs (z. B. CSR mit altem rs1).

## Vorgehen bei der Umsetzung (wenn entschieden)

1. `idex_rs1`/`idex_rs2` liegen bereits vor (gelatcht). Forwarding-Muxe `fwd_rv1/fwd_rv2`
   bauen, `opA/opB_reg` & alle o. g. Nutzer darauf umstellen.
2. `stall` auf Load-Use reduzieren: `stall = id_valid && load_use_hz` (Produzent in EX =
   `idex_mem_read`, Ziel = rs1/rs2 des ID-Befehls). Variante-2: zusätzlich Adress-Basis-
   Hazard behalten.
3. Alle **12 Benches** als Regressionsnetz: `./run_tests.sh` (a/m/csr/mmu/mmif/wait/soc/
   plic/sdram/rsdram/2clk …) müssen grün bleiben – sie decken M/A/CSR/MMU/AMO/PTW/IRQ ab.
4. Danach CPI erneut am CNN messen (Profiling-Zähler in `../kern_mit_neuraler_CPU/
   tb_soc_cnn.v`) und Fmax via `measure_fmax_pipe.sh`. Erwartung: Bubbles von ~45 % deutlich
   runter; Fmax je nach Variante 44 (1) oder ~50 (2).

Risiko: Eingriff in den verifizierten, Linux-fähigen Kern + den Fmax-kritischen Pfad.
Darum ist die Variantenwahl (1 vs 2) eine bewusste Nutzerentscheidung, kein Default.

---

## ERGEBNIS (umgesetzt: Variante 2, 2026-12-22)

Variante 2 implementiert und mit allen 12 Benches + CNN-Co-Sim verifiziert.

### Was im Kern geändert wurde
- **Forwarding-Muxe** (`fwd_rv1/fwd_rv2`, ~Z. 252–262): MEM (`exmem_alu`, nur ALU-Produzenten –
  kein Load/kein AMO) hat Vorrang vor WB (`wb_data`), sonst `idex_rv1/rv2`. `opA/opB_reg`
  speisen jetzt ALU, Branch, CSR (`csr_src`), JALR-Target-Low (`ctgt_lo`) und MDU-Operanden.
- **`stall` zweigeteilt** (~Z. 990): Speicher-Ops (Load/Store/AMO) behalten den **vollen**
  Interlock (`hz1||hz2`) – damit bleibt `idex_data_va = rv1_raw+imm` aus ID gültig und der
  dTLB-Pfad kurz. Alle anderen Befehle stallen nur noch bei echtem **Load-Use**
  (Produzent = Load/AMO in EX, 1 Bubble; danach forwardet der Konsument aus WB).
- **Write-first-Bypass am Regfile-Read** (`rv1/rv2`, ~Z. 200): `memwb` schreibt rs1/rs2
  gerade zurück → liefere `wb_data` statt des alten Registerinhalts.

### Der nicht offensichtliche Bug (Read-during-Write)
Erste Fassung (nur Forwarding + geteilter Stall) ließ **genau 2** M-Fälle fallen: `MULH`
und `REMovf` – beide der **zweite** Befehl einer Back-to-Back-MDU-Kette. Ursache *nicht*
die Forwarding-Muxe, sondern: der mehrtaktige MDU davor hält den Konsumenten so lange in
ID/EX fest, dass sein Produzent (`addi` 2 davor) **genau am EX-Eintritts-Takt** ins Regfile
zurückschreibt. `idex_rv` fängt den alten Wert (0) ein, und bis `mdu_start` ist der Produzent
schon aus dem Forward-Fenster exmem/memwb herausgelaufen → Operand = 0. Bei `REMovf` löste
die 0 fälschlich den Division-durch-0-Pfad aus (`md_fast_res=opA=0x80000000`), bei `MULH`
ein Produkt 0. **Fix = der Write-first-Bypass oben.** Wichtig: `idex_data_va` nutzt bewusst
`rv1_raw` (ohne Bypass-Mux), damit der dTLB-kritische Pfad keinen zusätzlichen Mux bekommt;
für Speicher-Ops ist `rv1_raw==rv1`, weil deren voller Interlock einen gleichzeitigen
WB-Konflikt ohnehin ausschließt.

### Messung (CNN-Co-Sim, bit-genau 0x2a97d197 unverändert)
```
             vorher (Interlock)   nachher (Variante 2)
Takte/Inf.        216 128              154 560      -28,5 %
Interlock-Bubbles  97 276               33 404      -66 %   (~45 % -> ~21 % der Takte)
EX-Stalls (MDU/PTW) 1 032                1 032      unverändert (echte Multi-Cycle-Arbeit)
```
Alle 12 Benches grün (a/m/csr/mmu/mmif/wait/soc/plic/sdram/rsdram/2clk), M erst nach dem
Bypass-Fix.

### Fmax – GEMESSEN, Hypothese WIDERLEGT
Die Erwartung „Variante 2 = Fmax-neutral" war **falsch**. Sauberes A/B am selben
Kern-Prüfstand `fmax_probe_mmu.v` (nur Kern + kleine BRAMs, isoliert, gleicher cst):

```
                     Fmax (schlechteste Ecke)   LUT4
Interlock (ohne Fwd)        63,81 MHz           6025
Variante 2 (Forwarding)     47,08 MHz           6277   -26 % Takt, +252 LUT
```

Forwarding ist also **flächenbillig (+252 LUT, +4 %), aber timing-teuer**: der 3:1-Mux
(MEM/WB/idex) **vor** der 32-Bit-ALU wird zum neuen kritischen Pfad – genau die Warnung
aus `NOTES-fmax-pipeline.md` („ein benutzbarer Kern mit Forwarding zieht jede Pipeline auf
~70–75 MHz zurück"). `idex_data_va` aus ID zu halten hat NICHT gereicht, weil nicht der
dTLB-, sondern der ALU-Operandenpfad limitiert. Variante 1 vs 2 ist damit hinfällig – beide
landen in derselben ~44–47-MHz-Klasse.

### Die ehrliche Bilanz (CPI gewonnen, Takt verloren)
Es ist ein **echter Trade**, keine kostenlose Beschleunigung:
- CPI: **−28,5 %** Takte/Inferenz (gilt für jede Last).
- Fmax (Kern-Probe): **−26 %** (63,8 → 47,1 MHz).

**Full-SoC GEMESSEN** (Board-Top `soc_sdram_sd_board_pipe` mit leerem NPU-Stub, damit
NPU-frei wie die 50,21-Baseline): **clk_cpu = 38,47 MHz** gegen Baseline **50,21 MHz** =
**−23 %**. Der Forwarding-ALU-Pfad limitiert also auch im Full-SoC (fällt UNTER den alten
dTLB-Routing-Cone ~20 ns). Die 11 Hold-Verletzungen im Log sind die **vorbestehenden**
Coproc-BRAM-Holds (nicht vom Forwarding; siehe [[pipeline-soc-core]]).

Netto-Durchsatz = Fmax × (1/CPI), ehrlich mit echten Zahlen:
```
Board-Takt (sicher)   Takte/Inf   Durchsatz vs. Baseline(43,875 MHz/216128)
38,47 MHz (max)        154 560     (38,47/43,875)×(216128/154560) = +22,6 %
36 MHz (= SDRAM-Takt)  154 560     (36/43,875)×1,398             = +14,7 %
```
Der CPI-Gewinn (−28,5 %) ist **größer** als der Taktverlust (−23 %) → netto **+15…23 %
mehr Durchsatz**. ABER: der CPU-Takt fällt unter das 43,875-Board-Ziel Richtung 36 MHz
(= SDRAM-Takt) → der Vorsprung der **zwei Taktdomänen** (CPU 48 / SDRAM 36 aus
[[two-clock-48mhz]]) schrumpft gegen null. Throughput-Gewinn ja, Takt-Headroom weg.

### Full-SoC-Fläche: NPU + dieser Kern passen zusammen NICHT mehr
`measure_fmax_pipe.sh` (voller Linux-SoC **inkl.** integrierter NPU) **placed nicht**:
LUT4 **93 %**, RAM16SDP4 **83 %** → `dtlb_tag`-Verteilspeicher findet keinen legalen Platz.
Ursache ist die NPU-Fläche (nach der 50,21-Baseline dazugekommen), nicht das Forwarding
(+252 LUT). **Konsequenz:** ein Board-Build muss NPU und Pipeline-Forwarding-Kern gegeneinander
abwägen – beide zusammen sprengen den GW2AR-18 nahezu. Für die reine Forwarding-Fmax wird
daher mit leerem `npu_soc`-Stub gemessen (vergleichbar zur NPU-freien Baseline).

### Variante 2b probiert + verworfen (Fmax-Rettungsversuch, negatives Ergebnis)
Der kritische Pfad des Forwarding-Kerns (nextpnr-Report) startet am **dmem-BRAM-Ausgang**
(`dmem.DO`, clk-to-q 2,26 ns) → `wb_data` → Forward-/Bypass-Muxe → `idex_rv1`/MDU-Operand.
Also schien das **späte Lade-Datum** der Übeltäter. Hypothese: Lade-Ergebnisse gar nicht
forwarden, sondern voll interlocken (Konsument liest aus dem Regfile) → `wb_data`(Load)
fällt aus allen Forward-/Lese-Muxen. Umgesetzt (2b): `fwd_wb`/Bypass nur noch `memwb_alu`
mit Gate `!memwb_mem_to_reg`; Nicht-Speicher-Konsumenten interlocken auf Load-in-EX/MEM/WB
bzw. AMO-in-EX/MEM.

**Gemessen – strikt schlechter als Variante 2, also verworfen:**
```
             Takte/Inf (CNN)   Kern-Probe-Fmax (schlechteste Ecke)
Variante 2      154 560             47,08 MHz
Variante 2b     171 560 (+11 %)     45,34 MHz (!)
```
2b ist auf BEIDEN Achsen schlechter: der Lade-Interlock kostet ~19 k Bubbles zurück, UND
die Fmax steigt NICHT (sie fällt sogar leicht). **Lehre:** das späte Lade-Datum ist NICHT
der dominante Pfad – es ist der Forward-Mux-/Steuer-Cone selbst (rs-vs-rd-Vergleich + 3:1-Mux
vor der ALU + die Stall→front_hold→PC-Rückkopplung). Eine echte Fmax-Rettung bräuchte den
**registrierten Forward-Select** (Vergleich eine Stufe früher in ID rechnen und mitlatchen,
wie `rv32i_pipe` es tat → dort 69→75 MHz) – ein Mikroarch-Eingriff für später, kein
Low-risk-Tweak. (Alle 12 Benches + CNN bit-genau blieben bei 2b grün; verworfen rein wegen
Durchsatz, nicht wegen Korrektheit.)

### Entscheidung (Default, da CPI-über-Takt die erklärte Projektlinie ist)
Forwarding bleibt im Kern (verifiziert korrekt, 12 Benches + bit-genaues CNN), weil das
Projekt bewusst auf **Durchsatz statt Spitzentakt** setzt und der Kern sein Board-Ziel
43,875 MHz vermutlich knapp verfehlt → Board-CPU-Takt müsste fallen; der Netto-Gewinn ist
klein und muss am echten Board nachgemessen werden. Wer Spitzentakt braucht, nimmt den
Interlock-Kern (dieser Stand ist über die Revert-Schritte unten rekonstruierbar).
