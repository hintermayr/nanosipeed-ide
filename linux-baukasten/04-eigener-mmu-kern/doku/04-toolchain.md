# Kapitel 4 – Die Open-Source-FPGA-Toolchain

Verilog allein tut nichts. Es braucht Werkzeuge, die daraus (a) eine Simulation
und (b) einen Bitstream fürs echte FPGA machen, sowie Werkzeuge, die unsere
C-Firmware in Maschinencode für den RISC-V übersetzen. Dieses Kapitel stellt die
komplette Werkzeugkette vor – alles **offen und kostenlos**.

## 4.1 Überblick: zwei Welten

```
   HARDWARE-Welt (Verilog → FPGA)        SOFTWARE-Welt (C → RISC-V)
   ────────────────────────────          ─────────────────────────
   iverilog + vvp   (Simulation)         riscv-none-elf-gcc (Firmware,
   yosys            (Synthese)                              bare-metal)
   nextpnr-himbaechel (Place&Route)      riscv64-linux-gnu-gcc (Kernel)
   gowin_pack/apicula (Bitstream)        objcopy, bin2hex (Formate)
   openFPGALoader   (Flashen)
```

Die Hardware-Werkzeuge stecken gebündelt in der **oss-cad-suite** (von YosysHQ).
Ein Entpacken, `PATH` setzen, fertig:
```bash
export PATH="$HOME/oss-cad-suite/bin:$PATH"
```

## 4.2 Simulation: iverilog + vvp

**Icarus Verilog** (`iverilog`) übersetzt Verilog in ein Simulationsprogramm,
`vvp` führt es aus. Damit rechnen wir unsere Hardware **Takt für Takt in Software**
nach – ganz ohne FPGA.

🔧 **Praxis – eine Simulation starten:**
```bash
iverilog -g2012 -o test.vvp tb_m8.v rv32ima_mmu_core.v clint.v
vvp test.vvp
```
`-g2012` wählt den Verilog-2012-Standard. Es werden die Testbench (`tb_m8.v`) und
alle Module, die sie braucht, angegeben.

💡 **Hintergrund – warum Simulation unverzichtbar ist.** Ein Fehler auf dem Board
ist kaum sichtbar: Man sieht nur, dass „es nicht geht". In der Simulation dagegen
kann man **jedes Signal zu jedem Zeitpunkt** beobachten, mit `$display` Werte
ausdrucken, und – entscheidend – in Sekunden einen neuen Versuch starten. Praktisch
das gesamte Projekt wurde in Simulation entwickelt und erst danach aufs Board
gebracht.

## 4.3 Selbstprüfende Tests: das „PASS n/n"-Prinzip

Ein Baustein ist erst fertig, wenn ein **selbstprüfendes Testprogramm** ihn
bestätigt. Das Muster: Ein kleines C- oder Verilog-Programm führt viele Fälle aus,
vergleicht jedes Ergebnis mit dem Erwarteten und zählt Treffer:

```c
#define CHK(c) do{ total++; if(c) pass++; else ps(" FAIL#"), pd(total); }while(0)
...
CHK(ergebnis == erwartet);
...
ps("PASS "); pd(pass); pc('/'); pd(total);   // z. B. "PASS 10/10"
```

Steht am Ende „PASS 10/10", sind alle zehn Prüfungen bestanden. Steht „PASS 9/10"
mit „FAIL#7", weiß man sofort, *welcher* Fall klemmt. Jedes Baustein-Kapitel in
Teil II nennt solche Zahlen – sie sind der Beweis, dass der Baustein stimmt.

Zwei Prüfstrategien tauchen immer wieder auf:
- **Differenziell:** Unser Kern und ein *Referenzprozessor* (PicoRV32) führen
  dasselbe Programm aus; die Ausgaben müssen Byte für Byte gleich sein. (M1, M2)
