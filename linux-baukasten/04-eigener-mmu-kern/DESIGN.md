# Variante C – Eigener Linux-fähiger RISC-V-Kern (Fahrplan)

Ziel: einen **komplett selbst geschriebenen** RV32-Kern bauen, der Linux booten
kann – also mit **M-Extension** (Mul/Div), **A-Extension** (Atomics),
**Privileg-Ebenen M/S/U**, **CSRs + Trap-Handling** und **Sv32-MMU** (inkl.
Page-Table-Walker) – plus einen **SDRAM-Controller** für die 8 MB des Boards.

> **Ehrliche Einordnung:** Das ist das mit Abstand größte Stück im Baukasten –
> realistisch **Wochen bis Monate**. Es bleibt bei „nur eigener Code", ist aber
> entsprechend aufwändig und riskant. Das beiliegende `rv32ima_skeleton.v` ist
> ein **Start-Skelett** (Registerfile + Dekodier-Gerüst) und **bootet nichts**.
> Wer schnell echtes Linux sehen will, nimmt Variante A (VexRiscv/LiteX); wer
> sofort Eigencode laufen lassen will, Variante D (Mini-Kernel).

## Was Linux vom Kern verlangt (RISC-V Privileged Spec)

1. **Basis RV32I** – sauber, in Sim gegen `riscv-tests` grün.
2. **M** (mul/div/rem) und **A** (lr/sc, amo*) – Linux/glibc setzen beides voraus
   (RV32IMA ist das praktische Minimum; siehe Device-Tree `riscv,isa="rv32ima"`).
3. **Privileg-Ebenen** M, S, U + die CSRs: `mstatus, mie, mip, mtvec, mepc,
   mcause, mtval, mscratch, satp, stvec, sepc, scause, sstatus, sie, sip, …`.
4. **Trap-/Interrupt-Logik**: Exceptions (illegal, page fault, ecall, misaligned),
   `mret/sret`, Delegation (`medeleg/mideleg`) an S-Mode.
5. **Sv32-MMU**: 2-stufige Page Tables, **Page-Table-Walker** in Hardware, TLB,
   `satp` (Modus+ASID+PPN), Zugriffs-/Dirty-Bits, SFENCE.VMA.
6. **Zähler**: `cycle`, `time`, `instret` (mind. lesbar).

## SoC-Drumherum (ebenfalls nötig)

- **CLINT**: `mtime`/`mtimecmp` (Timer-IRQ), Software-IRQ – für den Scheduler-Tick.
- **PLIC**: externe Interrupts (UART etc.).
- **SDRAM-Controller** für die 8 MB: der kritische, eigene Hardware-Block, damit
  Linux überhaupt genug RAM hat. Init-Sequenz, Refresh, Bank/Row/Col-Timing.
- **UART** (schon vorhanden in der IDE) als Konsole.
- **Boot**: OpenSBI (oder BBL) als M-Mode-Firmware, die nach S-Mode-Linux springt.

## Milestone-Plan (jeweils per Testbench verifizieren – wie bei `sha256.v`)

