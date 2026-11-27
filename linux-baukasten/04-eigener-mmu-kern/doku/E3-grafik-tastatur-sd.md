# E3 – Grafik (HDMI/DVI), Tastatur, SD-Karte, Ethernet

Was fehlt noch zu einem „richtigen" Computer? Bildschirm, Tastatur, Massenspeicher,
Netzwerk. Dieses Kapitel ordnet ehrlich ein, was im Projekt **schon existiert**, was
der eigene RISC-V davon **nutzt** und was ein Anschluss **kosten** würde.

## E3.1 Grafik: HDMI/DVI

**Vorhanden:** Das Projekt hat fertige Video-Cores: `hdmi.v`/`tmds_encoder.v`/
`oser10x.v` (TMDS-Serialisierung), `text_gen.v` (Textbild) und `gfx_gen.v` (Grafik).
Der Tang-Nano-HDMI-Anschluss führt **TMDS** – elektrisch identisch zu **DVI-D**, ein
HDMI→DVI-Adapter genügt (Video, kein Ton).

**Genutzt von:** den Retro-SoCs (C64/ZX80/CPC/Apple-II-Demos) auf PicoRV32-Basis –
die CPU schreibt Zeichen/Pixel in einen Video-RAM, der Core erzeugt das Bild.

**Am eigenen RISC-V:** noch nicht. So ginge es:
- **Bare-Metal:** `text_gen`+`hdmi`+Video-RAM in den SoC einhängen, zweiten PLL für
  den Pixeltakt, Firmware schreibt Text/Pixel. Gut machbar (eigener Meilenstein).
- **Unter Linux:** einen **Simple-Framebuffer** (SDRAM-Bereich → HDMI gescannt) im
  Device-Tree als `simple-framebuffer` deklarieren → `fbcon`. Kostet RAM
  (640×480×8bpp ≈ 300 KB) – auf 8 MB spürbar, aber für Text/niedrige Auflösung
  machbar.

## E3.2 Tastatur: PS/2

**Vorhanden:** `ps2_rx.v`/`ps2_host.v` lesen PS/2-Scancodes; memory-mapped liefern
sie „Taste da" + Scancode. In den HDMI-Retro-Demos sind Tastaturen bereits im
Einsatz.

**Am eigenen RISC-V:** `ps2_rx` memory-mappen → die Firmware liest Scancodes und
übersetzt sie (Scancode→ASCII-Tabelle). Zusammen mit HDMI (E3.1) wird daraus ein
Terminal mit Bildschirm **und** Tastatur – bare-metal gut erreichbar.

**Unter Linux:** bräuchte einen kleinen Input-Treiber (unser PS/2-Core ist kein
Standard-Controller) – mehr Aufwand.

💡 USB-Tastatur wäre komfortabler, bräuchte aber einen USB-Host-Stack – ein großes
eigenes Projekt. PS/2 ist die pragmatische Wahl.

## E3.3 Massenspeicher: microSD

**Vorhanden:** `sd_spi.v` (SD-Karte über SPI) + `sd_model.v` (Sim-Modell).

**Rollen für den eigenen RISC-V:**
1. **Schnelle Boot-Quelle:** Der M-Mode-Loader liest Kernel/MicroPython aus dem
   **SPI-Flash oder der SD-Karte** ins SDRAM – statt 8 min UART. Der Bootloader
   braucht dafür nur einen SPI-/SD-Leser (Sektoren lesen).
2. **MicroPython-Dateisystem:** `sd_spi.v` an MicroPythons **VFS/FAT** → `import`
   von der Karte, `open()`/`write()` von Dateien ([S6](S6-micropython.md)).
3. **Linux-Blockgerät/Rootfs:** bräuchte einen Linux-SD/MMC-Treiber (unser Core ist
   kein Standard-Controller) – größerer Aufwand, aber dann echter Massenspeicher.

## E3.4 Netzwerk: Ethernet

**Stand:** Das Board hat **keinen Ethernet-PHY**, und im Projekt gibt es **keinen
MAC-Core**. Ethernet ist damit die größte Lücke.

**Was es bräuchte:**
- einen externen **RMII/MII-PHY** (z. B. LAN8720-Modul) an freie GPIOs,
- einen selbst gebauten **Ethernet-MAC** im FPGA (Rahmen senden/empfangen, CRC),
- einen **TCP/IP-Stack** in Software (z. B. ein schlankes lwIP, bare-metal) oder –
  unter Linux – einen passenden Treiber.

Das ist ein **eigenes großes Teilprojekt** (deutlich umfangreicher als CAN, wo die
Cores schon existierten). Als Zwischenschritt eignet sich oft **SLIP/PPP über die
UART** (IP über die serielle Leitung) – langsam, aber ohne neue Hardware.

## E3.5 Übersicht: Stand der Schnittstellen

| Schnittstelle | Core im Repo? | Am eigenen RISC-V? | Aufwand bis „läuft" |
|---------------|---------------|--------------------|---------------------|
| UART (Konsole) | ✅ | ✅ | fertig |
| HDMI/DVI-Grafik | ✅ | ⚙️ (bare-metal nah) | mittel |
| PS/2-Tastatur | ✅ | ⚙️ | klein–mittel |
| microSD | ✅ | ⚙️ | mittel |
| CAN/CANopen | ✅ | ✅ ([E1](E1-can-canopen.md)) | fertig (Transceiver extern) |
| PWM/SPI/I2C/I2S | ✅ | ✅ ([E2](E2-pwm-spi-i2c-i2s.md)) | fertig (ext. Bauteile) |
| **Ethernet** | ❌ | ❌ | **groß** (PHY + MAC + Stack) |

## E3.6 Der Weg zum „Vollcomputer"

Kombiniert man **HDMI-Text + PS/2-Tastatur + SD-Karte** am eigenen RISC-V, entsteht
– schon bare-metal – ein eigenständiger kleiner Computer mit Bildschirm, Tastatur
und Speicher (im Stil der Retro-Demos, aber auf dem *eigenen* Kern). Das ist der
naheliegendste nächste Ausbau; Ethernet bleibt das große Fernziel.

## E3.7 Zusammenfassung

- **Grafik (HDMI/DVI), Tastatur (PS/2), SD** haben **fertige Cores** – am eigenen
  RISC-V bare-metal gut andockbar (Linux-Treiber wären mehr Aufwand).
- **CAN** und **PWM/SPI/I2C/I2S** sind bereits integriert und verifiziert.
- **Ethernet** fehlt komplett (kein PHY, kein MAC) – ein großes eigenes Projekt;
  Zwischenschritt: SLIP/PPP über UART.
- Nächster sinnvoller Ausbau: **HDMI + Tastatur + SD** = eigenständiger kleiner
  Computer auf dem selbst gebauten Prozessor.

---

*Zurück zum [Inhaltsverzeichnis](00-index.md).*
