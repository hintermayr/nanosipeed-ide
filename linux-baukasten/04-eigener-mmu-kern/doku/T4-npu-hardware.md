# T4 – Die NPU-Hardware: MAC, Requantisierung, MMIO

In [T2](T2-tflite-int8-quantisierung.md) steht die Mathematik: Punktprodukt in INT32,
dann Festkomma-Requantisierung auf INT8. Jetzt gießen wir genau diese Mathematik in Verilog
und hängen sie als MMIO-Gerät an den Prozessor aus [T3](T3-prozessor-architektur.md). Die
NPU ist bewusst **klein und durchschaubar** – vier Module, zusammen rund 350 Zeilen – und
trotzdem bit-genau zu TensorFlow Lite.

## T4.1 – Der Bauplan: vier Module

```mermaid
flowchart TB
  CPU["RISC-V-Kern<br/>(Linux)"] -->|MMIO-Bus<br/>sel/we/addr/wdata/rdata| SOC
  subgraph NPU["NPU @ 0x0200_E000"]
    SOC["npu_soc.v<br/>Bus-Adapter"] --> MMIO["npu_mmio.v<br/>Register + Scratchpads A/W/R + Ablauf-FSM"]
    MMIO --> MAC["npu_mac.v<br/>INT8-MAC, LANES=4 → INT32"]
    MMIO --> RQ["npu_requant.v<br/>gemmlowp-Requant → INT8"]
  end
  MMIO -->|irq| CPU
```

| Modul | Aufgabe | Entspricht in [T2](T2-tflite-int8-quantisierung.md) |
|---|---|---|
| `npu_mac.v` | Punktprodukt zweier INT8-Vektoren → INT32 | `acc = Σ q_w·q_in` |
| `npu_requant.v` | INT32 → INT8, TFLite-konform | `mbqm(acc,M0q,shift) + Z_out` + clamp |
| `npu_mmio.v` | Register, Scratchpads, Ablaufsteuerung | die „Verdrahtung" einer Schicht |
| `npu_soc.v` | Bus-Adapter zum SoC-Haus-Stil | hängt alles bei `0x0200_E` ein |

## T4.2 – `npu_mac.v`: das Herz (Multiply-Accumulate)

Das MAC-Rechenwerk bildet pro Takt `LANES = 4` vorzeichenbehaftete INT8-Produkte, summiert
sie in einem Addierbaum und akkumuliert in einem INT32-Register. Ein langer Vektor wird in
4er-Stücke zerlegt (mehrere `vld`-Takte); das erste trägt `clr` (Akkumulator nullen), das
letzte `last` (Ergebnis quantisieren und ausgeben).

```verilog
// vier INT8·INT8-Produkte dieses Takts, aufaddiert:
always @* begin
    psum = 0;
    for (i = 0; i < LANES; i = i + 1)
        psum = psum + $signed(a_data[i*8 +: 8]) * $signed(w_data[i*8 +: 8]);
end
wire signed [31:0] acc_base = clr ? 0 : acc;    // clr startet ein neues Punktprodukt
wire signed [31:0] acc_next = acc_base + psum;  // der laufende INT32-Akkumulator
```

**So liest man das:** `a_data`/`w_data` sind je ein 32-Bit-Wort = **4 gepackte INT8**
(`LANES*8`). Die `for`-Schleife ist vollständig **kombinatorisch** – im FPGA wird sie zu
vier Multiplizierern und einem Addierbaum, nicht zu einer Zeitschleife. Pro Takt wandert
ein 4er-Chunk durch; nach `NCHUNK` Takten ist das ganze Punktprodukt in `acc`.

Das MAC hat zusätzlich einen **einfachen** Ausgabepfad (reiner arithmetischer Shift + ReLU +
Sättigung), der ohne den vollen gemmlowp-Apparat auskommt:

```verilog
wire signed [31:0] shifted = acc_next >>> shift;                 // arithmetisch rechts
wire signed [31:0] activ   = (relu && shifted[31]) ? 0 : shifted;// ReLU
q_out <= sat8(activ);                                            // clamp auf INT8
```

Das ist nützlich für schnelle Tests (Register `RESULT`), aber für echte TFLite-Treue nimmt
man den Requant-Pfad aus T4.3 (Register `RESULT_RQ`).

### DSP-Abbildung: warum das fast nichts kostet

Ein signed 8×8-Produkt passt locker in einen Gowin-DSP-Multiplizierer. Die Synthese bildet
die vier Spuren bei `LANES=4` auf die DSP-Blöcke des GW2AR ab – gemessen landet die ganze
NPU auf **2×`MULT36X36` + 4×`MULT9X9`** (die vier MAC-Spuren plus der 32×32-Multiplizierer
der Requantisierung). Multiplizieren in **LUTs** wäre vielfach teurer; die DSP-Blöcke sind
genau dafür da (siehe [T3](T3-prozessor-architektur.md), T3.5).

## T4.3 – `npu_requant.v`: die gemmlowp-Kette in Logik

Dieses Modul ist [T2](T2-tflite-int8-quantisierung.md) in Hardware – rein kombinatorisch,
Bit für Bit wie die TFLite-Referenz. Der Reihe nach:

```verilog
wire signed [31:0] x = acc + bias;                 // ① x = acc + bias

wire pos = (shift > 0);                            // ② Shift-Richtung
wire [5:0] lsh = pos ? shift[5:0] : 0;
wire [5:0] rsh = pos ? 0 : (-shift);
wire signed [31:0] a = x <<< lsh;                  //    Links-Shift (M ≥ 1)

// ③ SaturatingRoundingDoublingHighMul(a, m0):
wire ov              = (a == m0) && (a == 32'sh80000000);
wire signed [63:0] ab    = $signed(a) * $signed(m0);
wire signed [63:0] nudge = (ab >= 0) ? 64'sd1073741824 : -64'sd1073741823;  // ±2^30
wire signed [63:0] divd  = (ab + nudge) / 64'sd2147483648;                   // /2^31
wire signed [31:0] srdhm = ov ? 32'sh7FFFFFFF : divd[31:0];

// ④ RoundingDivideByPOT(srdhm, rsh):
wire signed [31:0] mask   = (1 <<< rsh) - 1;
wire signed [31:0] thr    = (mask >>> 1) + (srdhm[31] ? 1 : 0);
wire signed [31:0] scaled = (srdhm >>> rsh) + ((srdhm & mask) > thr ? 1 : 0);

// ⑤ + Output-Zero-Point, Sättigung auf INT8:
wire signed [31:0] o = scaled + out_zp;
assign q = (o > 127) ? 127 : (o < -128) ? -128 : o[7:0];
```

Jede nummerierte Stufe hat ihr Gegenstück in `quantize.py` aus [T2](T2-tflite-int8-quantisierung.md):
`x=acc+bias`, `srdhm`, `rdbpot`, `+Z_out`, clamp. Zwei Feinheiten, an denen Nachbauten
scheitern und die hier stimmen:

- Das **64-Bit-Zwischenprodukt** `ab` (sonst Überlauf beim Verdoppeln).
- Die **Rundungs-Schwelle** `thr` mit dem `+1` für negative Werte (symmetrisches
  Ties-Runden) – exakt gemmlowps `RoundingDivideByPOT`.

Mit den Zahlen aus [T2](T2-tflite-int8-quantisierung.md) (`acc=12345`, `m0=1374389535`,
`shift=−6`) liefert dieses Modul in Simulation denselben INT8-Wert wie der TFLite-Interpreter
– das ist der Kern des bit-genauen Tests in [T5](T5-npu-treiber-cosim.md).

## T4.4 – `npu_mmio.v`: Register, Scratchpads, Ablauf