| M | Inhalt | Verifikation |
|---|--------|--------------|
| **M1 ✅** | **RV32I, Mehrzyklen-Kern — FERTIG (`rv32i_core.v`)** | **differenziell vs. PicoRV32: Mini-Kernel läuft identisch (`tb_rv32i.v`)** |
| **M2 ✅** | **+ M-Extension (mul/div/rem) — FERTIG (`rv32im_core.v`)** | **differenziell vs. PicoRV32(mul/div): alle 8 M-Befehle × 8 Operanden identisch, inkl. Div-durch-0 & INT_MIN/-1** |
| **M3 ✅** | **+ A-Extension (lr/sc, amo) — FERTIG (`rv32ima_core.v`)** | **selbstprüfende Atomic-TB: 10/10 (swap/add/xor/and/or/min/max/minu/maxu + lr/sc), `sim_m3.sh`** |
| **M4 ✅** | **CSRs, Traps, M/S/U, mret/sret, Delegation — FERTIG (`rv32ima_priv_core.v`)** | **selbstprüfend 13/13: CSR-Semantik, ECALL(11/9/8)/EBREAK(3)/illegal(2)+mtval, mret, M→U, Deleg U→S & S→M, `sim_m4.sh`** |
| **M5 ✅** | **Sv32-MMU + PTW + A/D + SFENCE.VMA — FERTIG (`rv32ima_mmu_core.v`)** | **selbstprüfend 5/5: 4-KB-Übersetzung, 4-MB-Megapage, Store-/Load-Page-Fault (Ursache+stval), `sim_m5.sh`** (ohne TLB: Walk je Zugriff) |
| **M6 ✅** | **CLINT + PLIC — FERTIG (`clint.v`, `plic.v`)** | **selbstprüfend 3/3: Timer- (0x80000007), Software- (…003) und externer PLIC-IRQ (…00b) mit Claim/Complete, `sim_m6.sh`** |
| **M7 ✅** | **SDR-SDRAM-Controller — FERTIG (`sdram.v`)** | **funktional gegen Modell (`sdram_model.v`): PASS 26/26 Schreib/Lese über Bänke/Zeilen/Spalten + Auto-Refresh, `sim_m7.sh`** (Geometrie/Timing für echtes GW2AR-Die noch anzupassen) |
| **M8 ✅** | **M-Mode-Runtime (Mini-SBI) + SBI-Schnittstelle — FERTIG (`test_m8.c`)** | **in Sim: SBI-Konsole + set_timer, M→S-Sprung, Maschinen→Supervisor-Timer-Weiterleitung, `sim_m8.sh`** (echtes OpenSBI = Austauschbaustein für M9) |
| **M9a ✅** | **Integrierter, synthetisierbarer SoC-Top — FERTIG (`soc_linux_top.v`)**: CPU + Boot-BRAM + UART + CLINT + PLIC + SDRAM + 32↔16-Brücke | **End-zu-End in Sim 11/11 (`sim_m9.sh`): UART-Konsole über echten TX-Pin, SDRAM-Vollwort + Byte-RMW über die Brücke, CLINT-Timer-IRQ; Yosys `synth_gowin` fehlerfrei, Logik ~5,6k LUT4 (passt in GW2AR-18)** |
| **M9b.1 ✅** | **Flashbarer Bitstream des eigenen Kerns — FERTIG (`soc_core_board.v` + `build_board.sh`)**: CPU + BRAM + UART + CLINT + PLIC + GPIO/LEDs auf dem Tang Nano 20K (ohne externen SDRAM) | **voller Flow yosys→nextpnr→gowin_pack → `soc_core_board.fs`; passt: LUT4 5758/20736 (27 %), BSRAM 8/46, fmax 36,5 MHz > 27 MHz. Fabric in Sim verifiziert (`tb_board.v`): Banner + UART-RX-Echo** |
| **M9b.2 ✅** | **Nativer 32-Bit-SDRAM-Controller für den echten GW2AR-Die — FERTIG (`sdram32.v`)**: 2M×32, byte-genau über DQM (Brücke/RMW entfallen) | **selbstprüfend 25/25 gegen `sdram32_model.v` (`sim_sdram32` via `tb_sdram32.v`): Vollwort über Bänke/Zeilen/Spalten, DQM-Byte-Masken, Refresh-Überleben. SoC-Integration `soc_linux_top32.v` End-zu-End 11/11 (`sim_m9b2.sh`). Synthese fehlerfrei: 32 IOBUF (sd_dq), ~5,5k LUT4** |
| **M9b.3 ✅** | **Board-Bitstream mit eigenem Kern + eigenem 32-Bit-SDRAM am GW2AR-Die — FERTIG (`soc_sdram_board.v`)**: rPLL (27 MHz + 180°-SDRAM-Takt) + magische SDRAM-Ports | **voller Flow → `riscv_sdram_board.fs`; LUT4 5986/20736 (28 %), BSRAM 8/46, rPLL 1/2, fmax 38,0 MHz > 27 MHz. ✅ AM BOARD VALIDIERT: UART meldet „SDRAM OK: alle Muster korrekt zurueckgelesen" (CL=2 + 180°-Phase stimmen auf Anhieb)** |
| **M9b.4a ✅** | **Bootfähige Runtime: SBI + S-Mode unter Sv32-MMU — FERTIG (`test_m9b4.c`)**: M-Mode-SBI (putchar/getchar/set_timer/shutdown) → mret nach S-Mode (a0=hartid, a1=dtb), S-Mode mit aktiver MMU, I/O nur über SBI, delegierter Supervisor-Timer | **in Sim 3/3 (`sim_m9b4.sh`): M→S-Boot, MMU-Übersetzung VA 0x40000000→PA, SBI-Konsole, SBI set_timer→S-Timer-IRQ, SBI shutdown** |
| **M9b.4b ✅** | **Linux-taugliche SBI (OpenSBI-Ersatz) — FERTIG (`test_sbi_linux.c`)**: voller Kontext-Trampolin + M-Stack; SBI v0.2 Base/probe, TIME (absolut), IPI, RFENCE, HSM, SRST + Legacy-Konsole | **selbstprüfend 8/8 (`sim_sbi_linux.sh`): S-Mode-Testkern unter MMU prüft alle SBI-Rückgaben. Linux-Readiness des Kerns bestätigt (rdtime, misa=RV32IMASU, permissive CSRs, SBI-Konsole)** |
| **M9b.4c** | **Linux-Build-Eingaben für den eigenen Kern (`linux/`)** | DTS @0x80000000 + SBI-Konsole + rv32ima-ohne-C + Buildroot-defconfig. **Erkenntnis: Buildroot RV32 = nur glibc (zu groß für 8 MB) → Weg: Kernel + statisches initramfs ohne libc** |
| M9b.4d | Linux bootet bis /init | UART-Log: Kernel + statisches initramfs ins SDRAM (SPI-Flash-Boot-Chain), on-board |

