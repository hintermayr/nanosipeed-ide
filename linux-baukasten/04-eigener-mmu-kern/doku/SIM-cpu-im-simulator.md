# SIM – Die CPU im Simulator erstellen, prüfen und verifizieren

Bevor ein einziges Gatter aufs Board kommt, lebt der ganze Prozessor im **Simulator**.
Dort läuft er tausendfach schneller zu reparieren als auf echter Hardware: kein
Bitstream-Bau (Minuten), kein Flashen, kein Blindflug ohne Debugger. Jeder Baustein
des eigenen RISC-V wird hier gebaut und *beweisbar* korrekt gemacht, Meilenstein für
Meilenstein. Dieses Kapitel erklärt **welchen** Simulator wir nehmen, wie man ihn
**installiert**, **bedient** und welchen **Verifikations-Flow** wir fahren.

> Abgrenzung zu den Nachbarkapiteln: **S3** führt die Meilenstein-Simulationen als
> Rezept vor, **S9** vertieft das Debuggen mit Wellenformen. Dieses Kapitel ist das
> Fundament darunter: *was* der Simulator ist und *wie* das Prüfen grundsätzlich
> funktioniert.

---

## SIM.1 Welcher Simulator – und warum

Wir verwenden **Icarus Verilog** (Kurz: `iverilog`), einen quelloffenen,
event-getriebenen Verilog-Simulator. Im Projekt kommt die Fassung aus der
**oss-cad-suite** zum Einsatz:

```
Icarus Verilog version 14.0 (devel)
```

Icarus besteht aus zwei Programmen, die zusammen den Simulationslauf bilden:

| Programm   | Rolle                                                                 |
|------------|-----------------------------------------------------------------------|
| `iverilog` | **Compiler.** Übersetzt die `.v`-Dateien (Kern + Testbench) in ein ausführbares Simulations-Image `*.vvp`. |
| `vvp`      | **Laufzeit.** Führt das `*.vvp`-Image aus, taktet die Schaltung und erzeugt die Ausgaben (UART-Text, Wellenformen). |

Dazu kommt **GTKWave** (ebenfalls in der oss-cad-suite) als grafischer
Wellenform-Betrachter für die `.vcd`-Dateien.

**Warum Icarus und nicht Verilator?**

- Icarus ist ein *Interpreter/Event-Simulator*: er versteht praktisch das ganze
  Verilog-2012 inklusive `initial`-Blöcken, `$readmemh`, `$write`, Verzögerungen
  (`#5`) und `inout`-Tristate-Leitungen (für das SDRAM-`sd_dq`). Genau das brauchen
  unsere Testbenches.
- Verilator ist schneller, kompiliert aber nach C++ und akzeptiert nur
  *synthetisierbares* Verilog mit Einschränkungen – unsere Testbenches mit Delays
  und Tristate liefen damit nicht ohne Umbau. Für einen 100-MHz-Kern mit
  Sekunden-Simulationen ist Icarus schnell genug.
- Beide Werkzeuge sind **Teil derselben oss-cad-suite**, die wir ohnehin für Yosys,
  nextpnr und die RISC-V-Toolchain installiert haben – keine Zusatzinstallation.

Wichtig für den Projekt-Grundsatz „alles eigener Code": der Simulator und **PicoRV32**
(siehe SIM.5) sind reine *Prüfwerkzeuge*. PicoRV32 dient nur als Vergleichs-Orakel in
der Simulation und wird **nie** synthetisiert oder aufs Board gebracht. Auf dem FPGA
läuft ausschließlich der selbst geschriebene Kern.

---

## SIM.2 Installation

Der Simulator wird nicht einzeln installiert, sondern kommt fertig in der
**oss-cad-suite**. Falls noch nicht geschehen (vgl. Kapitel 04 – Toolchain):

```bash
# 1) oss-cad-suite herunterladen (passendes Release für Linux x64)
#    von https://github.com/YosysHQ/oss-cad-suite-build/releases
cd ~
tar xzf oss-cad-suite-linux-x64-*.tgz        # entpackt nach ~/oss-cad-suite

# 2) Werkzeuge in den PATH legen (pro Terminal, oder in ~/.bashrc)
export PATH="$HOME/oss-cad-suite/bin:$PATH"

# 3) Installation prüfen
iverilog -V | head -1        # -> Icarus Verilog version 14.0 ...
vvp -V      | head -1         # -> Icarus Verilog runtime version ...
gtkwave --version | head -1   # -> GTKWave Analyzer ...
```

Alle Projekt-Skripte setzen den Pfad selbst über die Variable `TC`:

```bash
TC="${TC:-$HOME/oss-cad-suite/bin}"          # so steht es in jedem sim_*.sh
```

Liegt die Suite woanders, genügt beim Aufruf `TC=/pfad/zu/bin ./sim_m4.sh`.
Eine klassische System-Installation (`apt install iverilog gtkwave`) funktioniert
ebenfalls, dann ist meist eine ältere Icarus-Version aktiv – die Skripte laufen
trotzdem, nur die Versionszeile unterscheidet sich.

---

## SIM.3 Bedienung – die zwei Grundbefehle

Jede Simulation ist immer dasselbe Zweischritt-Muster:

```bash
# 1) Kompilieren: Testbench + zu prüfende Module -> vvp-Image
iverilog -g2012 -o tb.vvp  tb_mmu.v rv32ima_mmu_core.v

# 2) Ausführen: Image starten, Ausgabe filtern
vvp tb.vvp
```

Die wichtigen Flags:

| Flag             | Bedeutung                                                                 |
|------------------|---------------------------------------------------------------------------|
| `-g2012`         | Verilog-Sprachstandard **SystemVerilog-2012** (wir nutzen `logic`, `always_ff`-Stil, typisierte Parameter). Ohne das Flag meckert Icarus über moderne Syntax. |
| `-o datei.vvp`   | Name des erzeugten Simulations-Images.                                    |
| `-D NAME`        | Setzt ein Preprocessor-Makro, z. B. `-DCORE_MINE`, um in **einer** Testbench zwischen Referenz- und eigenem Kern umzuschalten (siehe SIM.5). |
| mehrere `.v`     | Reihenfolge egal; **alle** instanziierten Module müssen dabei sein, sonst „Unknown module type". |

Die Textausgabe des Kerns kommt über das simulierte UART: schreibt die Firmware ein
Byte auf die TX-Adresse `0x0200_0008`, fängt die Testbench das mit `$write("%c", …)`
ab und gibt es auf der Konsole aus. Deshalb endet fast jeder Lauf mit einem
`grep`-Filter auf das Ergebnis:

```bash
vvp tb.vvp 2>/dev/null | grep -iE "PASS|FAIL"
```

