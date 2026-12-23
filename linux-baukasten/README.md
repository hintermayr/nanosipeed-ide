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

Darauf aufbauend (alles Variante-C-Linie, selbst gebauter Kern):

| Teil | Was es ist |
|------|------------|
| [`05-kernel-modul/`](05-kernel-modul/) | Lauffähiges Linux-**Kernel-Modul** `hello_nanosipeed` (misc-Zeichengerät `/dev/nanosipeed`) als Begleitmaterial. |
| [`06_eigener_kern_doppelter_takt/`](06_eigener_kern_doppelter_takt/) | **On-Board-Bring-up** des eigenen Kerns: Zwei-Takt-Design (CPU ~44–48 MHz / SDRAM 36 MHz, CDC-Brücke), **L1-Cache**, echter `sdram32`, 5-stufige **Pipeline-Variante** (`rv32ima_mmu_pipe.v`, 12/12 Benches). Funktional in Sim+Synthese bewiesen; **offen bleibt nur der physische Linux-Boot vom Board** (`.fs` flashen + Kernel/DTB von SD). |
| [`kern_mit_neuraler_CPU/`](kern_mit_neuraler_CPU/) | **INT8-NPU** (MMIO-MAC-Beschleuniger auf den GW2AR-DSP-Blöcken), die der Linux-Kern Schicht für Schicht ansteuert, um **quantisierte TensorFlow-Lite-Modelle** (MNIST-CNN / Keyword-Spotting) bit-genau zu rechnen. Co-Sim gegen die numpy-Referenz verifiziert. |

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

## Das Buch zum Projekt

Das ganze Projekt ist als vierbändige Buchreihe dokumentiert (PDFs in
[`04-eigener-mmu-kern/doku/`](04-eigener-mmu-kern/doku/), gebaut aus Markdown mit
`build-pdf.py`):

| Band | Titel | Thema |
|------|-------|-------|
| **1** | *Vom Transistor zur CPU* | Von den Grundlagen über Logik bis zum eigenen RISC-V-Kern |
| **2** | *Linux für den FPGA-Prozessor* | MMU, SoC, Buildroot, der Weg zu echtem Linux |
| **3** | *Die Schnittstellen* | Peripherie, Takt, SDRAM-Wall, serielle SD-Deploy, Cache |
| **4** | *TensorFlow Lite mit Mammut* | Die INT8-NPU: TF-Modell → Quantisierung → Hardware → Board, inkl. Jupyter-Lab-Kapitel und Workshop (173 Seiten, 54 Kapitel) |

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
- **05 (Kernel-Modul):** fertig, lauffähiges `hello_nanosipeed`-Modul als
  Buch-Begleitmaterial.
- **06 (Zwei-Takt / On-Board):** Zwei-Takt-CDC, L1-Cache, `sdram32` und
  Pipeline-Kern (12/12 Benches) in Sim+Synthese bewiesen; offen nur noch der
  physische Linux-Boot vom Board (DTB-timebase = CPU-Takt beachten).
- **NPU (`kern_mit_neuraler_CPU`):** INT8-MMIO-Beschleuniger + Treiber (`npu.h`),
  bit-genaue CPU/NPU-Co-Sim gegen numpy-Referenz (FC, Conv, volles CNN); voller
  SoC-Synth fehlerfrei. Offen: TFLite-Micro-Offload + reales Modell aufs Board.