## Pragmatischer Rat

Die Schritte M1–M4 sind gut mit der hier bewährten Methode machbar (kleiner
Kern, iverilog-TBs gegen offizielle `riscv-tests`). **M5 (MMU)** und
**M7 (SDRAM)** sind die eigentlichen Brocken. Eine sinnvolle Zwischenstufe ist
ein **RV32IMA-Kern ohne MMU** + **NOMMU-Linux** – das spart die komplette
MMU/PTW-Hardware und ist ein deutlich näheres Ziel als volles Sv32-Linux.

## Dateien hier

- `DESIGN.md` – dieses Dokument.
- `rv32i_core.v` – **fertiger RV32I-Kern (M1)**, Mehrzyklen, PicoRV32-Speicherbus.
  In Sim gegen PicoRV32 differenziell verifiziert (gleiche Mini-Kernel-Ausgabe).
- `tb_rv32i.v` – Testbench dazu (lädt die Mini-Kernel-`firmware.hex`).
- `rv32im_core.v` – **RV32IM-Kern (M2)**: M1 + Multiplizierer (1 Takt) und
  iterativer Dividierer (32 Takte, restoring) mit allen RISC-V-Sonderfällen.
  Differenziell gegen PicoRV32(mul/div) verifiziert: `sim_m2.sh` (+ `tb_md.v`,
  `test_muldiv.c` – erzwingt jede M-Instruktion per Inline-Asm).
- `rv32ima_core.v` – **RV32IMA-Kern (M3)**: M2 + A-Extension (lr.w/sc.w + alle
  AMOs). Selbstprüfend verifiziert: `sim_m3.sh` (+ `tb_atomic.v`, `test_atomic.c`).
- `rv32ima_priv_core.v` – **RV32IMA+Zicsr+Priv (M4)**: M3 + CSR-Datei, Trap-/
  Interrupt-Logik, Privilegebenen M/S/U, mret/sret, Delegation. Interrupt-
  Eingänge (irq_timer/soft/ext) für CLINT/PLIC (M6) sind verdrahtet+gated.
  Selbstprüfend 13/13: `sim_m4.sh` (+ `tb_priv.v`, `test_priv.c`).
- `rv32ima_mmu_core.v` – **+ Sv32-MMU (M5)**: Hardware-Page-Table-Walker (2
  Ebenen, 4-KB + 4-MB-Seiten), Rechteprüfung (R/W/X/U, SUM/MXR), A/D-Rück-
  schreiben, Page-Faults (12/13/15). Fetch + Daten werden übersetzt, wenn
  satp.MODE=1 und Priv<M. Selbstprüfend 5/5: `sim_m5.sh` (+ `tb_mmu.v`,
  `test_mmu.c`, `link_mmu.ld`). Dies ist der aktuell vollständigste Kern.
- `clint.v` / `plic.v` – **CLINT + PLIC (M6)**: Maschinen-Timer (mtime/
  mtimecmp), Software-IRQ (msip) und minimaler PLIC (Priorität/Enable/
  Threshold/Claim/Complete, Quellen 1..7). Treiben irq_timer/soft/ext des
  Kerns. Selbstprüfend 3/3: `sim_m6.sh` (+ `tb_m6.v`, `test_m6.c`).
- `sdram.v` / `sdram_model.v` – **SDR-SDRAM-Controller (M7)**: Init-Sequenz
  (Precharge, 8x Refresh, Mode-Register), Closed-Page mit Auto-Precharge,
  periodischer Auto-Refresh, 16-Bit-Nutzerbus (req/ready, `armed`-Handshake).
  Funktional gegen Verhaltensmodell verifiziert (`sim_m7.sh` -> 26/26). Für
  den echten Tang Nano 20K müssen ROWBITS/COLBITS/BABITS und die Timings
  (T_RCD/T_RP/CL/T_RFC/REF_INTERVAL) an das GW2AR-SDRAM-Die angepasst werden;
  ein 32-Bit-SoC-Bus macht zwei 16-Bit-Transfers je Wort.
