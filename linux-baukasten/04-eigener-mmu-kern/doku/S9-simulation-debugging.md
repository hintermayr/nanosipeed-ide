# S9 – Simulieren, Testen und Fehler finden (Methodik)

[S3](S3-kern-simulieren.md) hat gezeigt, *dass* wir jeden Meilenstein simulieren, bevor
etwas aufs Board kommt. Dieses Kapitel zeigt die **Methodik dahinter**: wie eine
Simulation überhaupt abläuft, wie eine Testbench als Gegenspieler der CPU aufgebaut
ist, wie sich ein Test selbst prüft – und wie man einen echten Fehler findet. Alle
Beispiele sind reale Dateien aus diesem Projekt; wir erfinden nichts.

Der rote Faden ist einfach: **nie auf gut Glück bauen.** Jede Erweiterung des Kerns,
jeder neue Peripherie-Controller und jedes Firmware-Programm wird erst in der
Simulation grün, bevor ein Bitstream entsteht.

## S9.1 Warum simulieren statt gleich aufs Board?

Man *könnte* jede Idee gleich synthetisieren, flashen und am echten Board probieren.
Das ist aber aus zwei Gründen eine schlechte Arbeitsweise:

| Kriterium            | Simulation (Icarus)        | Board (Himbächel-Flow)              |
|----------------------|----------------------------|-------------------------------------|
| Iterationszeit       | **Sekunden** (compile+run) | **~10 min** (Synthese→P&R→Flash)    |
| Sichtbarkeit         | **jedes Signal, jeder Takt** | nur UART + ein paar LEDs           |
| Fehler eingrenzen    | `$display`, Wellenform      | raten, Logikanalysator anklemmen    |
| Determinismus        | voll reproduzierbar         | Timing-/Temperatur-Effekte möglich  |
| Kosten pro Versuch   | 0                          | Flash-Zyklen, Wartezeit             |

💡 Rechne es durch: Wer einen Bug in 30 Durchläufen eingrenzt, braucht in der
Simulation ein paar Minuten – auf dem Board einen halben Tag. Und auf dem Board
*sieht* man den Fehler nicht einmal, man sieht nur, dass die Ausgabe falsch ist.

Darum gilt im Projekt die Reihenfolge: **erst Sim grün, dann Bitstream.** Das Board
ist der letzte Schritt, nicht der erste.

## S9.2 Das Werkzeug: Icarus Verilog

Simuliert wird mit **Icarus Verilog** aus der `oss-cad-suite`. Zwei Programme reichen:

| Programm   | Aufgabe                                                        |
|------------|---------------------------------------------------------------|
| `iverilog` | **Compiler**: Verilog-Quellen → ausführbares Sim-Programm (`.vvp`) |
| `vvp`      | **Laufzeit**: führt das `.vvp` aus, erzeugt die UART-Ausgabe   |

Der Ablauf ist immer derselbe:

```bash
export PATH="$HOME/oss-cad-suite/bin:$PATH"
iverilog -g2012 -o sim.vvp  tb_xxx.v  <dut>.v  <modelle>.v   # compile
vvp sim.vvp                                                   # run
```

`-g2012` wählt den SystemVerilog-2012-Sprachstandard (den die Kerne nutzen). Als
Eingänge bekommt `iverilog` **die Testbench** (`tb_*.v`), den **zu testenden Kern**
(das *Device Under Test*, DUT) und alle **Verhaltensmodelle** der Peripherie.

## S9.3 Ein echtes Sim-Skript, Zeile für Zeile

Jedes `sim_*.sh` fügt zwei Welten zusammen: es baut die **C-Firmware** und startet
die **Simulation**. Hier `sim_fat.sh` komplett – es mountet eine SD-Karte (FAT12)
und liest `HELLO.TXT`:

