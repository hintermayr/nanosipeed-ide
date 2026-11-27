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
| M9 | Linux bootet bis BusyBox-Prompt | UART-Log (Image aus Variante B) |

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
- `rv32ima_skeleton.v` – früheres Start-Skelett (nur Dekodier-Gerüst), durch
  `rv32i_core.v` überholt; bleibt als knapp kommentierte Lernvariante liegen.

## M1 selbst nachstellen

```bash
# Mini-Kernel-Firmware bauen (siehe ../01-minikernel), dann:
iverilog -g2012 -o tb tb_rv32i.v rv32i_core.v && vvp tb
# erwartet: [A]/[B]/[C]-Multitasking wie auf PicoRV32
```