- `test_m8.c` + `tb_m8.v` – **Mini-SBI (M8)**: eigene M-Mode-Runtime mit SBI-
  Schnittstelle (ecall aus S-Mode: console putchar EID 1, set_timer EID 0) und
  Weiterleitung des Maschinen-Timers als Supervisor-Timer-IRQ an S (Delegation
  über mideleg + mip.STIP). Weist denselben Mechanismus wie OpenSBI nach;
  verifiziert mit `sim_m8.sh`. Für M9 kann die Mini-SBI durch echtes OpenSBI
  ersetzt werden (benötigt dann einen OpenSBI-bekannten UART, z. B. ns16550).
- `soc_linux_top.v` – **integrierter SoC-Top (M9a)**: führt CPU
  (`rv32ima_mmu_core`), Boot-BRAM, UART (`uart_tx`/`uart_rx`), CLINT, PLIC und
  den SDRAM-Controller (`sdram.v`) über eine Bus-Fabric + **32↔16-Brücke**
  zusammen. Die Brücke macht aus jedem 32-Bit-Zugriff zwei 16-Bit-Transfers;
  byte-genaue Schreibzugriffe laufen als Read-Modify-Write (Vollwort direkt).
  Speicherkarte im Dateikopf. Parametrierbar (UART-Teiler, BRAM-Größe, SDRAM-
  Geometrie/Timing). Synthetisiert mit `synth_gowin` fehlerfrei.
- `tb_soc_linux.v` + `test_m9soc.c` + `link_m9.ld` – **Verifikation M9a**: Boot-
  Firmware prüft im BRAM End-zu-End UART-Konsole, SDRAM (Vollwort + Byte-RMW über
  die Brücke, gegen `sdram_model.v`) und CLINT-Timer-IRQ → „PASS 11/11". Die UART-
  Ausgabe wird im Testbench über den **echten seriellen TX-Pin** dekodiert.
  Repro: `./sim_m9.sh`.
- `rv32ima_skeleton.v` – früheres Start-Skelett (nur Dekodier-Gerüst), durch
  `rv32i_core.v` überholt; bleibt als knapp kommentierte Lernvariante liegen.

- `soc_core_board.v` + `soc_core_board.cst` + `board_boot.c` + `link_board.ld` +
  `build_board.sh` – **board-fertiger SoC (M9b.1)**: der eigene Kern + BRAM + UART
  + CLINT + PLIC + GPIO/LEDs, als **flashbarer Bitstream** `soc_core_board.fs`
  (voller Open-Source-Flow). Power-On-Reset intern, Konsole 115200 8N1, LEDs als
  Timer-Lauflicht, UART-Echo. Fabric in Sim geprüft (`tb_board.v`). Bauen:
  `./build_board.sh`; flashen: `openFPGALoader -b tangnano20k soc_core_board.fs`
  (SRAM) bzw. `-f` (SPI-Flash).

- `sdram32.v` + `sdram32_model.v` + `tb_sdram32.v` – **nativer 32-Bit-SDRAM-
  Controller (M9b.2)** für den eingebetteten GW2AR-Die (64 Mbit, 4 Bänke,
  2M×32-Bit, `IO_sdram_dq[31:0]`). Aus `sdram.v` (M7) auf 32-Bit + 4-Bit-DQM
  verbreitert: byte-genaue Schreibzugriffe laufen direkt über die DQM-Masken
  (`wmask`), die 32↔16-Brücke und das Read-Modify-Write entfallen. Selbstprüfend
  25/25 (`iverilog -g2012 tb_sdram32.v sdram32.v sdram32_model.v`).
- `soc_linux_top32.v` + `tb_soc_linux32.v` + `sim_m9b2.sh` – **SoC-Top mit
  nativem 32-Bit-SDRAM**: wie `soc_linux_top`, aber ohne Brücke (ein 32-Bit-Bus-
  zugriff = ein SDRAM-Zugriff, nur ein kleiner Request/Ready-Adapter). Gleiche
  Boot-Firmware (`test_m9soc.c`), End-zu-End 11/11. Synthese fehlerfrei (32 IOBUF
  für `sd_dq`, ~5,5k LUT4).