Hier wird aus den Rechenwerken ein **Gerät**, das der Prozessor bedienen kann. Drei
On-Chip-Speicher (Scratchpads) und ein Registerfile:

- **A-Scratchpad** (`0x40…`): die Aktivierungen (Eingabe-Patches), je Wort = 4 INT8.
- **W-Scratchpad** (`0x80…`): die Gewichte eines Filters.
- **R-Scratchpad** (`0xC0…`): die Ergebnisse (requantisierte INT8, vorzeichenerweitert).

### Die Registerkarte (Wortadressen)

| Adr | Name | R/W | Bedeutung |
|---|---|---|---|
| `0x00` | CTRL | W | `bit0 = start` |
| `0x01` | STATUS | R | `bit0 = busy`, `bit1 = done` |
| `0x02` | NCHUNK | RW | 4er-Chunks pro Zelle → Vektorlänge `NCHUNK·4` |
| `0x03` | CFG | RW | `[4:0]`=Shift (einfacher Pfad), `[8]`=ReLU |
| `0x04` | RESULT | R | INT8 des einfachen Shift-Pfads |
| `0x05` | ACC | R | voller INT32-Akkumulator (vor Requant) |
| `0x06` | IRQACK | W | löscht `done`/`irq` |
| `0x07` | RESULT_RQ | R | **INT8 aus TFLite-Requant** (der „echte" Ausgang) |
| `0x08` | M0 | RW | quantized multiplier `M0q ∈ [2^30,2^31)` |
| `0x09` | BIAS | RW | INT32-Bias (vor Requant zu ACC addiert) |
| `0x0A` | OUT_ZP | RW | Output-Zero-Point |
| `0x0B` | RQSHIFT | RW | vorzeichenbehafteter Exponent (`>0` links, `≤0` rechts) |
| `0x0C` | NBATCH | RW | Zellen pro `start` (Batch-Modus, Default 1) |

Man erkennt die INT8-Schicht aus [T2](T2-tflite-int8-quantisierung.md) eins zu eins wieder:
`M0`, `BIAS`, `OUT_ZP`, `RQSHIFT` sind genau die vier Requant-Parameter.

### Die Ablauf-FSM

Ein `start` rechnet `NBATCH` Zellen. Jede Zelle läuft über `NCHUNK` MAC-Takte:

```mermaid
stateDiagram-v2
  [*] --> S_IDLE
  S_IDLE --> S_RUN: start && NCHUNK≠0<br/>(idx=0, cellno=0)
  S_RUN --> S_RUN: idx < NCHUNK-1<br/>(idx++)
  S_RUN --> S_WAIT: idx == NCHUNK-1<br/>(letzter Chunk)
  S_WAIT --> S_RUN: mac_qvld && cellno<NBATCH-1<br/>(R[cellno]=requant; nächster Patch)
  S_WAIT --> S_IDLE: mac_qvld && letzte Zelle<br/>(done=1, irq=1)
```

In `S_WAIT` wird der fertige `mac_acc` durch `npu_requant` geschickt und als INT8 ins
R-Scratchpad gelegt (`rmem[cellno]`). Ist es die letzte Zelle, setzt die FSM `done`/`irq`;
sonst rückt sie den A-Patch um `NCHUNK` weiter und startet die nächste Zelle – **mit
denselben Gewichten**.

### Batch-Modus: ein `start` für eine ganze Zeile

Beim Falten teilen sich alle Ausgabezellen einer Zeile *denselben* Filter. Statt pro Zelle
einmal `start`+Poll (teurer MMIO-Overhead, siehe die Profilierung weiter unten), lädt der
Treiber `NBATCH` Patches hintereinander ins A-Scratchpad, einmal die Gewichte ins
W-Scratchpad, und holt nach *einem* `start` alle `NBATCH` Ergebnisse aus R. Clever dabei:
Es gibt **nur einen** Requant-Multiplizierer – im `S_WAIT` requantisiert er den laufenden
`mac_acc`, sonst (für den Leseport `RESULT_RQ`) den gelatchten `res_acc`. Kein zweiter DSP.

## T4.5 – `npu_soc.v`: Anschluss an den SoC

Der Bus-Adapter übersetzt den SoC-Haus-Stil (`wen/ren/addr/wdata/rdata`) auf die generische
`npu_mmio`-Schnittstelle. Die Byte-Adresse wird zur Wortadresse (`addr[9:2]`), damit Register
(`0x00…`) und Scratchpads (`0x40/0x80/0xC0…`) als Wörter adressierbar sind. Im SoC-Top kommt
genau ein Dekoder und ein Eintrag im Lese-Multiplexer dazu:

```verilog
wire is_npu = (mem_addr[31:12] == 20'h0200E);
npu_soc u_npu (.clk(clk), .resetn(resetn),
               .wen(is_npu & sc_access &  is_write),
               .ren(is_npu & sc_access & !is_write),
               .addr(mem_addr), .wdata(mem_wdata),
               .rdata(npu_rdata), .irq(npu_irq));
// ...
else if (is_npu) sc_rdata <= npu_rdata;
```

Mehr braucht es nicht – die NPU verhält sich wie jedes andere Peripheriemodul (UART, WS2812
…). Genau so ist sie im Monitor-Board `soc_npu_board.v` aus [T6](T6-modell-aufs-board.md)
eingehängt.

## T4.6 – Was das kostet (ehrliche Zahlen)

Das NPU-Monitor-Board (`soc_npu_board`) synthetisiert sauber durch (0 Fehler) und passt:

| Größe | Wert |
|---|---|
| LUT4-Auslastung | ~48 % |
| DSP | 2×`MULT36X36` + 4×`MULT9X9` |
| Fmax (PnR) | ~35,7 MHz |
| Bitstream | ~7,3 MB |

Zwei ehrliche Einschränkungen (mehr dazu in [T6](T6-modell-aufs-board.md)):

1. **Orchestrierungs-gebunden.** Die Profilierung kleiner Schichten zeigt: Nur ~12 % der Zeit
   steckt im NPU-MMIO, ~84 % in CPU-seitigem `im2col` und Orchestrierung. Für kleine Layer
   lohnt sich **kein** DMA; der echte Hebel wäre eine HW-Adressgenerierung fürs `im2col`.
2. **NPU + Pipeline-Forwarding passen nicht zusammen aufs selbe FPGA.** Beide zusammen sprengen
   die Kapazität (LUT4 93 %, Routing). Darum läuft das NPU-Board mit dem schlanken
   Multi-Cycle-Kern, der Forwarding-Pipelinekern ist ein getrenntes Experiment.

## T4.7 – Eine MMIO-Transaktion im Takt

Was passiert, wenn der Kern `*npu_reg(base, NPU_CTRL)=1` schreibt? Der SoC-Bus setzt für
einen Takt `sel & we`, `addr=0x00`, `wdata=1`. Die FSM sieht `start` und läuft los:

```
Takt:     | t0     | t1    | t2    | t3    | ... | tN   | tN+1
Bus:      | CTRL=1 |       |       |       |     |      | STATUS lesen
FSM:      | S_IDLE | S_RUN | S_RUN | S_RUN | ... |S_WAIT| S_IDLE(done)
MAC idx:  |   -    |   0   |   1   |   2   | ... | last |
busy:     |   0    |   1   |   1   |   1   | ... |  1   |  0
done:     |   0    |   0   |   0   |   0   | ... |  0   |  1
```

Der Kern pollt in der Zwischenzeit `STATUS` (`while(!(… & 0x2))`). Für ein Punktprodukt der
Länge `NCHUNK·4` dauert die Rechnung `NCHUNK + 1` Takte – winzig gegen die Zeit, die der Kern
zum Füllen der Scratchpads braucht (darum ist Polling vernachlässigbar,
[T5](T5-npu-treiber-cosim.md)).

## T4.8 – Batch-Modus an Zahlen

Angenommen eine Conv-Spur: ein Filter (`NCHUNK=2`, also Länge 8) über `NBATCH=3` Patches.
Der Treiber legt die drei Patches hintereinander ins A-Scratchpad:

```
A-Scratchpad:  [Patch0_w0][Patch0_w1] [Patch1_w0][Patch1_w1] [Patch2_w0][Patch2_w1]
                 abase=0                 abase=2                 abase=4
W-Scratchpad:  [W_w0][W_w1]   (einmal, für alle drei)
```

Die FSM rechnet Zelle 0 (`idx 0→1`, `S_WAIT` → `rmem[0]`), rückt `abase+=2`, rechnet Zelle 1
(`rmem[1]`), dann Zelle 2 (`rmem[2]`), und meldet erst dann `done`. **Ein** `start`, **ein**
Poll, drei Ergebnisse in `R`. Das spart zwei `start`/Poll-Runden – gemessen bringt es
allerdings fast nichts, weil der Flaschenhals das CPU-seitige `im2col` ist, nicht die
MMIO-Runden ([T5](T5-npu-treiber-cosim.md)). Ein lehrreiches „richtig gebaut, am falschen
Engpass".

## T4.9 – Einfacher Pfad vs. Requant-Pfad

Die NPU bietet zwei Ausgänge für denselben Akkumulator:

| Register | Pfad | Wann |
|---|---|---|
| `RESULT (0x10)` | `sat8(relu? max(0, acc>>shift) : acc>>shift)` | schnelle Tests, einfache Netze |
| `RESULT_RQ (0x1C)` | volle gemmlowp-Requant (`npu_requant.v`) | **echte TFLite-Treue** |

Der einfache Pfad lebt im MAC selbst (nur ein arithmetischer Shift), der Requant-Pfad ist das
eigene Modul `npu_requant.v`. Für ein bit-genaues `.tflite`-Ergebnis **immer** `RESULT_RQ`
nehmen – der einfache Shift rundet anders als gemmlowp und wäre nur „ungefähr" richtig.

## T4.10 – Wie die Hardware geprüft wird

Jedes Modul hat eine eigene Testbench, die in Sekunden in `iverilog` läuft:

| Bench | prüft |
|---|---|
| `tb_npu_mac.v` | Punktprodukte verschiedener Länge, Vorzeichen, `clr`/`last`-Timing |
| `tb_npu_requant.v` | die gemmlowp-Kette gegen numpy-Referenzvektoren (87/87) |
| `tb_npu_mmio.v` | Register schreiben/lesen, FSM-Ablauf, `done`/`irq` |
| `tb_npu_soc.v` | Bus-Adapter, Byte→Wort-Adressierung |
| `tb_npu_batch.v` | Batch-Modus (`NBATCH>1`), R-Scratchpad |

Erst wenn alle grün sind, geht es in die End-zu-End-Co-Simulation
([T5](T5-npu-treiber-cosim.md)). Diese Schichtung – Unit-Benches, dann System-Co-Sim, dann
Fuzzing – ist dieselbe Disziplin, die ein echtes Chip-Projekt verwendet, nur im Kleinen.

> 🦣 **Die Lehre dieses Kapitels.** Eine „NPU" ist keine Hexerei: ein MAC-Addierbaum auf
> DSP-Blöcken, eine kombinatorische gemmlowp-Kette, ein Registerfile mit drei Scratchpads und
> eine kleine FSM. Jede Zeile hat ihr Gegenstück in der Mathematik aus
> [T2](T2-tflite-int8-quantisierung.md). Teuer ist nicht das Rechnen, sondern das Füttern –
> eine Lektion, die das Treiber-Kapitel vertieft.