```bash
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"; MK="../01-minikernel"
echo "== FAT12-Image bauen =="
python3 -I mkfatimg.py                               # erzeugt sdcard.hex (Kartenabbild)
echo "== Firmware =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S fat_demo.c -o fat.elf
"$TC/riscv-none-elf-objcopy" -O binary fat.elf fat.bin
python3 -I "$MK/bin2hex.py" fat.bin firmware.hex >/dev/null
echo "== Sim =="
"$TC/iverilog" -g2012 -o tbfat.vvp tb_fat.v rv32ima_mmu_core.v sd_mac.v sd_model_multi.v ../../src/cores/sd_spi.v
"$TC/vvp" tbfat.vvp 2>/dev/null | grep -v "Not enough"
rm -f firmware.hex fat.elf fat.bin tbfat.vvp sdcard.bin sdcard.hex
```

Die Stationen, die jedes dieser Skripte durchläuft:

```mermaid
graph LR
  C["fat_demo.c<br/>Prüf-Firmware"] -->|riscv-none-elf-gcc| E["fat.elf"]
  E -->|objcopy -O binary| B["fat.bin"]
  B -->|bin2hex.py| H["firmware.hex"]
  TB["tb_fat.v + rv32ima_mmu_core.v<br/>+ sd_mac.v + sd_model_multi.v"] -->|iverilog| V["tbfat.vvp"]
  H -->|$readmemh| V
  V -->|vvp| O["UART-Ausgabe<br/>(Dateiinhalt + '$')"]
```

📐 Merke dir diese **Sim-Pipeline** – sie ist bei *jedem* `sim_*.sh` gleich:
`gcc → objcopy → bin2hex → iverilog → vvp`. Die Firmware wird zur `firmware.hex`,
die die Testbench per `$readmemh` in ihren simulierten RAM lädt. Ab da läuft echter
RISC-V-Code auf dem simulierten Kern.

💡 `python3 -I` startet den Interpreter **isoliert** (kein `sys.path[0]`, keine
Umgebungs-Pakete). So kann kein untergeschobenes `json.py` o. ä. aus dem
Arbeitsverzeichnis mitlaufen – eine kleine, aber gute Gewohnheit bei
Hilfsskripten.

## S9.4 Die Testbench als Gegenspieler

Die Testbench (`tb_*.v`) ist kein Teil der Hardware – sie ist die **Umgebung**, in
der die CPU läuft. Sie erzeugt Takt und Reset, hängt den Kern an einen simulierten
Speicherbus, spielt die Peripherie und schreibt die UART-Ausgabe aufs Terminal.
Sehen wir uns `tb_fat.v` in seinen Bestandteilen an.

**1) Takt und Reset erzeugen.** Ein freilaufender 100-MHz-Takt und ein Reset, der
nach 20 Takten losgelassen wird:

```verilog
reg clk=0; always #5 clk=~clk;                         // Periode 10 ns
reg resetn=0; initial begin repeat(20) @(posedge clk); resetn=1; end
```

**2) Das DUT instanziieren.** Der eigene Kern hängt mit seinem PicoRV32-artigen
Speicherbus (`mem_valid/addr/wdata/wstrb` → DUT, `mem_ready/rdata` ← Testbench) an
der Testbench; Interrupts sind hier auf 0 gelegt:

```verilog
rv32ima_mmu_core cpu(.clk(clk),.resetn(resetn),
    .mem_valid(mem_valid),.mem_instr(mem_instr),.mem_addr(mem_addr),
    .mem_wdata(mem_wdata),.mem_wstrb(mem_wstrb),
    .mem_ready(mem_ready),.mem_rdata(mem_rdata),
    .irq_timer(1'b0),.irq_soft(1'b0),.irq_ext(1'b0));
```

**3) Stimuli: Adressdekodierung und Speicher.** Die Testbench ist ein winziger SoC
aus Adress-Fenstern: RAM, ein UART-Sendefenster und die SD-Peripherie. Der RAM wird
aus `firmware.hex` geladen:

```verilog
wire access = mem_valid && !mem_ready;  wire we = (mem_wstrb!=4'b0);
wire is_ram = (mem_addr < 32'h0008_0000);
wire is_utx = (mem_addr == 32'h0200_0008);     // UART-Sendefenster
wire is_sd  = (mem_addr[31:12] == 20'h02004);  // SD-Controller
reg [31:0] ram[0:131071]; initial $readmemh("firmware.hex", ram);
```

**4) Ausgabe mit `$write`/`$display` und der Abbruch bei `$`.** Schreibt die Firmware
ein Byte ins UART-Fenster, gibt die Testbench es aus. Das **Sentinel-Zeichen `$`**
(ASCII `0x24`) ist die Verabredung „ich bin fertig" – es setzt `done` und beendet die
Simulation mit `$finish`:

```verilog
end else if (is_utx) begin
    if (mem_wdata[7:0]==8'h24) done=1;          // '$' = Firmware signalisiert Ende
    else $write("%c", mem_wdata[7:0]);          // sonst Zeichen ausgeben
end
...
if (done) $finish;
```

**5) Ein Timeout als Reißleine.** Hängt die Firmware (Endlosschleife, nie
gesendetes `$`), darf die Simulation nicht ewig laufen. Ein `initial`-Block bricht
nach fester Zeit mit sichtbarer Meldung ab:

```verilog
initial begin #80000000; $display("TIMEOUT"); $finish; end
```

⚠️ **Ohne Timeout kein brauchbarer Test.** Ein Hänger ohne Reißleine blockiert den
ganzen Durchlauf und sieht in der Automatik aus wie „läuft noch" statt wie „kaputt".
Jede Testbench im Projekt hat deshalb ihr `#…; $display("TIMEOUT"); $finish;`.

## S9.5 Selbstprüfende Tests: PASS statt Augenmaß

Eine Ausgabe anzusehen und „sieht gut aus" zu sagen, ist kein Test. Im Projekt
**prüft sich jeder Lauf selbst** und druckt ein eindeutiges Urteil. Dafür gibt es
zwei Spielarten.

**a) Die Firmware prüft sich selbst.** Das C-Prüfprogramm rechnet jeden Fall nach,
vergleicht mit dem Erwarteten und druckt am Ende `PASS n/n` (oder `FAIL#k`), bevor
es das Sentinel `$` sendet. So entstehen die Urteile aus [S3](S3-kern-simulieren.md):

```
./sim_m4.sh   →  PASS 13/13     (CSRs/Traps/Privileg)
./sim_m5.sh   →  PASS  5/5      (Sv32-MMU)
./sim_m7.sh   →  PASS 26/26     (SDRAM-Controller)
```

**b) Die Testbench prüft die Hardware direkt.** Manche Tests prüfen Signale, die die
Firmware gar nicht sieht (z. B. PWM-Tastverhältnis). Dann zählt die *Testbench*
selbst – wie in `tb_periph.v` mit einer kleinen Prüf-Task:

```verilog
task tchk(input c, input [127:0] n); begin
    ttot=ttot+1;
    if(c) begin tpass=tpass+1; $display("  [ok] %0s",n); end
    else  $display("  [FAIL] %0s",n);
end endtask
...
$display("TB-PASS %0d/%0d", tpass, ttot);
```

💡 Das Muster ist immer gleich: **ein Zähler für geprüfte Fälle, ein Zähler für
bestandene, am Ende eine Zeile `PASS n/n`.** Diese eine Zeile – nicht das
Bauchgefühl – ist der Beweis.

## S9.6 Differenzielles Testen gegen PicoRV32

Für den Kern selbst gibt es eine noch strengere Prüfung: **gegen eine zweite,
unabhängige Implementierung.** Beim M-Befehlssatz (Mul/Div) ist der bewährte
**PicoRV32** die Referenz. `sim_m2.sh` lässt *dieselbe* Firmware auf beiden Kernen
laufen und verlangt **identische** UART-Ausgabe:

```bash
echo "== PicoRV32 (Referenz, ENABLE_MUL/DIV) =="
"$TC/iverilog" -g2012 -o tb_pico.vvp tb_md.v "$PICO"
"$TC/vvp" tb_pico.vvp 2>/dev/null | grep -v "Not enough" > ref.txt

echo "== eigener rv32im_core =="
"$TC/iverilog" -g2012 -DCORE_MINE -o tb_mine.vvp tb_md.v rv32im_core.v
"$TC/vvp" tb_mine.vvp 2>/dev/null | grep -v "Not enough" > mine.txt

if diff -q ref.txt mine.txt >/dev/null; then
    echo "IDENTISCH  ->  M2 bestanden ($(wc -l < mine.txt) Zeilen)"
else
    echo "UNTERSCHIED:"; diff ref.txt mine.txt; exit 1
fi
```

📐 Der Clou: Dieselbe `tb_md.v` dient beiden, umgeschaltet per `-DCORE_MINE`. Jede
Abweichung – eine falsche Vorzeichenbehandlung in `DIV`, ein Rundungsfehler in
`MULH` – fällt sofort als `diff`-Zeile auf. Man braucht die „richtige" Antwort nicht
selbst zu kennen; der Referenzkern liefert sie. Dieses Verfahren trägt die
I- und M-Erweiterung (siehe [K1](K1-code-rv32i.md) und die M-Extension aus
[Kapitel 8](08-m-extension.md)).

## S9.7 Modell-basiertes Testen: SD, W5500, SDRAM

Peripherie testet man nicht gegen echte Chips, sondern gegen
**Verhaltensmodelle** – kleine Verilog-Module, die das Protokoll des echten Bausteins
nachbilden. Im Projekt gibt es u. a.:

| Modell               | bildet nach                          | genutzt von             |
|----------------------|--------------------------------------|-------------------------|
| `sd_model.v`         | SD-Karte (SPI, Einzelblock)          | `tb_sd.v` / `sim_sd.sh` |
| `sd_model_multi.v`   | SD-Karte mit FAT12-Image, Mehrblock  | `tb_fat.v` / `sim_fat.sh` |
| `w5500_model.v`      | W5500-Ethernet-Chip (TCP-Zustände)   | `tb_web.v` / `sim_web.sh` |

Das Modell antwortet wie der echte Chip auf dem SPI-Bus. `sd_model_multi.v` z. B.
beantwortet `CMD17` (Block lesen), indem es 512 Bytes aus seinem Kartenabbild liefert:

```verilog
8'd17: begin                                       // CMD17: Single-Block lesen
    rbuf[0]=8'h00; rbuf[1]=8'hFF; rbuf[2]=8'hFE;    // R1 + Start-Token
    for (k=0;k<512;k=k+1) rbuf[3+k]=cardmem[(cmd_arg*512)+k];   // Block cmd_arg
    rbuf[515]=8'hFF; rbuf[516]=8'hFF; rlen=517;     // Dummy-CRC
end
```

So lässt sich der **ganze Stack** – Firmware → `sd_mac`-Controller → SPI → Karte –
in der Simulation durchspielen, ohne je eine echte Karte zu stecken. Genau in diesen
Modellen stecken aber auch die kniffligsten Fehler, denn sie bilden fremdes Protokoll
nach. Die zwei folgenden Fallstudien sind echte Bugs aus diesem Projekt.

## S9.8 Debugging-Technik 1: `$display`-Instrumentierung

Das wichtigste Werkzeug ist unspektakulär: **gezielte Druckbefehle an der richtigen
Stelle.** Wenn ein selbstprüfender Test `FAIL` meldet, man aber nicht weiß *warum*,
streut man temporär `$display` in die verdächtige Logik und liest Takt für Takt mit,
was wirklich passiert:

```verilog
// temporär, zum Mitlesen des SD-Protokolls:
8'd17: begin
    $display("[sd] CMD17 arg=%h -> block %0d @%0t", cmd_arg, cmd_arg, $time);
    ...
end
```

Die Ausgabe zeigt sofort, ob das Modell den **richtigen Block** liest, ob das
Kommando überhaupt ankommt und *wann*. Ist der Fehler gefunden und behoben, fliegen
die Zeilen wieder raus. Das klingt simpel, ist aber in der Praxis schneller als jede
Wellenform – weil man genau das druckt, was zählt.

## S9.9 Debugging-Technik 2: Wellenformen mit GTKWave

Wo der Fehler im *Timing* liegt (Handshake, Taktbeziehungen), sieht man mehr in einer
**Wellenform**. Jede Testbench kann per `$dumpfile`/`$dumpvars` eine VCD-Datei
schreiben:

```verilog
initial begin
    $dumpfile("sim.vcd");
    $dumpvars(0, tb_fat);   // 0 = alle Hierarchieebenen ab tb_fat
end
```

Danach:

```bash
iverilog -g2012 -o sim.vvp tb_fat.v rv32ima_mmu_core.v sd_mac.v sd_model_multi.v ../../src/cores/sd_spi.v
vvp sim.vvp
gtkwave sim.vcd    # aus der oss-cad-suite
```

In GTKWave verfolgt man `sd_sck`, `sd_mosi`, `sd_miso` und `mem_addr` nebeneinander
und *sieht*, an welcher Taktflanke das Protokoll aus dem Tritt gerät – genau wie in
den Traces aus [V1](V1-datenpfad-detail.md) und [V3](V3-sdram-timing.md). Für das
schnelle „welcher Wert ist falsch" bleibt `$display` meist das bessere Werkzeug; für
das „an welcher Flanke kippt es" ist es die Wellenform.

## S9.10 Fallstudie: der `cmd_arg`-Bug im SD-Modell

**Symptom.** `sim_fat.sh` las die SD-Karte, bekam aber Müll statt des erwarteten
Dateiinhalts von `HELLO.TXT`. Die Firmware selbst war unverdächtig – dieselbe lief
gegen das Einzelblock-Modell (`sim_sd.sh`) korrekt.

**Eingrenzen.** Ein `$display` im `CMD17`-Zweig des Modells (wie in S9.8) zeigte: die
Firmware fragte **den richtigen Block** an, aber `cmd_arg` im Modell hatte den
**falschen Wert**. Der Fehler saß also im Modell, beim Zusammenbauen des Arguments
aus den empfangenen Kommandobytes.

**Ursache.** Ein SD-Kommando ist 6 Bytes: `[Kmd-Index][Arg 31:24][Arg 23:16][Arg
15:8][Arg 7:0][CRC]`. Die Blocknummer steckt in den **Bytes 1..4**. In der ersten
Fassung hatte das Modell die Bytes verrutscht zusammengesetzt (das CRC-Byte mit
hineingezogen bzw. um eins verschoben) – `cmd_arg` zeigte dadurch auf den falschen
Block, und `cardmem[cmd_arg*512 + k]` las an der falschen Stelle.

**Fix.** Argument sauber aus den Bytes 1..4 bilden, die CRC ignorieren – festgehalten
im Kommentar, damit der Fehler nicht zurückkehrt:

```verilog
cmd_idx = cmdb[0] & 8'h3F;
cmd_arg = {cmdb[1], cmdb[2], cmdb[3], cmdb[4]};   // Arg = Kommandobyte 1..4 (nicht die CRC!)
```

**Lehre.** Der Bug war **im Prüfwerkzeug**, nicht im Prüfling. Modelle für fremde
Protokolle sind selbst Code und müssen gegen eine zweite Referenz plausibilisiert
werden (hier: das Einzelblock-Modell, das denselben Controller korrekt bediente).