- `soc_sdram_board.v` + `soc_sdram_board.cst` + `board_sdram.c` +
  `build_sdram_board.sh` – **Board-Top mit eigenem SDRAM (M9b.3)**: eigener Kern
  (via `soc_linux_top32`) + eigener 32-Bit-Controller (`sdram32`) am eingebetteten
  GW2AR-Die. rPLL erzeugt den 27-MHz-Systemtakt und einen **180°-phasen-
  verschobenen SDRAM-Takt** (`O_sdram_clk` ← CLKOUTP). Die SDRAM-Ports
  (`O_sdram_*`, `IO_sdram_dq[31:0]`, 11-Bit-Adresse) sind „magisch" – **keine CST**.
  Boot-Firmware `board_sdram.c` testet den SDRAM on-board (Muster über Bänke/
  Zeilen, UART-Bericht + Heartbeat). Bitstream `../../demos/riscv_sdram_board.fs`
  (fmax 38 MHz > 27 MHz). Bauen: `./build_sdram_board.sh` (**ohne**
  `--vopt ioreg_in_iob` – bekannter Bug). SDRAM-Silizium nur am Board prüfbar.

- `test_sbi_linux.c` + `sim_sbi_linux.sh` – **Linux-taugliche SBI (M9b.4b)**: der
  OpenSBI-Ersatz aus Eigencode. Voller M-Mode-Kontext-Trampolin mit eigenem
  M-Stack ruft den C-Dispatcher `sbi_c`: SBI v0.2 Base (spec_version, probe), TIME
  (absoluter Timer), IPI, RFENCE, HSM, SRST + Legacy-Konsole/Timer. Verifiziert
  8/8 durch einen S-Mode-Testkern unter MMU, der alle SBI-Rückgaben prüft.
- `linux/` – **Linux-Build-Eingaben (M9b.4c)** für den eigenen Kern: `eigenkern.dts`
  (Speicher @0x80000000, SBI-Konsole, rv32ima-ohne-C, timebase 27 MHz),
  `linux-fragment.config`, `eigenkern_defconfig`, `build-eigenkern-linux.sh`,
  `README.md`. Enthält die Erkenntnis, dass Buildroot für RV32 nur glibc bietet
  (zu groß für 8 MB) und den revidierten Weg (Kernel + statisches initramfs).
- `test_m9b4.c` + `sim_m9b4.sh` – **bootfähige Runtime (M9b.4a)**: eigene M-Mode-
  SBI (console putchar/getchar, set_timer, shutdown; Dispatch über `a7`) springt
  per `mret` nach S-Mode (a0=hartid, a1=dtb – Linux-Konvention). Der S-Mode-
  „Kernel" baut Sv32-Seitentabellen, schaltet `satp` ein und läuft **übersetzt**;
  alle I/O laufen **nur über SBI** (keine direkte MMIO, wie ein echter Kernel).
  Der Maschinen-Timer wird als **Supervisor-Timer-IRQ** an S delegiert. Vereint
  M5 (MMU) + M6 (CLINT) + M8 (SBI). Verifiziert 3/3 (Nutzt die SoC-TB `tb_m8.v`).
  Vereinfachung: `set_timer` relativ (M liest `mtime`), damit S die CLINT nicht
  direkt braucht; echtes SBI ist absolut (Kernel nutzt `rdtime`).

## Weg zum echten Linux-Boot (M9b.4b – braucht Board + Downloads)

Alles, was ohne Board/Downloads geht, steht und ist verifiziert: eigener Kern +
32-Bit-SDRAM-Controller + rPLL als Board-Bitstream (M9b.3) und die vollständige
SBI-/S-Mode-/MMU-Laufzeitumgebung (M9b.4a). Für den echten Linux-Boot bleibt:
1. **SDRAM am Board validieren**: `riscv_sdram_board.fs` flashen, UART-Bericht von
   `board_sdram.c` prüfen; ggf. CAS-Latenz (CL) und `O_sdram_clk`-Phase justieren.
2. **SBI erweitern/ersetzen**: die Mini-SBI (M8/M9b.4a) um die von Linux genutzten
   SBI-Funktionen (Timer absolut via `rdtime`, IPI, rfence, hart-Infos) ergänzen
   **oder** echtes **OpenSBI** bauen (Repo + `ns16550`-UART an die Konsolenadresse).
3. **Linux-Image** aus Variante B (`../02-buildkit`, Buildroot) + DTB + rootfs ins
   SPI-Flash/SD; vom Bootloader nach S-Mode übergeben. UART-Boot-Log prüfen.

## M1 selbst nachstellen

```bash
# Mini-Kernel-Firmware bauen (siehe ../01-minikernel), dann:
iverilog -g2012 -o tb tb_rv32i.v rv32i_core.v && vvp tb
# erwartet: [A]/[B]/[C]-Multitasking wie auf PicoRV32
```
