# S3 – Den eigenen Kern simulieren (M1–M9 nachstellen)

Jetzt bauen wir den **eigenen RISC-V** nach – nicht als fertige Variante, sondern
Meilenstein für Meilenstein, mit den Simulationen aus Teil II. So überzeugst du dich
selbst, dass jeder Baustein stimmt, bevor etwas aufs Board kommt.

## S3.1 Vorbereitung

Alle Quellen liegen im Projekt unter
`linux-baukasten/04-eigener-mmu-kern/`. Dorthin wechseln und den `PATH` setzen:
```bash
cd linux-baukasten/04-eigener-mmu-kern
export PATH="$HOME/oss-cad-suite/bin:$PATH"
```

## S3.2 Die Meilenstein-Simulationen der Reihe nach

Jedes Skript baut eine kleine Test-Firmware, startet die Simulation und druckt
`PASS n/n`. Führe sie in dieser Reihenfolge aus:

```bash
./sim_m2.sh        # RV32IM  (Mul/Div)       – differenziell gegen PicoRV32
./sim_m3.sh        # + Atomics (A)           → PASS 10/10
./sim_m4.sh        # + CSRs/Traps/Privileg   → PASS 13/13
./sim_m5.sh        # + Sv32-MMU              → PASS 5/5
./sim_m6.sh        # + CLINT/PLIC            → PASS 3/3
./sim_m7.sh        # 16-Bit-SDRAM-Controller → PASS 26/26
./sim_m8.sh        # Mini-SBI (M→S + Timer)
./sim_m9.sh        # integrierter SoC-Top    → PASS 11/11
./sim_m9b2.sh      # 32-Bit-SDRAM im SoC     → PASS 11/11
./sim_m9b4.sh      # SBI + S-Mode unter MMU  → PASS 3/3
./sim_sbi_linux.sh # Linux-taugliche SBI     → PASS 8/8
```
Zusätzlich die Erweiterungen:
```bash
./sim_can.sh       # CANopen-Slave           → PASS 5/5
./sim_periph.sh    # PWM/SPI/I2C/I2S          → PASS 4/4 + TB 3/3
```

Sind alle grün, ist der Kern funktional korrekt – **bevor** ein einziger
Bitstream gebaut wurde.

## S3.3 Was ein Simulationslauf macht

```mermaid
graph LR
  C["test_*.c<br/>Prüfprogramm"] -->|riscv-none-elf-gcc| H["firmware.hex"]
  V["rv32ima_*_core.v<br/>+ tb_*.v"] -->|iverilog| S["Sim-Programm"]
  H --> S
  S -->|vvp| O["UART-Ausgabe:<br/>PASS n/n"]
```

Das Prüfprogramm läuft **auf dem simulierten Kern** und vergleicht jedes Ergebnis
mit dem Erwarteten. „PASS 10/10" heißt: zehn Prüfungen, alle bestanden. „FAIL#7"
zeigt sofort, welcher Fall klemmt.

## S3.4 In die Tiefe schauen: Wellenformen

Willst du *sehen*, was im Kern passiert, erzeuge eine Wellenform-Datei. Viele
Testbenches können mit `$dumpfile`/`$dumpvars` ein VCD schreiben; öffne es mit
`gtkwave` (in der oss-cad-suite) oder im Simulator-Tab der IDE. So verfolgst du den
Programmzähler, den Bus und jedes Register **Takt für Takt** – genau wie in den
Traces aus [Vertiefung V1](V1-datenpfad-detail.md).

## S3.5 Einen Fehler selbst finden (Beispielmethodik)

Angenommen, `sim_m3.sh` meldet „FAIL#5". Vorgehen:
1. Im Testprogramm (`test_atomic.c`) nachsehen, was Prüfung 5 testet (z. B.
   `amoor`).
2. In der Simulation die beteiligten Signale ausgeben (`$display`) oder als
   Wellenform ansehen.
3. Den Fehler im Kern (`rv32ima_core.v`) lokalisieren (z. B. falsche Verknüpfung in
   `amo_compute`).
4. Korrigieren, erneut simulieren, bis „PASS".

Diese **testgetriebene** Arbeitsweise ist der rote Faden des ganzen Projekts.

## S3.6 In der IDE statt auf der Kommandozeile

Dasselbe geht in der IDE: SoC = „eigener RISC-V", Firmware = das jeweilige
Testprogramm, dann **▶ Simulieren**. Die IDE zeigt die UART-Ausgabe (das „PASS
n/n") und die Wellenformen im Simulator-Tab. Die Skripte zeigen nur, *was* die IDE
dabei aufruft.

## S3.7 Zusammenfassung

- Der eigene Kern wird **Meilenstein für Meilenstein** simuliert (`sim_m2` …
  `sim_sbi_linux`, plus `sim_can`/`sim_periph`).
- Jeder Lauf druckt **PASS n/n** – der Beweis, dass der Baustein stimmt.
- Ein Lauf = Prüfprogramm (C) auf dem simulierten Kern, verglichen mit den
  Erwartungen.
- **Wellenformen** (VCD + gtkwave / IDE) zeigen alles Takt für Takt.
- **Erst simulieren, dann bauen** – nie auf ungetestetem Fundament weiter.

---

*Weiter mit [S4 – Vom Kern zum Bitstream aufs Board](S4-bitstream-board.md).*