## S9.11 Fallstudie: der W5500-LISTEN/ESTABLISHED-Timing-Bug

**Symptom.** `sim_web.sh` lief in den `TIMEOUT`: Die Webserver-Firmware öffnete den
Socket, ging in `LISTEN` – und bekam nie eine Verbindung, obwohl das `w5500_model.v`
eine simulierte Anfrage einspeisen sollte.

**Eingrenzen.** `$display` auf die Socket-Statusregister (`Sn_SR`) und die
Modell-Zustände zeigte eine **Race Condition**: Das Modell setzte den Status auf
`ESTABLISHED`, *bevor* die Firmware `LISTEN` überhaupt gelesen hatte. Die Firmware sah
den Übergang `LISTEN → ESTABLISHED` nie – sie las erst `LISTEN`, als der Zustand
schon weitergesprungen war, und wartete ewig.

**Ursache.** Verbindungsaufbau und Firmware-Polling waren nicht synchronisiert. Eine
„eingehende Verbindung" nach fester Zeit anzustoßen ist falsch, weil die Firmware zu
einem beliebigen Zeitpunkt pollt.

**Fix.** Die Verbindung wird erst **ausgelöst, wenn der Host das Statusregister
während `LISTEN` liest** – und dann mit einer kurzen Verzögerung (`conn_cnt`) auf
`ESTABLISHED` gehoben, sodass die Firmware den Übergang garantiert sieht:

```verilog
// Host liest Sn_SR waehrend LISTEN -> simulierte Verbindung anstossen
if (rb[7:3]==5'd1 && fraddr==16'h0003 && s0reg[8'h03]==SR_LISTEN) arm_connect <= 1'b1;
...
if (arm_connect && !connecting && !connected) begin
    connecting <= 1'b1; conn_cnt <= 0; arm_connect <= 1'b0;
end
if (connecting && !connected) begin
    if (conn_cnt < 40) conn_cnt <= conn_cnt + 1;
    else begin connected<=1; connecting<=0;
         s0reg[8'h03] <= SR_ESTAB; /* + RX-Puffer mit HTTP-Anfrage füllen */ end
end
```

**Lehre.** **Handshakes nie an die Uhr koppeln, immer an ein Ereignis des
Gegenübers.** Das Modell reagiert jetzt auf das Verhalten der Firmware, statt blind
einem Timer zu folgen – damit ist die Simulation reproduzierbar und timing-robust.

## S9.12 Die Debug-Schleife als Methode

Beide Fallstudien folgen derselben Schleife. Sie ist die eigentliche Methodik dieses
Kapitels:

```mermaid
graph TD
  A["Test läuft:<br/>FAIL#k / TIMEOUT / falsche Ausgabe"] --> B["eingrenzen:<br/>welcher Fall? welches Modul?"]
  B --> C["instrumentieren:<br/>$display / $dumpvars an die Stelle"]
  C --> D["Sim erneut (Sekunden)<br/>Werte Takt für Takt lesen"]
  D --> E{"Ursache<br/>erkannt?"}
  E -->|nein| C
  E -->|ja| F["fixen:<br/>Kern / Modell / Firmware"]
  F --> G["rerun: PASS n/n ?"]
  G -->|nein| B
  G -->|ja| H["Instrumentierung entfernen,<br/>Erkenntnis als Kommentar sichern"]
```

💡 Entscheidend ist, dass **ein Durchlauf Sekunden kostet**. Nur deshalb darf man die
Schleife `instrumentieren → rerun → lesen` zehnmal drehen, bis man die Ursache
*sieht* statt sie zu raten. Genau das macht die Simulation dem Board überlegen.

## S9.13 Typische Fallen (⚠️ Checkliste)

