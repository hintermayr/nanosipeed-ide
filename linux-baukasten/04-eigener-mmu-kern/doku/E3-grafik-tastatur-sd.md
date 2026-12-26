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

**Am eigenen RISC-V:** ✅ **erledigt.** Der Core
[`console_hdmi.v`](../console_hdmi.v) hängt `text_gen`+TMDS mit eigenem Pixel-PLL in
den SoC (Basis `0x0200_8000`); die SBI-Firmware spiegelt jede Konsolenausgabe aufs
Text-RAM. Damit erscheint die komplette Linux-`hvc0`-Konsole am HDMI-Monitor – ganz
ohne Linux-Grafiktreiber, weil der Weg über SBI läuft. Pinbelegung und Register in
Kapitel [PINS](PINS-pin-uebersicht.md).

Alternative Wege (zum Vergleich):
- **Simple-Framebuffer unter Linux:** SDRAM-Bereich → HDMI gescannt, im Device-Tree
  als `simple-framebuffer` → `fbcon`. Kostet RAM (640×480×8bpp ≈ 300 KB) – auf 8 MB
  spürbar; der SBI-Konsolenweg kommt dagegen mit einem 4800-Byte-Textpuffer aus.

## E3.2 Tastatur: PS/2

**Vorhanden:** `ps2_rx.v`/`ps2_host.v` lesen PS/2-Scancodes; memory-mapped liefern
sie „Taste da" + Scancode. In den HDMI-Retro-Demos sind Tastaturen bereits im
Einsatz.

**Am eigenen RISC-V:** ✅ **erledigt.** `ps2_host` steckt im Core
[`console_hdmi.v`](../console_hdmi.v) (Pins 73/74); die Firmware liest Scancodes aus
dem KEY-Register, übersetzt sie per Set-2-Tabelle in ASCII und reicht sie als
SBI-`getchar` an Linux. Zusammen mit HDMI (E3.1) ist das ein vollständiges Terminal
mit Bildschirm **und** Tastatur am eigenen Kern.

**Clou:** Es brauchte **keinen** Linux-Input-Treiber. Weil Linux seine Konsolentasten
über SBI-`getchar` holt und SBI unsere Firmware ist, genügt es, dort die PS/2-Taste
zurückzugeben – derselbe Pfad, über den sonst UART-Zeichen kommen.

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

**Die SD-Anbindung im Detail.** Der Core `sd_spi.v` liegt memory-mapped als `sd_mac`
ab Basis `0x0200_4000` und spricht die Karte im **SPI-Modus** an. Vier Register
genügen der Firmware, um einen 512-Byte-Block zu lesen:

| Offset | R/W | Name | Bedeutung |
|--------|-----|------|-----------|
| `0x00` | W/R | CTRL/STAT | schreiben: Bit0=init, Bit1=read, Bit2=write · lesen: Bit0=busy, Bit1=ready, Bit2=error |
| `0x04` | W | BLK | Blocknummer (LBA, 512-Byte-Blöcke) |
| `0x08` | W | BUFPTR | Pufferzeiger 0..511 setzen |
| `0x0C` | R/W | BUFDATA | Byte aus/in den Puffer (Zeiger danach automatisch ++) |

Daraus wird ein denkbar knapper Lesezugriff (aus `boot_sd.c`/`fat32_demo.c`):

```c
#define SD 0x02004000u
#define SD_CTRL (*(volatile unsigned*)(SD+0x00u))
#define SD_BLK  (*(volatile unsigned*)(SD+0x04u))
#define SD_PTR  (*(volatile unsigned*)(SD+0x08u))
#define SD_BUF  (*(volatile unsigned*)(SD+0x0Cu))

static int sd_init(void){                 // Karte initialisieren (CMD0..ACMD41..CMD58)
    SD_CTRL=1u; unsigned t=0;
    while(SD_CTRL&1u){ if(++t>8000000u) return -1; }  // auf busy=0 warten, mit Timeout
    return (SD_CTRL&2u)?1:0;               // ready-Bit zurückgeben
}
static void sd_read(unsigned blk, unsigned char*buf){
    SD_BLK=blk; SD_CTRL=2u;                // Blocknummer setzen, Lesen starten
    while(SD_CTRL&1u){}                    // auf busy=0 warten
    SD_PTR=0; for(int i=0;i<512;i++) buf[i]=SD_BUF;   // 512 Byte, Zeiger läuft per HW mit
}
```

**FAT-Anbindung.** Auf diesem `sd_read` setzt ein kleiner **FAT32-Leser** auf: Er
liest Sektor 0 (MBR), folgt der Partition zum BPB, berechnet daraus die Lage von FAT
und Datenbereich und folgt dann den **Clusterketten**. Genau so lädt die Boot-Firmware
`boot_sd.c` den Kernel und den Device-Tree von der Karte (verifiziert):

```c
if(!fat_mount()){ ps("FAT32-Mount fehlgeschlagen\r\n"); for(;;){} }          // BPB parsen
unsigned ksz = load_file("IMAGE      ", (unsigned char*)0x80000000u);        // Kernel -> SDRAM
unsigned dsz = load_file("BOARD   DTB", (unsigned char*)0x807F0000u);        // Device-Tree
```

**Lesebeispiel: Root-Verzeichnis listen.** `fat32_demo.c` zeigt den kompletten Weg
bis zum Dateinamen – hier die Kernschleife, die einen Verzeichnissektor in
32-Byte-Einträgen durchgeht:

```c
sd_read(data_start + (cluster-2u)*spc + s, sec);   // einen Root-Sektor lesen
for(int e=0; e<512; e+=32){                         // 16 Einträge je Sektor
    unsigned char *d = sec+e;
    if(d[0]==0x00u) break;                           // 0x00 = Verzeichnisende
    if(d[0]==0xE5u) continue;                        // 0xE5 = gelöscht
    if((d[11]&0x0Fu)==0x0Fu) continue;               // Attribut 0x0F = Long-Name-Teil
    print_name(d);                                   // 8.3-Name ausgeben
    if(d[11]&0x10u) ps(" <DIR>");                     // 0x10 = Verzeichnis
    else { unsigned sz=u32(d+28); pd(sz); ps(" B"); } // sonst Dateigröße (Offset 0x1C)
}
```

💡 Der volle Code-Durchgang – SPI-Init, CMD17, BPB, Clusterketten, MBR,
8.3-/Long-Names – steht in [K8 – SD-Karte & FAT-Mount im Code](K8-code-sd-fat.md);
das SPI-Timing Takt für Takt in [V11](V11-sd-blockread-detail.md).

**Troubleshooting (Kurzüberblick):**

| Symptom | Ursache | Abhilfe |
|---------|---------|---------|
| `SD nicht bereit` | keine Karte, `MISO` offen, zu schneller Init-Takt | Pull-Up an `MISO`; Init ≤ 400 kHz; `sd_init()` mehrfach versuchen |
| `kein Dateisystem` / `VBR ohne 55AA` | Sektor 0 weder MBR noch VBR; falsche Partition | mit FAT32 formatieren; Partitionstyp `0x0C` (FAT32 LBA) prüfen |
| Datei nicht gefunden | nur als Long-Name vorhanden, 8.3 falsch aufgefüllt | kurze Namen nutzen (`IMAGE`, `BOARD.DTB`), 11 Byte mit Leerzeichen |
| Datei bricht nach 1 Cluster ab | Clusterkette nicht gefolgt | `next_cluster()` + EOC-Prüfung `< 0x0FFFFFF8` (siehe K8.18/K8.19) |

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