(`2>/dev/null` schluckt die harmlose Icarus-Warnung „Not enough words in the file for
the requested range" – die `firmware.hex` ist meist kürzer als der RAM.)

---

## SIM.4 Der vollständige Flow: von C bis PASS

Ein Simulationslauf fädelt zwei Welten zusammen – die **Software** (Test-Firmware in C
und Assembler) und die **Hardware** (der Verilog-Kern). So sieht der komplette Weg aus,
den jedes `sim_*.sh`-Skript automatisiert:

```mermaid
flowchart TD
    C["test_xxx.c + start_main.S"] -->|riscv-none-elf-gcc -march=rv32ima_zicsr| ELF["xxx.elf"]
    ELF -->|riscv-none-elf-objcopy -O binary| BIN["xxx.bin"]
    BIN -->|bin2hex.py| HEX["firmware.hex"]
    V["Kern .v + Testbench tb_xxx.v"] -->|iverilog -g2012| VVP["tb.vvp"]
    HEX -->|readmemh laedt in RAM| VVP
    VVP -->|vvp| RUN["Simulationslauf: Takt + Reset + Ausfuehrung"]
    RUN -->|UART-Text| OUT["PASS n/n  oder  FAIL"]
    RUN -.optional.-> VCD["welle.vcd  ·  GTKWave"]
```

Schritt für Schritt:

1. **Test-Firmware übersetzen.** Ein kleines C-Programm (`test_priv.c`,
   `test_mmu_exec.c`, …) wird mit der Bare-Metal-Toolchain gebaut:
   ```bash
   riscv-none-elf-gcc -march=rv32ima_zicsr -mabi=ilp32 -Os -ffreestanding \
       -nostdlib -nostartfiles -T link.ld start_main.S test_priv.c -o priv.elf
   ```
   `start_main.S` setzt den Stack und springt nach `main()` – es gibt keine libc.
2. **In rohes Binär wandeln.** `riscv-none-elf-objcopy -O binary priv.elf priv.bin`
   löst die ELF-Hülle ab, übrig bleibt das nackte Maschinenprogramm.
3. **In Hex-Worte wandeln.** `python3 bin2hex.py priv.bin firmware.hex` schreibt je
   32-Bit-Wort eine Zeile – das Format, das Verilogs `$readmemh` lesen kann.
4. **Hardware kompilieren.** `iverilog -g2012 -o tbp.vvp tb_priv.v rv32ima_priv_core.v`
   übersetzt Testbench und Kern in ein Image.
5. **RAM vorladen.** In der Testbench steht `initial $readmemh("firmware.hex", ram);` –
   damit startet die simulierte CPU mit genau dieser Firmware im Speicher.
6. **Laufen lassen.** `vvp tbp.vvp` erzeugt den Takt (`always #5 clk = ~clk;`), hält
   Reset ein paar Takte (`repeat(20) @(posedge clk); resetn = 1;`) und lässt den Kern
   die Firmware abarbeiten.
7. **Urteil ablesen.** Die Firmware prüft sich selbst und druckt `PASS n/n` (oder
   `FAIL …`) über das UART. Das `grep` im Skript macht daraus eine klare
   Erfolgsmeldung.

Das Schöne: Punkt 1–3 sind exakt derselbe Firmware-Bau wie fürs echte Board (Kapitel
15/CP4). Nur die „Hardware" ist in der Simulation Verilog statt FPGA. Was im Simulator
grün ist, verhält sich auf dem Board bis auf Takt/Timing identisch.

---

## SIM.5 Wie der Kern entsteht: Meilenstein für Meilenstein

Der Prozessor wird nicht in einem Stück geschrieben, sondern in **Ausbaustufen** (M1–M9).
Jede Stufe ist eine eigene Verilog-Datei mit eigener Testbench. Erst wenn eine Stufe
grün ist, wird die nächste draufgesetzt:

| Stufe | Kern-Datei               | Was neu dazukommt                     | Beweis           |
|-------|--------------------------|---------------------------------------|------------------|
| M1    | `rv32i_core.v`           | Basis-Befehlssatz RV32I               | diff gg. PicoRV32 |
| M2    | `rv32im_core.v`          | M-Erweiterung (Mul/Div)               | diff gg. PicoRV32 |
| M3    | (A-Erweiterung)          | Atomics, LR/SC                        | PASS 10/10       |
| M4    | `rv32ima_priv_core.v`    | CSRs, Traps, Privilegstufen           | PASS 13/13       |
| M5    | `rv32ima_mmu_core.v`     | Sv32-MMU (virtueller Speicher)        | PASS 5/5         |
| M6    | + `clint.v` `plic.v`     | Timer-/Software-/Ext-Interrupts       | PASS 3/3         |
| M7    | `sdram32.v`              | SDRAM-Controller                      | PASS 26/26       |
| M8    | Mini-SBI                 | M→S-Übergang, Supervisor-Timer        | PASS             |
| M9    | `soc_*_top.v`            | integrierter SoC (Kern+Speicher+I/O)  | PASS 11/11       |

Diese Trennung ist der Grund, warum ein Fehler fast immer schnell gefunden ist: bricht
`sim_m5` ab, während `sim_m4` grün bleibt, steckt der Bug zwingend in der MMU-Logik,
die zwischen M4 und M5 dazukam – nicht irgendwo in 4000 Zeilen.

---

## SIM.6 Drei Verifikations-Strategien

Wie überzeugt man sich, dass ein Kern *wirklich* korrekt rechnet? Wir fahren drei
sich ergänzende Verfahren:

### (a) Differenziell gegen eine Golden-Referenz

Für die untersten Stufen (M1, M2) gibt es noch keine Selbstprüfung – woher sollte das
Programm „wissen", was richtig ist? Stattdessen lassen wir dieselbe Firmware auf
**zwei** Kernen laufen: unserem und dem erprobten **PicoRV32** als Referenz-Orakel. Die
UART-Ausgaben müssen *zeichengenau identisch* sein:

```bash
# Referenz:
iverilog -g2012 -o tb_pico.vvp tb_md.v ../../src/cores/picorv32.v
vvp tb_pico.vvp 2>/dev/null > ref.txt
# eigener Kern (dieselbe Testbench, per -D umgeschaltet):
iverilog -g2012 -DCORE_MINE -o tb_mine.vvp tb_md.v rv32im_core.v
vvp tb_mine.vvp 2>/dev/null > mine.txt
# Urteil:
diff -q ref.txt mine.txt && echo "IDENTISCH -> M2 bestanden"
```

Die Testfirmware (`test_muldiv.c`) ist so geschrieben, dass sie **jede**
M-Instruktion mit Grenzfällen (Division durch Null, Überlauf, Vorzeichen) reizt. Zwei
unabhängig gebaute Kerne, die auf Byte-Ebene dasselbe tun, sind mit sehr hoher
Sicherheit beide korrekt. PicoRV32 bleibt dabei reines Simulationswerkzeug.

### (b) Selbstprüfende Firmware (`PASS n/n`)

Ab M3 trägt die Test-Firmware das richtige Ergebnis selbst in sich. `test_priv.c` etwa
löst gezielt ECALL, EBREAK und illegale Befehle aus und prüft anschließend, ob
`mcause`, `mepc`, `mtval` exakt die erwarteten Werte haben, ob `mret` korrekt
zurückkehrt und ob die Trap-Delegation U→S→M stimmt. Jeder bestandene Teiltest zählt
einen Zähler hoch; am Ende wird `PASS 13/13` gedruckt – eine einzige abweichende Zahl
verrät sofort, *welcher* der 13 Fälle kippte.

### (c) Gezielte Pfad-Tests für reale Software

Manche Fehler treten nur auf dem exakten Pfad auf, den „echte" Software geht.
`sim_mmu_exec.sh` prüft deshalb nicht die MMU allgemein, sondern **genau** die zwei
Dinge, die der Linux-Kernel beim Boot tut und die die allgemeinen Tests nicht
abdecken: einen Instruction-Fetch über den 2-Ebenen-4-KB-Seitenlauf an einer hohen
virtuellen Adresse (`0xC0000000`) und das Zurückschreiben der A/D-Bits in PTEs, die
ohne diese Bits angelegt wurden. Erwartet: `PASS 6/6`. Genauso prüft `sim_mmu_amo`
Atomics unter Paging und `sim_mmu_irq`, dass der M-Timer auch im S-Mode unter aktiver
MMU feuert.

---

## SIM.7 Wellenformen ansehen (GTKWave)

Druckt eine Simulation kein sauberes `PASS`, zeigt die **Textausgabe** das *Was*, aber
nicht das *Warum*. Dafür gibt es Wellenformen: jede Leitung über die Zeit, Takt für
Takt. Dazu zwei Zeilen in die Testbench einfügen:

```verilog
initial begin
    $dumpfile("welle.vcd");       // Zieldatei
    $dumpvars(0, tb_mmu);         // 0 = komplette Hierarchie ab diesem Modul
end
```

Dann wie gewohnt simulieren und die `.vcd` öffnen:

```bash
iverilog -g2012 -o tb.vvp tb_mmu.v rv32ima_mmu_core.v
vvp tb.vvp
gtkwave welle.vcd &
```

In GTKWave zieht man die interessanten Signale (`state`, `mem_addr`, `pc`, `mem_valid`,
`mem_ready`) in die Anzeige. Typische Fragen, die man so in Sekunden beantwortet:
hängt die FSM in einem `state`? Kommt `mem_ready` nach einem `mem_valid` nicht? Läuft
der Seitenlauf-Walk auf die falsche PTE-Adresse? **S9** macht genau das ausführlich an
Beispielen durch.

> Die Projekt-Testbenches dumpen standardmäßig *kein* VCD (spart Platz und Zeit). Die
> zwei Zeilen fügt man nur bei Bedarf temporär ein.

---

## SIM.8 Alle Simulations-Skripte auf einen Blick

Jedes Skript ist selbstständig: Firmware bauen → `iverilog` → `vvp` → Urteil.

| Skript               | Prüft                                            | Erwartung             |
|----------------------|--------------------------------------------------|-----------------------|
| `sim_m2.sh`          | RV32IM (Mul/Div)                                 | IDENTISCH zu PicoRV32 |
| `sim_m3.sh`          | + Atomics (A)                                    | PASS 10/10            |
| `sim_m4.sh`          | CSRs / Traps / Privilegstufen                    | PASS 13/13            |
| `sim_m5.sh`          | Sv32-MMU                                          | PASS 5/5              |
| `sim_m6.sh`          | CLINT / PLIC (Interrupts)                        | PASS 3/3              |
| `sim_m7.sh`          | SDRAM-Controller                                 | PASS 26/26            |
| `sim_m8.sh`          | Mini-SBI (M→S + Timer)                            | PASS                  |
| `sim_m9.sh`          | integrierter SoC-Top                             | PASS 11/11            |
| `sim_m9b2.sh`        | 32-Bit-SDRAM im SoC                              | PASS 11/11            |
| `sim_m9b4.sh`        | SBI + S-Mode unter MMU                           | PASS 3/3              |
| `sim_sbi_linux.sh`   | Linux-taugliche SBI-Schnittstelle                | PASS 9/9              |
| `sim_mmu_exec.sh`    | MMU auf Linux-Fetch-Pfad + A/D-Bits              | PASS 6/6              |
| `sim_sd.sh`          | SD-Karte (SPI-Blocklesen)                        | PASS 2/2              |
| `sim_fat.sh`         | FAT32-Lesen                                       | PASS                  |
| `sim_can.sh`         | CANopen-Slave                                     | PASS 5/5              |
| `sim_periph.sh`      | PWM / SPI / I2C / I2S                             | PASS 4/4 + TB 3/3     |
| `sim_dualcore.sh`    | Dual-Core-SMP (2 Kerne, Arbiter, Atomics, IPI, Timer) | PASS 4/4          |
| `sim_crypto.sh`      | SHA-256-Kryptoeinheit (NIST-Vektoren)            | PASS 3/3              |

Die letzten beiden gehören zu den Erweiterungen aus den Kapiteln
[MC](MC-multicore-variante.md) (Dual-Core, Variante 2) und
[CR](CR-kryptoeinheit-sha256.md) (SHA-256-Beschleuniger für SSH).

Ein einzeiliger „alles grün?"-Lauf:

```bash
for s in sim_m2 sim_m3 sim_m4 sim_m5 sim_m6 sim_m7 sim_m9 sim_m9b2 sim_m9b4 \
         sim_sbi_linux sim_mmu_exec sim_sd sim_can sim_periph; do
    printf "%-16s " "$s"; ./$s.sh 2>/dev/null | grep -iE "PASS|IDENTISCH|FAIL" | tail -1
done
```

### SIM.8.1 Kernel-Stabilität: die kombinierten Linux-Pfade

Für die Frage „ist der Kern stabil genug für Linux?" zählt nicht ein Einzeltest, sondern
die **Kombination** der Pfade, die der Kernel im Betrieb gleichzeitig nutzt. Diese
Regression bündelt genau sie – und ist vollständig grün:

| Pfad | Prüft (kernel-relevant) | Ergebnis |
|---|---|---|
| M4 – CSR/Trap/Priv | Ausnahmen, Delegation, M/S/U-Wechsel | PASS 13/13 |
| M5 – Sv32-MMU | virtuelle Adressierung | PASS 5/5 |
| M6 – CLINT/PLIC | Timer-/Software-/Ext-Interrupts | PASS 3/3 |
| MMU Linux-Fetch + A/D | Fetch über hohen VA-Walk, A/D-Rückschreiben | PASS 6/6 |
| SBI (Linux-tauglich) | M→S-Schnittstelle, Supervisor-Timer | PASS 8/8 |
| **Atomics unter Paging** | AMO + LR/SC an übersetzter Seite | PASS 8/8 |
| **Timer-IRQ im S-Mode + Paging** | M-Timer feuert bei aktiver MMU | PASS 4/4 |
| **SDRAM-Dauerlast** | kein Refresh-vs-Zugriff-Deadlock | PASS (errs=0) |

Das Fazit daraus: Die CPU ist auf allen kernel-kritischen Pfaden **beweisbar stabil** –
Logik, Atomics, Paging, Interrupts und SDRAM-Dauerlast. Wenn der Linux-Kernel am echten
Board dennoch früh hängt, liegt die Ursache nach dieser Evidenz **nicht** im Kern,
sondern im physikalischen Bereich (Takt/PLL/Timing, siehe SIM.9 und S9).

---

## SIM.9 Was die Simulation *nicht* abdeckt

Der Simulator rechnet die Logik perfekt – aber er kennt keine Physik. Drei Klassen von
Problemen tauchen erst auf dem Board auf und brauchen die Methoden aus S9/S11:

- **Takt & PLL.** Der simulierte Takt ist ideal. Ein rPLL, der sich bei einer
  SRAM-Rekonfiguration nicht sauber einrastet, kann nur am echten FPGA auffallen.
- **Timing / Place-and-Route.** Ob ein Pfad die 27/100 MHz physikalisch schafft,
  entscheidet erst nextpnr – die Sim läuft bei jeder Frequenz „korrekt".
- **Analoge Peripherie.** SD-Karten-Toleranzen, SDRAM-Refresh unter Dauerlast,
  UART-Bridge-Verhalten – hier hilft nur Messen am Gerät.

Deshalb gilt die Faustregel: **Was im Simulator fehlschlägt, wird im Simulator
repariert** (billig, mit Wellenform). **Was im Simulator grün ist, aber am Board
hängt, ist fast immer ein Takt-, Timing- oder Analog-Problem** – und wird am Board mit
Heartbeat-Firmware und PC-Sampler eingekreist (siehe S9).
