# 06 – Versuch „doppelter Takt" (Ziel 133 MHz): Pipeline-Experiment

Ziel war ein neuer, mehrstufiger Pipeline-Kern, der den CPU-Takt in Richtung
**133 MHz** bringt. Zur **De-Risking** wurde zuerst die Gerätefrage isoliert geklärt:
*Schafft eine saubere Pipeline auf dem GW2AR-LV überhaupt so einen Takt?*

## Aufbau des Prüflings

- `rv32i_pipe.v` – klassischer 5-Stufen-RV32I-Kern (IF/ID/EX/MEM/WB). **Endstand:
  ohne Forwarding, mit Interlock-Stall** (s.u.); Branch/Jump in EX. (Die Forwarding-
  Varianten und die `NO_FWD`-Boden-Messung sind nur über die Git-Historie greifbar.)
- `fmax_probe.v` – Prüfstand: Kern + kleine BSRAM-I/D-Speicher, I/O auf 1 Takt +
  6 LEDs reduziert (XOR-Akkumulation als Anti-Prune). Interner Power-on-Reset.
- `fmax_probe.cst`, `build_fmax_probe.sh` – nur Synthese + PnR + Timing-Report
  (kein Bitstream). Aufruf: `./build_fmax_probe.sh`.
- `tb_pipe.v`, `tb_pipe2.v` – selbstprüfende Funktionstests (iverilog).

## Gemessene Fmax (nextpnr-himbaechel, geroutet, GW2AR-LV18QN88C8/I7)

| Variante | Fmax | kritischer Pfad |
|---|---|---|
| Multi-Cycle-Kern (bestehend, zum Vergleich) | ~68 MHz | Regfile-Lesen → ALU |
| 5-Stufen-Pipeline **mit** Forwarding, erster Wurf | **69 MHz** | BRAM-Lesen → WB-Mux → **Forward** → ALU |
| Pipeline, Last-Forward registriert | **75 MHz** | **Forward-Entscheidung** (rs=rd) → Mux → ALU |
| Pipeline **ohne** Forwarding (nur Boden, funktional unvollständig) | **103 MHz** | reine ALU-Stufe |
| **Interlock-Kern (ohne Forwarding, verifiziert korrekt)** | **99,75 MHz** | ALU-Addierer → Adress-Register (EX/MEM) |

## Weg 1 – Forwarding bringt den Takt nicht

Ein **benutzbarer** Kern *mit Forwarding* braucht das Forwarding-Netz – rs-vs-rd-
Vergleiche plus 32-Bit-3:1-Mux in die ALU. Das ist auf dem LUT-Fabric teuer und zieht
jede Pipeline auf **~70–75 MHz** zurück, also kaum über den Multi-Cycle-Kern (68).
133 MHz sind mit Forwarding **nicht** erreichbar.

## Weg 2 – gewählt: Interlock statt Forwarding → ~100 MHz, korrekt

Statt vorzuleiten, **hält** die Pipeline an, bis der Erzeuger eines Operanden ins
Registerfile zurückgeschrieben hat (Interlock-Stall in ID). Damit entfällt der
Forward-Mux vor der ALU → der EX-Pfad bleibt kurz. Realisiert in `rv32i_pipe.v`:

- **Kein** zweites Befehlsregister: der synchrone Speicher (`imem_rdata`) IST das
  ID-Befehlsregister. Fetch-Adresse kombinatorisch (`flush`→Ziel, `stall`→`id_pc`
  erneut, sonst `pc`); `id_pc`/`id_valid` folgen der geholten Adresse. (Ohne diese
  Korrektur ging bei Stalls je ein „in Flug" befindlicher Befehl verloren.)
- **Ein** ALU-Addierer: Lade/Speicher-Adresse (`rs1+imm`) zwingt die ALU auf ADD,
  statt einen zweiten 32-Bit-Addierer zu bauen (spart Pfad + LUTs; 95,6 → 99,75 MHz).
- Interlock: ID hält, solange ein passendes `rd` (reg_write, ≠0) in ID/EX, EX/MEM
  oder MEM/WB steht. Bis zu 3 Bubbles je echter Abhängigkeit (höheres CPI).

**Funktional verifiziert** (iverilog): `tb_pipe.v` (ALU-Kette, Load-Use, Vorwärts-
Branch, Store/Load) und `tb_pipe2.v` (JAL, JALR, AUIPC, Rückwärts-Schleife mit `bne`,
negatives Immediate) – beide „ALLE TESTS BESTANDEN".

**Ergebnis:** ~100 MHz als *korrekt rechnender* RV32I-Kern – gut das Doppelte der
bestehenden 48 MHz. Der 103-MHz-„Boden" war an einem funktional unvollständigen
Prüfling gemessen; die echte Steuerlogik (Interlock-Mux auf PC, Branch-Ziel,
Adressrechnung) kostet die letzten ~3 MHz.

## Grenze / wie es weiterginge

**133 MHz bleiben unerreichbar.** Der kritische Pfad ist jetzt der reine 32-Bit-
ALU-Addierer → Register; höher ginge nur durch Zerschneiden der EX-Stufe (2-Takt-ALU),
was die Ein-Takt-Arithmetik aufgibt und über die Forward-Rückkopplung wieder Takt
kostet – oder durch ein FPGA mit höherem Speed-Grade.

**Offen (für eine echte Board-Nutzung dieses Kerns):** `rv32i_pipe` ist bisher nur
RV32I und am Prüfstand gemessen/simuliert. Für den Einsatz im SoC fehlen noch
M/A-Extension, CSR und die Sv32-MMU – und die Anbindung an L1-Cache/CDC/SDRAM.

---

# SoC-Ausbau: `rv32ima_mmu_pipe.v` (pipelined RV32IMA + CSR + Sv32-MMU, im Aufbau)

Neuer Kern `rv32ima_mmu_pipe.v`, aufgebaut aus `rv32i_pipe` + den bewährten
Bausteinen des Multi-Cycle-Referenzkerns (`04-.../rv32ima_mmu_core.v`). Stufenweise,
jede Stufe simuliert + Fmax gemessen. Prüfstand: `fmax_probe_mmu.v`.

## Stufe 1 (fertig): CSR/Zicsr + Traps/Interrupts + mret/sret
- Zicsr (M- und S-Mode-CSRs), ecall/ebreak, illegal-instruction, misaligned
  load/store, Timer/Soft/Ext-Interrupts, Delegation (medeleg/mideleg).
- **Präzise Exceptions am EX-Commit-Punkt**: der trappende Befehl unterdrückt sein
  eigenes Writeback/MEM (`ex_squash`), jüngere werden geflusht, ältere laufen fertig.
- Korrekte Byte/Half-Load/Store-Formatierung (lb/lh/lw/lbu/lhu, sb/sh/sw).
- **Fmax-Kämpfe** (wichtig für spätere Stufen): Die Trap-Kombinatorik lief zuerst
  rückgekoppelt in den Fetch → Einbruch auf **57 MHz**. Fixes, die zusammen auf
  **94 MHz** zurückbrachten (RV32I-Ceiling ~100):
  1. **Trap/mret/sret/CSR-Redirect um 1 Takt registriert** (`trap_armed`): die tiefe
     EX-Kombinatorik speist nur noch ein Register, nicht den Fetch. Branch/Jump
     bleiben kombinatorisch (schneller RV32I-Pfad).
  2. **Exception über 2 Takte**: Takt T latcht rohe Zutaten (cause/tval/epc/deleg),
     Takt T+1 rechnet Vektor + CSR-Update + Redirect aus Registern (kurze Pfade).
  3. **Misalign aus 2-Bit-Addierer** (nur `addr[1:0]`), nicht aus der 32-Bit-Adresse.
  4. **tval aus eigenem Adressaddierer**, nicht durch den 5-fach-`ex_result`-Mux.
- Verifiziert: `tb_pipe_csr.v` (CSR-Roundtrip, ecall=11, illegal=2, Timer-IRQ
  0x80000007, Handler-Rückkehr) → ALLE TESTS BESTANDEN. Routed Fmax **94 MHz**.
- Lehre für die nächsten Stufen: alles, was in den **Fetch/pc-Pfad** zurückkoppelt,
  muss flach bleiben oder registriert werden; tiefe Kombinatorik nur in Register-
  Setups (Trap, später PTW/TLB) führen.

## Stufe 2 (fertig): M-Extension (MUL/DIV, mehrtaktig in EX)
- Alle acht Befehle: MUL/MULH/MULHSU/MULHU/DIV/DIVU/REM/REMU.
- **MUL** = kombinatorisches 32x32-Produkt aus gelatchten Operanden (1 Stall-Takt;
  Gowin bildet das auf DSP ab → **nicht** auf dem kritischen Pfad).
- **DIV/REM** = der 2-Phasen-64-Takt-Dividierer des Referenzkerns (halbe Carry-Kette
  je Takt), inkl. Division-durch-0 und Signed-Overflow (INT_MIN/-1) als Sonderfall.
- **EX-Stall** (`ex_stall`) friert IF ein und hält den M-Befehl im IDEX-Register
  (Priorität flush > ex_stall-Halt > Bubble > Latch); `exmem`-Commit-Bits mit
  `!ex_stall` gegatet → MEM-Bubbles während M, ältere Befehle laufen leer durch.
- Interrupts werden bis M-Ende über das **Register** `mdu_busy` zurückgehalten
  (nicht über das kombinatorische `ex_stall`), damit die MDU-Fertig-Logik
  (`mdu_ready`/`dvd_cnt`) **nicht** in den CSR-Commit-Pfad gerät.
- Verifiziert: `tb_pipe_m.v` (16 Fälle inkl. signed, Div/0, Overflow, Abhängigkeits-
  kette durch den Interlock) → ALLE TESTS BESTANDEN; `tb_pipe_csr.v` weiter grün.
- Routed Fmax **83,67 MHz** (von Stufe-1-94). Kritischer Pfad jetzt **ausschließlich**
  im CSR-/Trap-Kegel (`tr_tval` ↔ `csr_mstatus`, 2-Takt-Trap-Update in einem Always-
  Block) + Routing-Verdichtung durch den Dividierer – kein billiger Einzelfix; bei
  Zielfrequenz 48 MHz (Zwei-Takt-Design) reichlich Spielraum. Multiplizierer/DSP und
  `ex_stall` sind aus dem Pfad heraus.

## Stufe 3 (fertig): A-Extension (AMO / LR / SC als Read-Modify-Write in MEM)
- Alle AMO (SWAP/ADD/XOR/AND/OR/MIN/MAX/MINU/MAXU) + LR.W/SC.W.
- **MEM-Stufe-FSM** (`mem_stall`): der AMO bleibt im EX/MEM-Register, bis seine
  Speichersequenz fertig ist. `mem_stall` friert IF/ID, haelt EX (idex) und
  haelt EX/MEM (anders als `ex_stall`, das EX/MEM leer durchlaufen laesst).
  - AMO:    IDLE(lesen) → RD(rechnen+zurueckschreiben) → WR(retire, rd=alt). 3 Takte.
  - LR:     IDLE(lesen) → RD(retire, Reservation setzen, rd=geladen). 2 Takte.
  - SC-hit: IDLE(rs2 schreiben) → WR(retire, rd=0). 2 Takte.
  - SC-miss:IDLE(retire, rd=1). 1 Takt, kein Speicherzugriff.
- Nutzt die **1-Takt-Lese-Latenz** des synchronen Speichers: Adresse praesentieren,
  Daten im Folgetakt. Ein normaler Load direkt vor dem AMO schliesst korrekt ab,
  weil `dmem_rdata` immer die Adresse vom Vortakt liefert.
- Adresse = rs1 (imm=0, ALU auf ADD via neuem `force_add`); Daten = rs2 (`exmem_wdata`).
  Ergebnis (alter Wert / SC-Status) wird am Retire-Takt in `memwb` injiziert
  (`mem_to_reg=0`), waehrend des Stalls `memwb_reg_write=0` (Bubble).
- Reservation (`res_valid`/`res_addr`): nur LR setzt, jedes SC loescht (Single-Hart,
  wie Referenzkern — keine Invalidierung durch normale Stores).
- **Atomaritaet**: waehrend `mem_stall` sind Branch/Trap/IRQ/CSR-Commit der juengeren
  (gehaltenen) EX-Stufe gesperrt (`!mem_stall` an `br_flush`/`sys_event`/`take_irq`/
  CSR-Commit) → der AMO retired vor jedem Redirect; AMOs an dieselbe Adresse
  serialisieren sich von selbst (einer in MEM, naechster haelt in EX).
- **Fmax-Hygiene**: `is_addr` (→ Misalign-Kegel → `tr_tval`) wurde von `force_add`
  (→ nur ALU-ADD) getrennt, damit das AMO-Flag NICHT in den Trap-Kegel laeuft.
- Verifiziert: `tb_pipe_a.v` (14 Faelle: alle AMO inkl. signiertes MIN/MAX,
  LR/SC Erfolg+Fehlschlag, Endspeicher) → ALLE TESTS BESTANDEN; `tb_pipe_m.v` +
  `tb_pipe_csr.v` weiter gruen. Routed Fmax **80,84 MHz** (von Stufe-2-83,7). Der
  Abfall sind die `mem_stall`-Terme im gemeinsamen Trap-/CSR-Always-Block-Kegel;
  bei Zielfrequenz 48 MHz unkritisch.

## Stufe 4 (im Aufbau): Sv32-MMU

### 4a (fertig): Datenseite – Uebersetzung in EX, dTLB + gemeinsamer PTW
- **Uebersetzung in EX**, nicht in MEM: so wird ein Page-Fault zur ganz normalen
  **praezisen EX-Exception** (cause 13 Load / 15 Store+AMO), tval=VA – es braucht
  KEINEN zweiten Trap-Pfad. Die uebersetzte PA laeuft ueber den `ex_result`-Mux
  (`is_data_mem -> mem_pa`) ins EX/MEM-Register; MEM/AMO nutzen die PA unveraendert.
- **Bare-Mode = Identitaet**: `mem_pa = mmu_en_d ? dt_pa : VA`, `mmu_en_d =
  satp[31] && eff_d!=M`. Bei satp.MODE=0 (oder effektiv M) ist der TLB-Pfad per Mux
  umgangen -> Verhalten + Timing wie vorher, alle alten Tests bleiben gruen.
- **dTLB**: 16 Eintraege, direkt-abgebildet (Index va[15:12]), speichert Leaf-PTE
  (mit gesetzten A/D), PTE-Adresse (fuer A/D-Rueckschreiben) und Superpage-Flag.
  Treffer liefert PA in 1 Takt (kein Walk).
- **PTW** (2-stufiger Sv32-Walk) am **Datenport** (Override wie AMO, Pipeline per
  `ex_stall` eingefroren -> Port frei). Zustaende IDLE→L1C→(L2R→L2C)→(ADR→ADC).
  Adressen im Override nur aus gelatchten Registern (kurzer Pfad). Setzt A (immer)
  und D (bei Store/AMO), schreibt das PTE zurueck (S_TR_AD-Aequivalent), fuellt die
  TLB. Superpage (4 MB) unterstuetzt; misaligned Superpage -> Fault.
- **Rechtepruefung** `perm_ok` (U/S/M, MXR, SUM) wie Referenzkern. dTLB-Flush bei
  `csrw satp` / `sfence.vma` (TLB ist nur ein Cache -> auch ein zu frueher Flush
  ist harmlos). Fetch bleibt in 4a identisch (M-Mode-Fetch; Daten via MPRV getestet).
- Verifiziert: `tb_pipe_mmu.v` (ein gemeinsamer Speicher fuer Fetch+Daten+PTW):
  uebersetzter Load (Walk+TLB), TLB-Treffer, Store+Ruecklesen, physische Daten,
  A/D im PTE nachgetragen (0xC0F→0xCCF), Load-Page-Fault cause 13, Handler erreicht
  → ALLE TESTS BESTANDEN. Alte Tests (a/m/csr) weiter gruen.
- Routed Fmax **78,95 MHz**, LUT 28 % / DFF 11 % (reichlich Platz). Kritischer Pfad
  weiterhin der `csr_mstatus`-Commit-Kegel, nicht TLB/PTW.

### 4b (fertig): Fetchseite – iTLB + Fetch-Walks + Instruction-Page-Fault (cause 12)
- **iTLB = EIN registrierter Eintrag** (current-page). Fetch-Pfad bleibt billig:
  20-Bit-Tag-Vergleich + PA-Concat, per Mux mit `trans_i` umgangen (Bare-Mode schnell).
- **Kein Extra-"walk busy"-Signal**: solange die iTLB verfehlt, bleibt `if_miss=1`
  (iTLB wird erst am Walk-Ende gefuellt) -> die Front steht automatisch bis zum Ende
  des Walks. Waehrend des Walks drainiert die Pipeline (Bubbles in ID), und
  `ptw_busy` friert EX ein (`ex_stall`) -> kein Load gelangt in MEM -> Datenport frei.
- **Gemeinsamer PTW**: Daten-Walk hat Vorrang vor Fetch-Walk (`ptw_start_data` vor
  `ptw_start_fetch`); je ein Walk. Fetch fuellt die iTLB (acc=0, X-Pruefung, A-Bit).
- **Flush-Ziel wird mituebersetzt**: verfehlt ein Redirect (z.B. `mret` auf eine
  virtuelle PC) die iTLB, wird KEIN untranslatierter Befehl geholt, sondern gebubbelt
  und das Ziel in `pc` gehalten (`flush? if_miss? redirect_pc : redirect_pc4`), bis
  der Walk es aufloest. (Der schnelle 0-Bubble-Branch-Pfad bleibt im Bare-Mode.)
- **Instruction-Page-Fault**: scheitert der Fetch-Walk, wird eine Fault-Marke
  (`id_ifault`, NOP-Dekodierung) mit der fehlerhaften VA eingeschleust; sie traept in
  EX mit cause 12, tval=VA – praeziser Fetch-Fault ueber den normalen EX-Trap-Pfad.
- **Zwei FMAX-Fallen** auf dem Weg gefixt:
  1. iTLB-Vergleich lag hinter der Hazard-/`front_hold`-Logik -> jetzt fuer
     pc/id_pc/redirect_pc getrennt aus Registern gerechnet, erst dann gemuxt
     (61 -> 69 MHz).
  2. iTLB-Treffer als **Funktion** in einem continuous assign -> wurde NUR bei
     Argument-Aenderung neu bewertet, nicht bei `itlb_v`/`itlb_vpn` -> Livelock beim
     TLB-Fuellen. Fix: explizite Wires (kein Funktionsaufruf im assign).
- Verifiziert: `tb_pipe_mmif.v` – Boot (M) baut Page-Tables, `mret` -> S-Mode auf
  VIRTUELLE PC 0x00401000; S-Code (phys. 0x3000) laeuft nur bei korrekter Fetch-
  Uebersetzung; `ecall` from S (cause 9) + mepc=VA + A-Bit im Code-PTE -> ALLE
  TESTS BESTANDEN. Alle 5 Testbenches (a/m/csr/mmu/mmif) gruen.
- Routed Fmax **68,75 MHz** (RV32IMA + Zicsr + Sv32-MMU, Daten- + Fetchseite),
  LUT ~26 %. Deutlich ueber dem 48-MHz-Ziel.

## Stand: Kern ist RV32IMA + Zicsr + M/S/U-Priv + Sv32-MMU, pipeline, funktional
verifiziert (Simulation). Offen: SoC-Integration (ein echter valid/ready- bzw.
L1-Cache-Bus statt der zwei 1-Takt-Speicher-Ports, CDC/SDRAM) und Board-Test.

# SoC-Integration (Planung fuer die naechste Phase)

**Bus-Vertrag des bestehenden SoC** (`04-.../soc_sdlinux_top.v`, Referenzkern
`rv32ima_mmu_core.v`): EIN gemeinsamer Port mit variabler Latenz:
- CPU->Bus: `mem_valid`, `mem_instr` (1=Fetch), `mem_addr`, `mem_wdata`, `mem_wstrb`.
- Bus->CPU: `mem_ready` (Daten/Schreib-Quittung), `mem_rdata`.
- `amo_hold` = 1 waehrend eines AMO (Load+Store unteilbar), haelt den Arbiter-Grant.
- Adressdekodierung im Top: BRAM, SDRAM (addr[31]), CLINT (0x0201xxxx),
  PLIC (0x0Cxxxxxx), SD, Konsole/UART, usw. mem_ready kommt je nach Ziel spaeter.

**Problem**: der Pipeline-Kern hat zwei getrennte 1-Takt-Ports (imem_*, dmem_*)
und nimmt feste 1-Takt-Latenz an. Der SoC-Bus ist EIN Port mit variabler Latenz.

**Plan** (eigener Milestone, NICHT trivial – beruehrt die getunte Front):
1. **Bus-Adapter + Pipeline-Freeze**: neuer Top-Wrapper `soc_pipe_top` (analog
   soc_sdlinux_top), der imem_*/dmem_* des Kerns auf den einen valid/ready-Port
   multiplext. Arbitrierung Daten/PTW > Fetch (Fetch stallt, wenn Daten den Port
   braucht). Ein `mem_wait`-Stall friert die GANZE Pipeline, solange ein Zugriff
   offen ist und !mem_ready.
2. **Kern-Aenderung**: statt "imem_rdata ist 1 Takt spaeter da" -> Fetch nur
   fortsetzen, wenn der Fetch-Zugriff quittiert wurde. MEM-Load/Store/AMO/PTW
   warten auf mem_ready. Das ist eine Erweiterung der vorhandenen Stall-Logik
   (front_hold/ex_stall/mem_stall) um einen Bus-Wait; die 1-Takt-Annahme im
   Front-End (imem_rdata=ID-Register) muss fuer >1-Takt-Latenz gepuffert werden.
3. **amo_hold**: aus dem MEM-AMO-Zustand (AMO_* != IDLE) ableiten.
4. Dann L1-Cache/CDC/SDRAM wie beim Multi-Cycle-Kern anklemmen, Board-Test.

Schnellster De-Risking-Schritt zuerst: Variante (1)+(2) gegen eine
valid/ready-BRAM mit KUENSTLICHER Latenz (z.B. 2-5 Takte Zufallswartezeit)
simulieren -> beweist, dass die Pipeline bei variabler Latenz korrekt friert,
bevor SDRAM/Cache dazukommen.

## Integration Schritt 1 (fertig): Pipeline-Freeze `mem_wait` + variable Latenz

- **`mem_wait`-Eingang** friert die GANZE Pipeline ein. Ein EINHEITLICHER Guard
  umschliesst jeden der 10 sequentiellen Bloecke:
  `always @(posedge clk) begin if (mem_wait && rstn) begin /*eingefroren*/ end
   else begin <unveraenderter Originalkoerper, inkl. if(!rstn)...> end end`.
  -> Reset gewinnt (mem_wait&&rstn=0 bei !rstn), sonst halten ALLE Register
  (PC/IF, ID/EX, EX/MEM, MEM/WB, Regfile, CSR/Trap, trap_armed, MDU, AMO-FSM,
  PTW/TLB) gemeinsam an. `cyclecnt` laeuft bewusst weiter (mcycle zaehlt Takte).
- **Bit-identisch bei mem_wait=0**: der Guard ist dann immer `else` -> exakt das
  alte Verhalten. Die 5 Alt-Testbenches binden `.mem_wait(1'b0)` und bleiben gruen
  (Regressionswache fuer die Vollstaendigkeit des Freeze).
- **`amo_hold = exmem_is_amo`** getrieben (haelt den Bus-Arbiter-Grant waehrend
  eines AMO).
- **Bus-Vertrag**: in jedem Takt mit `mem_wait=0` muessen `imem_rdata` UND
  `dmem_rdata` gueltig zur gerade praesentierten Adresse sein. Ein getakteter
  Lese-Speicher (registered read) muss sein Ausgangsregister EBENFALLS per
  Clock-Enable `!mem_wait` halten — sonst laeuft `imem_rdata` dem eingefrorenen
  `id_pc` davon (imem_rdata IST das ID-Befehlsregister). *Das war der einzige Bug
  beim Bau — im TB-Speichermodell, nicht im Kern.* Ein synchroner Wait-State macht
  genau das (Ausgangsregister haelt bis ready).
- **Test `tb_pipe_wait.v`**: dasselbe volle MMU-Programm wie `tb_pipe_mmif`
  (Boot baut Page-Tables -> mret -> S-Mode auf virtuelle PC -> Loads/Stores/
  PTW-Walks -> ecall-Trap -> A-Bit), aber `mem_wait` kommt aus einem LFSR mit
  pseudo-zufaelliger Stall-Rate (Speicher per `!mem_wait` clock-enabled). Besteht
  DIESELBEN Pruefungen bei Stall-Raten **25-87,5 %** ueber mehrere Seeds
  (`+SEED=<n> +THR=<0..8>` per plusarg) -> beweist: der Freeze haelt JEDES
  Register korrekt an (Fetch, Load, Store, PTW-Walk, Trap), variable Latenz ist
  transparent.
- **Fmax**: Probe `fmax_probe_mmu.v` treibt `mem_wait` aus einem Zaehlerbit
  (`irqc[5]`), damit die Clock-Enable-Fanout zu allen Registern ein ECHTER Pfad
  ist (eine Konstante wuerde wegoptimiert). Routed **71,44 MHz** (GW2AR-LV, Ziel
  48 MHz) -> der Freeze ist praktisch kostenlos; kritischer Pfad jetzt im
  dmem-Datenpfad des Pruefstands, nicht im Kern.

## Integration Schritt 2 (fertig, simuliert): Ein-Port-valid/ready-Bus-Adapter

- **Neue Kern-Ausgaenge** `imem_valid` (Fetch immer aktiv) und `dmem_valid`
  (`ptw_drive || exmem_mem_read || exmem_mem_write || exmem_is_amo`): NUR bei
  `dmem_valid` darf der Adapter `dmem_addr` wirklich zugreifen – sonst wuerde ein
  spekulativer Read eine MMIO-Adresse mit Lese-Seiteneffekt treffen. (Reine
  Beobachtungs-Ausgaenge, kein Verhaltenseffekt -> alle 5 Alt-Tests bleiben gruen.)
- **`soc_pipe_busadapter.v`**: serialisiert pro Pipeline-Schritt auf EINEN
  physischen valid/ready-Port. FSM: `S_DATA` (Datentransaktion, nur wenn
  dmem_valid) -> `S_FETCH` (Befehl lesen) -> `S_REL` (Freigabetakt). `mem_wait =
  (st != S_REL)` friert den Kern waehrend der Bus-Takte; im Freigabetakt werden
  die gepufferten Ergebnisse (`dhold`/`ihold`) gemeinsam an imem_rdata/dmem_rdata
  gelegt und der Kern advanced genau einen Schritt. **Kerngedanke**: der Adapter
  reproduziert EXAKT das Aussenverhalten des getakteten Lese-Speichers aus
  tb_pipe_wait (Update im Freigabetakt auf mem[Adresse-dieses-Schritts]) – nur
  ueber mehrere Bus-Takte auf einem Port. Deshalb MUSS er funktionieren, sobald
  tb_pipe_wait gruen ist. AMO/PTW laufen als Folge mehrerer Schritte (dmem_valid
  bleibt hoch, Kern-FSM advanced je Freigabetakt) automatisch korrekt.
- **Test `tb_pipe_soc.v`**: Kern + Adapter + Ein-Port-Slave mit variabler Latenz
  (1..8 Takte, LFSR). Dasselbe volle MMU-Programm wie tb_pipe_mmif. Besteht alle
  Pruefungen ueber mehrere Seeds (`+SEED=`). -> Ein-Port-Serialisierung + Freeze
  korrekt bei variabler Latenz. Alle 5 Alt-TBs + tb_pipe_wait bleiben gruen.
- **Fmax Kern+Adapter zusammen** (`fmax_probe_soc.v` = Kern + Adapter + ein
  registrierter BRAM-Slave, 1-Takt-ready): routed **70,82 MHz** – praktisch
  identisch zu Kern allein (71,44). Kritischer Pfad weiterhin der CSR-Kegel
  (`csr_sepc`-CE), NICHT der Adapter -> der Adapter ist timing-neutral. Deutlich
  ueber dem 48-MHz-Ziel.

## Integration Schritt 3a (fertig, simuliert): SoC-Top + echtes CLINT + Timer-IRQ

- **`soc_pipe_top.v`** (minimaler SoC fuer die Simulation): Kern + Adapter am
  ECHTEN Ein-Port-valid/ready-Bus des bestehenden SoC. Adapter-`bus_*` = SoC-
  `mem_*` (neu: `bus_instr = (st==S_FETCH)` -> `mem_instr`). Adressdekodierung wie
  `04-.../soc_sdlinux_top.v`: CLINT `0x0201_xxxx`, Konsole `0x02008_xxx`, sonst
  BRAM. Quittung `ready_r <= mem_valid && !ready_r` -> `sc_access = mem_valid &&
  !mem_ready` ist ein 1-Takt-Schreibstrobe (wie im grossen SoC). Bindet das ECHTE
  `clint.v` aus `04-eigener-mmu-kern` ein (`clint_wen = is_clint && sc_access &&
  is_write`), dessen `mtip`/`msip` gehen an `irq_timer`/`irq_soft` des Kerns.
- **HANDSHAKE-KOMPATIBEL**: der Adapter haelt `bus_valid` bis `bus_ready` – genau
  wie der Multi-Cycle-Referenzkern. Deshalb ist (Adapter+Kern) ein Drop-in-Ersatz
  fuer `rv32ima_mmu_core` am selben Bus.
- **Test `tb_soc_pipe.v`** + Programm `asm_clint.py` -> `clint_prog.hex`: M-Mode,
  CLINT mtimecmp klein setzen, MTIE+MIE an, auf Handler warten (s0=1), dann 0x600D
  an die Konsole. Timer-IRQ wird ueber den SoC-Handshake zugestellt, Handler laeuft,
  mret kehrt zurueck. BESTANDEN (s0=1, con_last=0x600D). *Lehre: MIE ZULETZT
  freigeben – sonst landet der schon anstehende Timer-IRQ auf der s0-Init und mret
  setzt s0 wieder 0 (war ein Programm-Race, kein Kern-/Adapter-Fehler).*
- **PLIC + externer IRQ** (`tb_soc_plic.v` + `asm_plic.py`): `soc_pipe_top` bindet
  zusaetzlich das ECHTE `plic.v` ein (NSRC=1 wie im Linux-SoC, `is_plic =
  addr[31:24]==0x0C`, `plic_ren`/`plic_wen` als 1-Takt-Strobes, `meip -> irq_ext`).
  Programm: PLIC-Quelle 1 freigeben, MEIE+MIE an, `ext_src` feuert -> Handler
  claimt (`lw` von `0x0C200004` = LOAD von MMIO ueber den Adapter) -> id=1,
  s0=1, Complete (`sw` id), mret. BESTANDEN (s0=1, claim-id=1, con_last=0x600D).
  Damit ist auch der irq_ext-Pfad und ein MMIO-Load ueber den Adapter geprueft.
- **L1-Cache + SDRAM** (`tb_soc_sdram.v` + `asm_sdram.py`): `soc_pipe_top` bindet
  im SDRAM-Bereich (`is_sdram = addr[31]`) das ECHTE `l1cache.v` ein (req =
  mem_valid&&is_sdram, word_addr = addr[SDAW+1:2]) + `sdram_stub.v` (behaviorales
  sdram32-req/ready mit kuenstlicher Latenz + Gap-Regel; der echte sdram32+CDC ist
  board-gekoppelt). `mem_ready = is_sdram ? l1_ready : sc_ready`. Der S_REL-Takt des
  Adapters liefert automatisch den von sdram32 geforderten 1-Takt-Gap zwischen
  Woertern. Bootstrap im BRAM springt nach SDRAM 0x80000000; Programm prueft
  Invalidate-on-Write (0xAAAA cachen, 0x1234 ueberschreiben -> Load MUSS 0x1234
  liefern) und Fetch-Caching ueber eine Schleife (Summe=55), Ergebnis 0x126B an
  die Konsole. BESTANDEN -> Write-Through+Invalidate und Fetch/Load/Store aus
  gecachtem SDRAM laufen mit Kern+Adapter.
- **Echter sdram32-Controller** (`tb_soc_rsdram.v`, `soc_pipe_top #(.REAL_SDRAM(1))`):
  derselbe Test, aber statt `sdram_stub` der ECHTE `sdram32.v` + `sdram32_model.v`
  (Sim-Geometrie 2^18 Worte, ACTIVE/READ/WRITE/Auto-Precharge/Init/Refresh). L1
  bedient den realen Controller-Handshake inkl. Gap-Regel (der S_REL-Takt des
  Adapters liefert den Gap). BESTANDEN.
- **ZWEI-TAKT-CDC** (`tb_soc_2clk.v`, `soc_pipe_2clk_top.v`) – die echte Board-
  Topologie: Kern+Adapter+L1 in der schnellen CPU-Domaene `clk` (Sim 100 MHz),
  `sdram32`+Modell in der langsamen SDRAM-Domaene `mclk` (Sim ~71 MHz, ASYNCHRON),
  verbunden ueber die ECHTE Bruecke `cdc_sdram.v`. Der Pipeline-Kern laeuft aus
  gecachtem SDRAM ueber die Zwei-Takt-Querung korrekt (Invalidate-on-Write + Fetch-
  Caching -> con=0x126B). BESTANDEN.
- Damit laeuft der Pipeline-Kern am realen SoC-Buskontrakt mit echter Peripherie
  (CLINT + PLIC, Timer- UND Extern-IRQ) UND aus gecachtem SDRAM ueber den ECHTEN
  sdram32-Controller und die ECHTE Zwei-Takt-CDC-Bruecke. **Reproduzierbar:
  `./run_tests.sh`** baut die Programm-Hex und faehrt alle 12 Testbenches (a/m/csr/
  mmu/mmif/wait/soc/clint-irq/plic-irq/l1-sdram/l1-realsd/2clk-cdc) aus frischem
  Build -> alle gruen.

## Integration Schritt 3b-Teil (fertig, synthetisiert): Drop-in in den PRODUKTIVEN Linux-SoC

- **`soc_pipe_coreswap.v`** definiert ein Modul NAMENS `rv32ima_mmu_core` mit
  EXAKT der Portliste des Multi-Cycle-Kerns (mem_valid/instr/addr/wdata/wstrb/
  ready/rdata, irq_*, amo_hold, dbg_state/dbg_pc), das intern (Pipeline-Kern +
  Adapter) kapselt. dbg_state/dbg_pc (nur Wedge-Diagnose) werden abgebunden.
- **ZERO Edit am produktiven Top**: `soc_sdlinux_top` / `soc_sdram_sd_board`
  instanziieren `rv32ima_mmu_core cpu(...)` unveraendert. Man baut nur mit
  `soc_pipe_coreswap.v` + `rv32ima_mmu_pipe.v` + `soc_pipe_busadapter.v` STATT
  `rv32ima_mmu_core.v`.
- **Ganzer Linux-SoC synthetisiert sauber** (yosys synth_gowin, 0 Fehler, 0
  fehlende Module) und routet (nextpnr) durch. Ergebnis (GW2AR-LV, Ziel 45 MHz):
  - `clk_cpu` (CPU-Domaene) = **44,41 MHz** (knapp unter 45), `clk_mem` 60-116 MHz,
    `clk27` ~380 MHz. Die bekannten Co-Prozessor-BRAM-HOLD-Verletzungen bleiben
    (vorbestehend, im build_sd_linux.sh dokumentiert).
- **WICHTIGER BEFUND – der CPU-Takt-Limiter ist der dTLB-Lookup im Pipeline-Kern**,
  NICHT die SoC-Peripherie und NICHT der csr_mstatus-Kegel (den zeigte nur der
  Standalone-Probe). Kritischer Pfad (~22 ns): `idex_rv1` -> `dtlb_tag`-Adress-ALU
  (Carry-Kette) -> Tag-BRAM DO -> grosser MUX-Baum -> `mdu_busy`. Der Standalone-
  Probe (70 MHz) hatte die dTLB anders gemappt; erst die Full-SoC-Platzierung legt
  diesen Pfad frei.
- **Wert-Neurahmung**: der Pipeline-Kern schlaegt den Multi-Cycle-Kern (full-SoC
  ~47,7) im Takt NICHT (44,4), sein Gewinn ist der DURCHSATZ (Interlock-Pipeline
  ~1 Instr/Takt statt viele Takte/Instr). Will man den CPU-Takt ueber 48 MHz, ist
  der NAECHSTE Optimierungsschritt der dTLB-Pfad (z.B. Lookup registrieren /
  Eintraege reduzieren / Tag-Compare aus Registern) – eine Kern-Mikroarchitektur-
  aenderung mit eigener Verifikation, NICHT mehr Teil dieser Integration.

**Bitstream gebaut (board-unabhaengig):** der komplette Full-SoC mit Pipeline-Kern
laesst sich bis zum flashbaren `.fs` bauen – synth -> nextpnr -> `gowin_pack` ->
**7,26 MB `.fs`** erfolgreich gepackt. Turnkey-Skript **`build_sdlinux_pipe.sh`**
(baut Firmware + swappt die Kern-Dateien + packt; `FREQ=44`). **ACHTUNG CPU-TAKT:**
der Board-Build zielt auf 45 MHz CPU, der Pipeline-Kern schliesst aber nur
**44,41 MHz** -> die rPLL in `soc_sdram_sd_board` MUSS den CPU-Takt auf <=44 MHz
stellen (oder zuerst dTLB optimieren), sonst Setup-Verletzung auf dem Board.

**Entscheidung (Nutzer): CPU-PLL auf ~44 MHz, board-fertig.** Umgesetzt:
`soc_sdram_sd_board_pipe.v` = Kopie des Board-Tops mit Modulnamen `_pipe` und
CPU-rPLL auf **43,875 MHz** (27*13/8; IDIV_SEL 7, FBDIV_SEL 12, ODIV_SEL 16; VCO
702 MHz, PFD 3,375 MHz) statt 48 – ~0,5 MHz Marge unter dem 44,41-MHz-Closure.
SDRAM bleibt 36 MHz. Multi-Cycle-Baseline-Board-Top UNVERAENDERT. Build:
`build_sdlinux_pipe.sh` (Top `soc_sdram_sd_board_pipe`, --freq 44, dieselbe .cst).
UART_DIV auf 381 (43,875/115200) angepasst; Konsolen-Baud = 43875000/27 = 1625000.

**Noch offen (nur noch BOARD):** `.fs` flashen + Linux von SD booten (Tang Nano
20K). **ACHTUNG DTB:** BOARD.DTB auf der SD-Karte braucht
timebase-/clock-frequency=**43875000** (CLINT-mtime taktet mit clk_cpu) – sonst
falsche Linux-Zeit; eigenkern.dts neu bauen. Optional spaeter: dTLB-Pfad
optimieren, um wieder 48 MHz zu fahren. Der CPU-Takt muss dabei auf ~44 MHz (statt 48) gestellt
werden, SOLANGE der dTLB-Pfad nicht optimiert ist – oder zuerst den dTLB-Lookup
entschaerfen, um >48 MHz zu erreichen.

**dTLB-Pfad-Analyse (fuer die spaetere Optimierung):** Der 44-MHz-Pfad ist:
`data_va = idex_rv1 + idex_imm` (ALU-Add) -> `dti = data_va[15:12]` ->
dTLB-Tag/PTE-Read (BRAM DO) -> `perm_ok(dt_pte,...)` + A/D -> `dt_usable` ->
`need_walk` -> `ex_stall` -> Fanout auf viele Register-Enables (u.a. mdu_busy).
Der TEURE Teil ist, dass `need_walk` (und damit ex_stall) den VOLLEN PTE-Mux +
die Rechtepruefung kombinatorisch in EX traegt. Dieser Pfad ist aber zugleich
load-bearing fuer die PRAEZISEN Page-Fault-Exceptions (cause 13/15) und das
A/D-Handling – der heikelste, am schwersten erarbeitete Teil des Kerns.
Optionen (jeweils mit VOLLER Re-Verifikation der 12 Benches noetig, nicht trivial):
(a) dt_hit (nur Tag-Compare, schmal) von dt_perm/dt_adok trennen, so dass ex_stall
nur vom schnellen dt_hit abhaengt und ein TLB-Treffer-ohne-Recht/ohne-A einen Takt
spaeter als Fault/Walk behandelt wird (aendert die Exception-Timing-Semantik ->
sorgfaeltig pruefen); (b) dTLB-Lookup registrieren (1 Extra-Takt je Daten-Zugriff
-> CPI-Kosten, EX/MEM-Umbau); (c) perm_ok-Ergebnis je Eintrag vorberechnen, aber
MXR/SUM/priv aendern sich ohne TLB-Flush -> nur teilweise moeglich. KEINE dieser
Aenderungen wurde durchgefuehrt: Risiko fuer die verifizierte MMU/Exception-Logik
zu hoch fuer einen schnellen Fix; bewusst als eigener, sauber verifizierter
Mikroarch-Schritt aufgehoben. 44 MHz genuegen dem Zwei-Takt-Design; der Gewinn des
Pipeline-Kerns ist ohnehin der Durchsatz, nicht der Spitzentakt. Funktional ist ALLES (Freeze, Ein-Port-Bus,
CLINT/PLIC-IRQs, L1, echter sdram32, Zwei-Takt-CDC, sauberer Full-SoC-Synth) in
Simulation/Synthese bewiesen; offen sind nur physischer Boot/Timing (+ ggf. das
dTLB-Tuning). `amo_hold` wertet der einfache Adapter noch nicht aus (Atomaritaet
garantiert der Kern via mem_stall). Baseline-Flash bleibt bis zum erfolgreichen
Board-Boot der Multi-Cycle-Kern bei 48 MHz.

## dTLB-Optimierung Schritt 1 – DURCHGEFUEHRT + GEMESSEN (2026-12-21)

**Gemacht: Adressrechnung von EX nach ID vorgezogen.** Neues Register
`idex_data_va <= rv1 + imm` (in ID, unter denselben Latch-Bedingungen wie
idex_rv1/idex_imm -> in jedem Takt bit-identisch zu `idex_rv1+idex_imm`); `data_va`
bleibt als Wire-Alias (`wire [31:0] data_va = idex_data_va;`), daher KEINE Aenderung
an den 7 Nutzungsstellen (dti, dt_hit, dt_pa, mem_pa, ptw_startva, addr_ls, addr_lo).
Der 32-Bit-Carry-Addierer ist damit aus dem kritischen EX-Pfad. Alle 12 Benches
gruen (inkl. mmu = Load-dann-Store-A/D-Walk) -> funktional beweisbar neutral.

**Messung (voller SoC, `measure_fmax_pipe.sh`, --freq 70 = echter Deckel im FAIL-Modus;
Log `04-.../pnr_pipe_meas.log`):**

| | gerouteter clk_cpu | Limiter |
|---|---|---|
| vorher | 44,41 MHz | dTLB-Lookup (data_va-Add -> Tag -> perm -> need_walk -> ex_stall) |
| nachher | **50,21 MHz (+13%)** | diffuser Control-Cone (s.u.) |

**Neuer kritischer Pfad (routing-dominiert, NICHT mehr dTLB):**
`idex_valid -> exmem_alu (ALU-SUM/COUT-Carry) -> idex_reg_write -> memwb_reg_write
-> mdu_busy -> ifault_pend -> ptw_is_fetch -> id_pc`, ~19,9 ns gesamt, davon ~7 ns
reines Routing; Platzierung springt (38,37)->(40,39)->(36,17)->(39,12)->(32,20).
Das ist der S14-"viele-fast-gleich-lange-Pfade"-Effekt in der Pipeline: EX
entscheidet in EINEM Takt ALU-Ergebnis + reg_write + MDU-Start + Fault/Walk-Status
+ naechster PC. >66 MHz hiesse diesen Cone zerlegen (Branch-Resolution
registrieren = Blase/Sprung, Flush/Trap-Umbau) -> Eingriff in die praezise
Fault-Logik, hohes Risiko, unsicherer (routing-dominierter) Gewinn.

**Nebengewinn:** Der 43,875-MHz-Board-Build hatte beim alten Deckel 44,41 nur
Marge 1,01 (riskant); bei 50,21 ist die Marge **1,14** (solide). Die Optimierung
macht den Board-Build also erst sicher.

**EHRLICHE BILANZ:** Die Pipeline gewinnt NICHT ueber den Takt (Deckel 50 <
Multi-Cycle ~68), sondern ueber CPI. Groesster offener Leistungshebel =
**Forwarding** (killt Interlock-Blasen) + **getrennte Write-Back-I/D-Caches**
(SDRAM@36MHz ist die Wand; Write-Through-L1 trifft bei jedem Store sofort SDRAM;
~103 KB BSRAM = Kapital). NICHT mehr MHz. Dokumentiert in `04-.../doku/S15-pipeline-kern-fmax.md`.
