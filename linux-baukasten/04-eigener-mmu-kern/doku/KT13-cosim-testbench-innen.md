# KT13 – Die Co-Sim-Testbench von innen

Wie „läuft" ein C-Programm in einer Verilog-Simulation, und wie wird sein Ergebnis geprüft?
Dieser Anhang öffnet `tb_soc_cnn.v` – die Testbench, die das ganze CNN end-to-end gegen die
numpy-Referenz hält – und zeigt die wenigen, aber entscheidenden Zeilen.

## KT13.1 – Der Aufbau

Die Testbench instanziiert den **echten** Sim-SoC (`soc_pipe_top`, enthält den Pipeline-Kern,
L1, CLINT/PLIC und die NPU), lädt die Firmware ins BRAM und lässt einen Takt laufen:

```verilog
soc_pipe_top u_top(.clk(clk), .resetn(resetn), .ext_src(1'b0), .con_last(con_last));

initial $readmemh("cnn_test.hex", u_top.bram);   // C-Programm ins BRAM laden
always #5 clk = ~clk;                             // 100-MHz-Simulationstakt
```

`$readmemh` füllt das Boot-BRAM mit dem compilierten `cnn_test` – genau wie die echte Synthese
die Firmware per `$readmemh` einbettet ([T3](T3-prozessor-architektur.md)). Es gibt **keinen**
Trick, kein Hardware-Stub: Der simulierte RISC-V-Kern führt denselben Maschinencode aus, der
auch aufs Board ginge.

## KT13.2 – Wie das Ergebnis herauskommt: `con_last`

Das C-Programm schreibt sein gepacktes Ergebniswort (`klasse<<28 | checksum`) in ein
bestimmtes Konsolen-/Ausgaberegister; der SoC führt dessen letzten Wert als `con_last` heraus.
Die Testbench liest die Referenz aus `cnn_expected.txt` (von `gen_cnn.py`,
[KT12](KT12-referenzgenerator.md)) und wartet, bis der Kern fertig ist:

```verilog
code = $fscanf(fd, "%h", expected);         // numpy-Referenz einlesen
...
for (i = 0; i < 2000000 && !done; i = i + 1) begin
    @(posedge clk);
    if (con_last === expected) done = 1;    // Kern hat das erwartete Wort ausgegeben
end
```

Am Ende der Vergleich:

```verilog
if (con_last !== expected)
    $display("  FAIL  packed=0x%08x, erwartet 0x%08x (nach %0d Takten)", con_last, expected, i);
else
    $display("  ok    Klasse %0d, Prüfsumme über ALLE Schichten korrekt (%0d Takte)",
             con_last[31:28], i);
```

Weil das Wort die FNV-Prüfsumme über **alle** Zwischenausgaben enthält, bedeutet „ok", dass
jede einzelne INT8-Zahl in jeder Schicht mit numpy übereinstimmt – nicht nur die Endklasse.

## KT13.3 – Das eingebaute Profiling

Dieselbe Testbench misst, wohin die Takte gehen – die Quelle der „~84 % Orchestrierung"-Aussage
aus [T5](T5-npu-treiber-cosim.md). Ein Zähler beobachtet die NPU-Bus-Signale und die
Pipeline-Stalls:

```verilog
always @(posedge clk) if (resetn) begin
    if (u_top.u_npu.wen) npu_wr = npu_wr + 1;              // NPU-Schreibzugriffe
    if (u_top.u_npu.ren) begin
        npu_rd = npu_rd + 1;
        if (u_top.u_npu.addr[9:2] == 8'd1) npu_poll = npu_poll + 1;  // STATUS-Polls
    end
    if (!done) begin
        run_cyc = run_cyc + 1;
        if (u_top.u_core.stall)    stall_cyc   = stall_cyc + 1;   // Interlock-Bubble
        if (u_top.u_core.ex_stall) exstall_cyc = exstall_cyc + 1; // MDU/PTW-Stall
    end
end
```

Daraus die `[PROF]`-Zeilen am Ende:

```
[PROF] NPU-MMIO: 644 Transaktionen (… W, … R, davon … STATUS-Poll) ~ 32200 Takte (~12%);
       Rest = CPU-Orchestrierung (im2col/Pool/Argmax)
[PROF] Pipeline: … Interlock-Bubbles (~…%) + … EX-Stalls (MDU/PTW) von … Takten
```

**Das ist Hardware-Introspektion, wie sie in echten Projekten üblich ist:** Man misst am
lebenden (simulierten) System, statt zu raten. Genau diese Messung hat die Architektur-
Einsicht geliefert (orchestrierungs-gebunden, DMA lohnt nicht – [KT10](KT10-ausblick-echte-npus.md)).

## KT13.4 – Warum „Co"-Simulation?

„Co" (gemeinsam), weil **zwei Welten zusammen** simuliert werden: die **Software** (compilierter
C-Code im BRAM) und die **Hardware** (Verilog-Kern + NPU). Die Alternative wären getrennte
Tests – einmal die Hardware mit künstlichen Bus-Stimuli, einmal die Software gegen ein
Software-Modell der NPU. Co-Simulation prüft beides **im Zusammenspiel**: echter Treiber,
echte Bus-Protokolle, echte Timing-Abhängigkeiten. Fehler, die nur an der Nahtstelle
auftreten (falsches Register-Offset, Race beim `done`-Bit, Byte-Reihenfolge beim Packen),
fallen nur hier auf.

## KT13.5 – Der Simulations-Workflow

```mermaid
flowchart LR
  G["gen_cnn.py<br/>→ cnn_data.h + cnn_expected.txt"] --> C["gcc: crt0.S + cnn_test.c<br/>→ cnn_test.hex"]
  C --> I["iverilog: tb_soc_cnn.v + SoC + NPU<br/>→ cosim.vvp"]
  I --> V["vvp cosim.vvp<br/>$readmemh lädt Firmware, Takt läuft"]
  V --> R{"con_last == expected?"}
  R -->|ja| OK["ok + [PROF]-Zeilen"]
  R -->|nein| F["FAIL + beide Worte"]
```

Der ganze Durchlauf dauert Sekunden – schnell genug, um ihn in `run_cnn_fuzz.sh` hundertfach
mit neuen Zufallsnetzen zu wiederholen.

> 🦣 **Die Lehre dieses Anhangs.** Eine Co-Sim-Testbench ist überraschend schlank: Firmware ins
> BRAM, Takt laufen lassen, ein Ergebniswort gegen die Referenz prüfen – plus ein paar Zähler
> fürs Profiling. Der Wert liegt darin, dass **echte Software auf echter Hardware-Logik** läuft,
> nicht Modell gegen Modell. Deshalb glaubt man dem „bit-genau".
