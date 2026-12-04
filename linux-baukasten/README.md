# Linux-/OS-Baukasten für den RISC-V (Tang Nano 20K)

Vier Wege, auf dem RISC-V des Tang Nano 20K ein Betriebssystem laufen zu lassen –
von „läuft sofort" bis „echtes Linux". **Ehrlich wichtig vorweg:** der
Standard-RISC-V der IDE ist **PicoRV32** (RV32I, **keine MMU**, keine Atomics) mit
nur **32–48 KB On-Chip-BRAM**. Darauf bootet **kein echtes Linux**. Deshalb gibt
es die Varianten – je nachdem, was dir wichtiger ist: sofort lauffähig,
nur-eigener-Code, oder echtes Linux.

## Die vier Varianten im Überblick

| # | Variante | Was es ist | Eigencode? | Läuft sofort? | Echtes Linux? |
|---|----------|------------|------------|---------------|----------------|
| **D** | [`01-minikernel/`](01-minikernel/) | Eigener kooperativer Multitasking-Mini-Kernel auf PicoRV32 | ✅ ja | ✅ **ja, verifiziert** | ❌ nein |
| **B** | [`02-buildkit/`](02-buildkit/) | Software-Baukasten: baut RISC-V-Linux-Image (Buildroot) | ✅ Scripts | ⚙️ baut lokal | nur mit SoC aus A |
| **A** | [`03-vexriscv/`](03-vexriscv/) | Linux-fähiger VexRiscv/LiteX-SoC + SDRAM | ❌ externe IP | ⚙️ generieren | ✅ ja (bewährt) |
| **C** | [`04-eigener-mmu-kern/`](04-eigener-mmu-kern/) | Eigener Linux-fähiger Kern – **M1–M8 + M9a (integrierter, synthetisierbarer SoC-Top) fertig+verifiziert**, nur echter Linux-Boot (M9b) offen | ✅ ja | ⚙️ M1–M9a laufen | Ziel (Linux-Boot) |

## Empfohlene Reihenfolge

1. **Jetzt etwas Laufendes sehen → Variante D.** Vollständig eigener Mini-Kernel,
   auf dem echten PicoRV32 (iverilog-Sim) verifiziert: drei Tasks laufen
   kooperativ nebeneinander. Fertig zum Flashen über den generischen SoC.
2. **Echtes Linux wirklich booten → A + B.** VexRiscv/LiteX bringt MMU + SDRAM
   (Variante A), Buildroot baut Kernel+Rootfs (Variante B). Nutzt externe IP,
   ist aber der erprobte Weg zu einem BusyBox-Prompt auf dem Board.
3. **Alles selbst, auch den Linux-Kern → Variante C.** Großes Projekt mit klarem
   Milestone-Plan (RV32I → M → A → CSRs/Traps → Sv32-MMU → SDRAM → Linux).

## Warum kein Linux auf dem vorhandenen SoC?

| Linux braucht … | PicoRV32-SoC der IDE | Lösung |
|-----------------|----------------------|--------|
| MMU (Sv32) | fehlt | VexRiscv (A) oder eigener Kern (C) |
| Atomics (A-Ext) | fehlt | dito |
| mehrere MB RAM | nur 32–48 KB BRAM | SDRAM-Controller (8 MB des Boards) |
| Timer/IRQ-Controller | minimal | CLINT/PLIC im Linux-SoC |

Der Mini-Kernel (D) ist genau so gebaut, dass er **mit** diesen Grenzen gut lebt
und trotzdem echtes Multitasking zeigt.

## Status (Stand dieser Lieferung)

- **D:** fertig, in SoC-Sim auf PicoRV32 verifiziert **und in die IDE eingehängt**
  (Firmware „Mini-Kernel (Multitasking, kooperativ)" auf dem generischen SoC,
  Standard-RAM 16 KiB genügt).
- **B:** reale, gepinnte Build-Scripts + Buildroot-Config/DTS – lokaler Buildroot-
  Lauf nötig (hier nicht ausgeführt: lädt GB-weise Quellen).
- **A:** Fetch-Script + Schritt-für-Schritt-Integration (LiteX) – Boot nicht hier
  verifiziert (externer Generator, langer Build).
- **C:** Design-/Fahrplan + **M1–M6 fertig**: eigene Kerne `rv32i_core.v` /
  `rv32im_core.v` / `rv32ima_core.v` / `rv32ima_priv_core.v` / `rv32ima_mmu_core.v`
  plus `clint.v`/`plic.v`, je in Sim verifiziert (`sim_m2` differenziell vs.
  PicoRV32, `sim_m3` 10/10 Atomics, `sim_m4` 13/13 CSR/Trap/Privileg, `sim_m5`
  5/5 Sv32-MMU, `sim_m6` 3/3 Timer-/Software-/externer Interrupt). Dazu
  `sdram.v`/`sdram_model.v` (M7, SDR-SDRAM-Controller, `sim_m7` 26/26 funktional).
  Dazu eine **Mini-SBI** (M8, `test_m8.c`): eigene M-Mode-Runtime mit SBI-
  Schnittstelle (Konsole + Timer) und Maschinen→Supervisor-Timer-Weiterleitung –
  derselbe Mechanismus wie OpenSBI, in Sim verifiziert. Dazu der **integrierte
  SoC-Top** (M9a, `soc_linux_top.v`): CPU + Boot-BRAM + UART + CLINT + PLIC +
  SDRAM über eine Bus-Fabric mit **32↔16-Brücke** zusammengeführt, End-zu-End in
  Sim verifiziert (`sim_m9` → 11/11: UART-Konsole, SDRAM-Vollwort + Byte-RMW,
  Timer-IRQ) und mit `synth_gowin` fehlerfrei synthetisiert (Logik ~5,6k LUT4,
  passt in den GW2AR-18). Damit ist die gesamte Hardware- und Firmware-Basis für
  Linux fertig. Offen ist nur noch der echte **Linux-Boot (M9b)**: echte
  GW2AR-SDRAM-Timings + BSRAM-Mapping, Bitstream aufs Board, echtes OpenSBI +
  Kernel/DTB/rootfs aus Variante B on-board bringen.