- **Selbstprüfend:** Das Testprogramm kennt die erwarteten Werte selbst und prüft
  sie. (M3–M9)

## 4.4 Synthese: yosys

**Yosys** übersetzt Verilog in eine **Netzliste** aus den konkreten FPGA-Zellen
(LUT4, DFF, BSRAM, DSP). Der für Gowin passende Befehl heißt `synth_gowin`:
```bash
yosys -p "read_verilog -sv *.v; synth_gowin -top soc_sdram_board -json out.json"
```
Yosys gibt am Ende eine **Zellstatistik** aus (wie viele LUT4, DFF, BSRAM, DSP das
Design braucht). Dort sieht man z. B. unseren Multiplizierer als `MULT36X36` und
die 32 Tristate-Treiber `IOBUF` für den SDRAM-Datenbus.

## 4.5 Place & Route: nextpnr-himbaechel

**nextpnr** platziert jede Zelle und verlegt die Verbindungen. Die Gowin-Variante
heißt **nextpnr-himbaechel** (Himbächel ist das Backend für Gowin). Sie braucht:
- das Device (`--device GW2AR-LV18QN88C8/I7`),
- die Familie (`--vopt family=GW2A-18C`),
- die **Constraints-Datei** (`--vopt cst=...`) mit der Pin-Zuordnung.

```bash
nextpnr-himbaechel --json out.json --write pnr.json \
    --device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C --vopt cst=board.cst
```
Hier entstehen die **Auslastungszahlen** und die **fmax**. nextpnr sagt z. B.:
`LUT4: 5986/20736 (28%)`, `BSRAM: 8/46`, `Max frequency 38 MHz`.

⚠️ **Falle (real).** Für das eingebettete SDRAM darf man `--vopt ioreg_in_iob`
**nicht** verwenden – ein bekannter Fehler führt sonst dazu, dass alle
SDRAM-Lesezugriffe 0 zurückgeben.

## 4.6 Constraints: die Pin-Zuordnung (.cst)

Die Constraints-Datei verbindet die Verilog-Portnamen mit physischen Pins:
```
IO_LOC "clk27" 4;                        // Takt-Eingang an Pin 4
IO_PORT "clk27" IO_TYPE=LVCMOS33;
IO_LOC "uart_tx_pin" 69;                 // UART-Sendepin
IO_LOC "led[0]" 15;                      // erste LED
```
⚠️ **Parser-Falle:** Jede Zeile **braucht** ein Semikolon am Ende, sonst wird sie
stillschweigend ignoriert. Das SDRAM braucht hier übrigens **keine** Zeilen – seine
Pins sind „magisch" (siehe [Kapitel 2](02-fpga-grundlagen.md) und [13](13-sdram.md)).

## 4.7 Bitstream: gowin_pack (apicula)

**gowin_pack** (aus dem **apicula**-Projekt) packt das Place&Route-Ergebnis in die
Bitstream-Datei `.fs`:
```bash
gowin_pack -d GW2A-18C -o design.fs pnr.json
```
⚠️ **Falle (real).** gowin_pack prüft die PLL-Parameter: Der interne VCO muss
zwischen **500 und 1250 MHz** liegen. Bei falschem Teiler bricht es ab. Details in
[Kapitel 13/14](13-sdram.md).

## 4.8 Flashen: openFPGALoader

**openFPGALoader** lädt den Bitstream ins FPGA:
```bash
openFPGALoader -b tangnano20k design.fs       # ins SRAM (flüchtig, schnell)
openFPGALoader -b tangnano20k -f design.fs    # ins SPI-Flash (dauerhaft)
```
- **SRAM:** nach dem Ausschalten weg – ideal zum Ausprobieren.
- **SPI-Flash:** bleibt erhalten – der Chip „ist" dann dieser Prozessor, auch nach
  dem Neustart.

## 4.9 Der komplette Hardware-Flow in einem Bild