| Falle                      | Symptom                              | Abhilfe                                           |
|----------------------------|--------------------------------------|---------------------------------------------------|
| `$readmemh`-Pfad falsch    | RAM bleibt 0, CPU läuft ins Leere    | relativer Pfad zum Lauf-Verzeichnis; `firmware.hex` muss *vor* `vvp` liegen (das Skript baut sie) |
| Falsche Wortzahl im RAM    | Firmware passt nicht / Adresse out-of-range | `reg [31:0] ram[0:131071]` groß genug? Index `widx = mem_addr[18:2]` deckt den Bereich ab? |
| `'x`-Propagation           | Vergleiche werden `x`, Test „hängt"  | BSS/Speicher initialisieren (`initial … = 0`), uninitialisierte Regs im Modell vermeiden |
| Handshake-Race             | sporadischer `TIMEOUT`, mal grün mal rot | Reaktion an ein **Ereignis** koppeln, nicht an einen Timer (siehe S9.11) |
| Fehlendes/zu kurzes Timeout | Lauf blockiert statt zu scheitern   | jede TB braucht `#…; $display("TIMEOUT"); $finish;` |
| Sentinel `$` vergessen     | Firmware fertig, Sim läuft bis Timeout | am Firmware-Ende `0x24` ins UART-Fenster schreiben |
| Fehler im Modell, nicht im DUT | Prüfling verdächtigt, Werkzeug schuld | Modell gegen zweite Referenz plausibilisieren (S9.10) |

⚠️ Die häufigste Verwechslung: Ein `FAIL` heißt nicht automatisch „Kern kaputt". Der
Fehler kann ebenso in der **Testbench**, im **Modell** oder in der **Firmware**
sitzen. Erst eingrenzen *wo*, dann fixen *was*.

## S9.14 Zusammenfassung

- **Simulieren statt Board**, weil Iteration in **Sekunden** statt Minuten läuft und
  man **jedes Signal** sieht.
- **Icarus Verilog**: `iverilog` compiliert `tb + DUT + Modelle`, `vvp` führt aus.
  Jedes `sim_*.sh` folgt der Pipeline `gcc → objcopy → bin2hex → iverilog → vvp`.
- Die **Testbench** ist der Gegenspieler: Takt/Reset, DUT-Instanz, Speicher mit
  `$readmemh`, Ausgabe per `$write`, Ende per Sentinel `$`/`$finish`, Reißleine per
  Timeout.
- Tests **prüfen sich selbst**: `PASS n/n` aus der Firmware oder `TB-PASS n/n` aus der
  Testbench – das Urteil ist eine Zeile, kein Augenmaß.
- **Differenziell** (gegen PicoRV32) für den Kern, **modell-basiert** (SD, W5500,
  SDRAM) für die Peripherie.
- **Debuggen** heißt: eingrenzen → `$display`/Wellenform instrumentieren → fixen →
  rerun. Zwei reale Fälle (`cmd_arg`, W5500-LISTEN) zeigen die Schleife.
- **Erst Sim grün, dann Bitstream** – nie auf ungetestetem Fundament weiterbauen.

---

*Querverweise:* Die konkreten Meilenstein-Läufe stehen in
[S3 – Den eigenen Kern simulieren](S3-kern-simulieren.md). Die Quelltexte, die hier
getestet werden, erklären die Code-Durchgänge
[K1 (RV32I-Kern)](K1-code-rv32i.md), [K4 (MMU)](K4-code-mmu.md),
[K6 (SDRAM)](K6-code-sdram32.md), [K7 (Peripherie)](K7-code-periph.md),
[K8 (SD/FAT)](K8-code-sd-fat.md) und [K9 (Ethernet)](K9-code-ethernet.md); die
Timing-Hintergründe vertiefen [V1 (Datenpfad)](V1-datenpfad-detail.md),
[V3 (SDRAM-Timing)](V3-sdram-timing.md) und [V7 (SoC-Bus)](V7-soc-bus-detail.md).

*Weiter mit [S4 – Vom Kern zum Bitstream aufs Board](S4-bitstream-board.md).*
