# WIZ – Ethernet mit dem WIZnet W5500 (SPI-Anbindung)

Dieses Kapitel bindet einen **WIZnet W5500** an den eigenen RISC-V-SoC an – einen
„hardwired TCP/IP"-Ethernet-Chip, der TCP/UDP/IP komplett selbst erledigt und über
**SPI** angesprochen wird. Damit bekommt der Prozessor ganz normales **Ethernet/
TCP-IP** (Weboberfläche, Telnet/SSH-Transport, Datenlogger).

> Abgrenzung: Das ist **klassisches Ethernet**, **nicht EtherCAT**. EtherCAT braucht
> einen On-the-fly-Slave-Controller und einen echten MII-PHY – der W5500 kann das
> prinzipiell nicht (siehe Kapitel [ECAT](ECAT-ethercat-konzept.md)).

---

## WIZ.1 Warum ein W5500 – und wie er angebunden wird

Einen vollständigen Ethernet-MAC + PHY + TCP/IP-Stack in FPGA-Logik zu bauen, wäre ein
Riesenprojekt. Der **W5500** nimmt uns das ab: er enthält MAC, PHY (100BASE-TX) und einen
**Hardware-TCP/IP-Stack** mit 8 Sockets. Die CPU redet nur über SPI mit seinen Registern
und Socket-Puffern – ein kleiner SPI-Master in der Fabric genügt.

```
   RISC-V-SoC                       W5500
  +-----------+   SPI (4 Draht)   +-----------+     RJ45
  | spi_master|----SCK----------->|           |----[ Magnetics ]---> LAN
  |  0x0200A  |----MOSI---------->| MAC + PHY |
  |           |<---MISO-----------| TCP/IP-HW |
  |           |----CS------------>| 8 Sockets |
  +-----------+                   +-----------+
```

Der SPI-Master `src/cores/spi_master.v` überträgt ein Byte pro Transfer (Mode 0, MSB
zuerst), **CS** wird per Register gesteuert, damit die Software beliebig lange W5500-
Rahmen bauen kann.

---

## WIZ.2 Registerkarte des SPI-Masters (Basis 0x0200_A000)

| Offset | Name | Richtung | Bedeutung |
|---|---|---|---|
| 0x00 | SPI_DATA | schreiben | Byte senden (startet Transfer, wenn nicht busy) |
| 0x00 | SPI_DATA | lesen | zuletzt empfangenes Byte |
| 0x04 | SPI_STAT | lesen | Bit0 = busy (Transfer läuft) |
| 0x08 | SPI_CS | schreiben | Bit0 = CS-Pegel (0 = aktiv/low, 1 = inaktiv/high) |

---

## WIZ.3 Das W5500-SPI-Rahmenprotokoll

Jeder Zugriff ist ein SPI-Rahmen, während CS low ist:

```
  [ Adresse 16 Bit ] [ Control 8 Bit ] [ Daten ... ]
     AddrHi  AddrLo     BSB RWB OM
```

- **Adresse** (2 Byte): Offset im gewählten Block.
- **Control** (1 Byte): Bits[7:3] = **BSB** (Block Select: 0 = Common-Register, 1 =
  Socket-0-Register, 2 = Socket-0-TX-Puffer, 3 = Socket-0-RX-Puffer, …), Bit[2] = **RWB**
  (1 = schreiben, 0 = lesen), Bits[1:0] = **OM** (00 = Variable-Length-Mode mit
  Adress-Auto-Increment).
- **Daten**: beliebig viele Bytes; die Adresse zählt im VDM automatisch hoch.

---

## WIZ.4 Treiber in C (kommentiert)

Zuerst das SPI-Byte-Primitiv und die CS-Steuerung:

```c
#define SPI_DATA (*(volatile unsigned int*)0x0200A000u)  // schreiben=senden, lesen=empfangen
#define SPI_STAT (*(volatile unsigned int*)0x0200A004u)  // Bit0 = busy
#define SPI_CS   (*(volatile unsigned int*)0x0200A008u)  // Bit0 = CS-Pegel

// Ein Byte über SPI tauschen: Byte raus, gleichzeitig ein Byte rein.
static unsigned spi_xfer(unsigned b){
    SPI_DATA = b & 0xFFu;        // Transfer starten (Byte in das Schieberegister)
    while (SPI_STAT & 1u){}      // warten, bis der Hardware-Transfer fertig ist
    return SPI_DATA & 0xFFu;     // das gleichzeitig eingelesene Byte zurückgeben
}
static void cs(int level){ SPI_CS = level; }   // 0 = CS aktiv (low), 1 = CS inaktiv
```

Darauf der generische W5500-Zugriff (ein kompletter SPI-Rahmen):

```c
// Liest/schreibt 'len' Bytes ab 'addr' im Block 'bsb'. write=1 -> schreiben.
// Baut den W5500-Rahmen: 2 Adressbytes, 1 Control-Byte, dann die Nutzdaten.
static void w5500_rw(unsigned bsb, unsigned addr, int write,
                     unsigned char* buf, int len){
    cs(0);                                   // CS aktivieren -> Rahmen beginnt
    spi_xfer((addr >> 8) & 0xFF);            // Adresse High
    spi_xfer(addr & 0xFF);                   // Adresse Low
    spi_xfer((bsb << 3) | (write ? 0x04:0)); // Control: Block + R/W + VDM
    for (int i = 0; i < len; i++){
        if (write) spi_xfer(buf[i]);         // Schreiben: Byte raus
        else       buf[i] = spi_xfer(0x00);  // Lesen: Dummy raus, Byte rein
    }
    cs(1);                                    // CS deaktivieren -> Rahmen endet
}
```

Ein typischer Netzwerk-Init sähe dann z. B. so aus (Konzept): Gateway/Subnetz/MAC/IP
in den Common-Block schreiben, Socket 0 im TCP-Modus öffnen, verbinden/lauschen, Daten
über den Socket-TX-/RX-Puffer senden und empfangen – alles über `w5500_rw` mit dem
passenden `bsb`.

---

## WIZ.5 Verifikation

`sim_wiz.sh` fährt `test_wiz.c` auf `soc_wiz_top` (Kern + BRAM + UART + SPI-Master) gegen
das Verhaltensmodell `w5500_model.v`, das das SPI-Rahmenprotokoll nachbildet. Ergebnis:

```
VERSIONR=04  OK          <- Chipkennung 0x04 korrekt gelesen (SPI-Rahmen + Lesepfad)
Reg RW=a5    OK          <- Register geschrieben und zurückgelesen (Schreibpfad)
Puffer-Loopback OK       <- 8-Byte-Puffer mit Auto-Increment geschrieben + gelesen
PASS 3/3
```

Der VERSIONR-Test (Common-Register 0x0039 muss 0x04 liefern) ist genau der „Lebt der
Chip?"-Check, den auch echte W5500-Treiber als Erstes machen.

```bash
cd linux-baukasten/04-eigener-mmu-kern
export PATH="$HOME/oss-cad-suite/bin:$PATH"
./sim_wiz.sh        # erwartet: PASS 0x3/0x3 + '$'
```

---

## WIZ.6 Ehrliche Grenze und Ausblick

- Verifiziert ist der **SPI-Transport + die W5500-Registerlogik** gegen ein Modell. Ein
  echter Netzwerk-Durchlauf (ARP, DHCP, TCP-Handshake) braucht den **physischen W5500**
  am Board und etwas mehr Treiber (Socket-Zustandsmaschine, Puffer-Pointer `Sn_TX_WR` /
  `Sn_RX_RD`).
- Für **Linux** würde man den W5500 als SPI-Netzgerät anbinden (es gibt einen
  Mainline-`w5100`/`w5500`-Treiber) – dann erscheint er als normales `ethX`.
- Wer **keinen** Hardware-Stack will, kann stattdessen einen eigenen Ethernet-MAC +
  leichten TCP/IP-Stack in Fabric/Software bauen (siehe Kapitel E4/E5) – deutlich mehr
  Aufwand, aber volle Kontrolle (und die Grundlage, auf der ein echter EtherCAT-Slave
  aufsetzen müsste, Kapitel ECAT).