```mermaid
graph TD
  V["*.v Verilog"] --> Y[yosys synth_gowin]
  C[".cst Constraints"] --> N
  Y --> J["out.json Netzliste"]
  J --> N[nextpnr-himbaechel]
  N --> P["pnr.json platziert"]
  P --> G[gowin_pack]
  G --> FS[".fs Bitstream"]
  FS --> L[openFPGALoader]
  L --> HW[FPGA läuft]
```

## 4.10 Die Software-Seite: RISC-V-Compiler

Unser Prozessor führt am Ende *Programme* aus – und die müssen in RISC-V-
Maschinencode übersetzt werden. Dafür brauchen wir zwei Compiler:

### Bare-Metal: `riscv-none-elf-gcc`
Für **Firmware ohne Betriebssystem** (die SBI, Testprogramme). Typischer Aufruf:
```bash
riscv-none-elf-gcc -march=rv32ima_zicsr -mabi=ilp32 -O1 \
    -ffreestanding -nostdlib -nostartfiles \
    -Wl,-T,link.ld start.S firmware.c -o firmware.elf
```
- `-march=rv32ima_zicsr` – unser Befehlssatz (ohne „c"!).
- `-mabi=ilp32` – 32-Bit-Aufrufkonvention.
- `-ffreestanding -nostdlib` – keine Standardbibliothek, kein Betriebssystem.
- `-Wl,-T,link.ld` – ein **Linker-Skript**, das sagt, *wohin* im Speicher Code und
  Daten kommen (siehe [Kapitel 15](15-bare-metal.md)).

### Linux-gerichtet: `riscv64-linux-gnu-gcc`
Für den **Linux-Kernel**. Warum ein anderer? Die bare-metal-Toolchain kann eine
bestimmte Kernel-Komponente (die „vDSO") nicht bauen. Der Linux-Compiler kann es.
Er kompiliert ebenfalls rv32. (Installation: `sudo apt install gcc-riscv64-linux-gnu`.)
Mehr in [Kapitel 19](19-kernel-bauen.md).

### Formate: ELF → bin → hex
Der Compiler erzeugt eine **ELF**-Datei. Für die Simulation/BRAM brauchen wir
daraus ein rohes Speicherabbild:
```bash
riscv-none-elf-objcopy -O binary firmware.elf firmware.bin   # ELF → rohe Bytes
python3 bin2hex.py firmware.bin firmware.hex                  # Bytes → Hex-Worte
```
Die `.hex`-Datei liest die Simulation (oder das synthetisierte BRAM) mit
`$readmemh("firmware.hex", ram)` ein – so landet unser Programm im Speicher.

## 4.11 Zusammenfassung

- **Zwei Welten:** FPGA-Werkzeuge (Verilog → Bitstream) und RISC-V-Compiler
  (C → Maschinencode).
- **Simulation** (`iverilog`/`vvp`) + **selbstprüfende Tests** („PASS n/n") sind
  das Rückgrat der Entwicklung.
- Der Hardware-Flow: **yosys** (Synthese) → **nextpnr-himbaechel** (Place&Route,
  liefert Auslastung + fmax) → **gowin_pack** (Bitstream) → **openFPGALoader**
  (Flashen).
- **Constraints** (`.cst`) ordnen Ports den Pins zu – mit Semikolon-Pflicht, und
  das SDRAM braucht keine.
- Firmware baut `riscv-none-elf-gcc` (bare-metal), den Kernel `riscv64-linux-gnu-gcc`.
- Mehrere **Fallen** (ioreg_in_iob, PLL-VCO, Semikolon) haben wir real getroffen.

Jetzt haben wir das Werkzeug. Bevor wir den Prozessor bauen, müssen wir verstehen,
*was* ein Prozessor eigentlich ist – das klärt das nächste Kapitel.

---

*Weiter mit [Kapitel 5 – Wie ein Prozessor funktioniert](05-prozessor-grundlagen.md).*
