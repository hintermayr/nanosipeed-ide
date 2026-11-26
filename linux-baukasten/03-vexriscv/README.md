# Variante A – VexRiscv/LiteX (echtes, bootbares Linux)

Der **bewährte Weg** zu echtem Linux auf dem Tang Nano 20K: ein Linux-fähiger
**VexRiscv**-Kern (RV32IMA + Sv32-MMU) in einem **LiteX**-SoC, der den
**SDRAM-Controller** für die 8 MB des Boards gleich mitbringt. Gebaut wird mit
derselben offenen Toolchain wie der Rest der IDE (yosys → nextpnr-himbächel →
gowin_pack), das Linux-Image kommt aus **Variante B** (`../02-buildkit`).

> **Ehrliche Einordnung:**
> - Das ist **externe IP** (LiteX, VexRiscv, Migen) – bewusst getrennt vom
>   Eigencode der IDE. Wenn du „nur eigener Code" willst, ist das hier nichts;
>   dann gilt Variante C (eigener Kern) bzw. D (Mini-Kernel).
> - Ich habe den **Boot hier nicht verifiziert** (LiteX/Buildroot laden GB-weise
>   Quellen und brauchen lange). Die Scripts/Schritte sind real und folgen dem
>   dokumentierten `linux-on-litex-vexriscv`-Flow.
> - **8 MB RAM** ist für Linux sehr knapp → minimaler BusyBox-Prompt, langsam.

## Schritte

```bash
./fetch-vexriscv.sh          # LiteX-Stack + linux-on-litex-vexriscv holen
cd stack
```

### 1. Linux-fähigen SoC für das Board generieren + bauen

LiteX-Boards kennt das Tang Nano 20K. Für Linux brauchst du einen VexRiscv mit
MMU und den SDRAM eingebunden, z. B.:

```bash
python3 -m litex_boards.targets.sipeed_tang_nano_20k \
    --cpu-type vexriscv --cpu-variant linux \
    --with-sdram \
    --build
```

Ergebnis: Gateware (Verilog) + Bitstream (die offene Gowin-Toolchain wird von
LiteX angesteuert) + eine generierte **Device-Tree/CSR-Beschreibung** mit den
realen Adressen von UART/CLINT/PLIC/SDRAM.

> Je nach LiteX-Stand heißt das Target evtl. etwas anders oder braucht
> zusätzliche Flags (`--sys-clk-freq`, `--with-spi-flash`). `--help` des Targets
> zeigt die aktuellen Optionen. Die 8 MB SDRAM müssen als Main-RAM eingebunden
> sein, sonst bootet kein Linux.

### 2. Adressen in Variante B übernehmen

Die von LiteX erzeugten Adressen (UART, CLINT, PLIC, RAM-Basis) in
`../02-buildkit/nanosipeed.dts` und `bootargs` eintragen, dann dort
`./build-linux.sh` laufen lassen → `Image`, `rootfs.cpio.gz`, `.dtb`.

### 3. Images laden & booten

Der LiteX-**BIOS** im SoC lädt Kernel/DTB/Rootfs von **SPI-Flash** oder
**SD-Karte** an festgelegte Offsets (siehe `linux-on-litex-vexriscv`-README und
die von LiteX ausgegebene Memory-Map). Flashen z. B. mit `openFPGALoader`.
Konsole über UART (115200). Erwartet: LiteX-BIOS → Kernel-Log → BusyBox-Prompt.

## Einordnung in die IDE

Der generierte LiteX-SoC ist ein **eigenständiges Top** (nicht die soc_top/
soc_hdmi der IDE). Er lässt sich wie ein Demo-Bitstream flashen; in die
Schaltplan-/SoC-UI der IDE ist er bewusst **nicht** integriert, weil er aus einem
externen Generator stammt. Die IDE bleibt für Eigencode (Varianten C/D) zuständig.

## Warum nicht „einfach so" in den vorhandenen SoC?

Der IDE-SoC nutzt **PicoRV32** (keine MMU, keine Atomics) und nur On-Chip-BRAM.
Linux braucht MMU/Atomics und mehrere MB RAM über einen SDRAM-Controller – beides
bringt der LiteX/VexRiscv-SoC mit, der PicoRV32-SoC nicht.
