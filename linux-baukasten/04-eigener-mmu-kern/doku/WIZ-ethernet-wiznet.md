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

## WIZ.6 Socket-Zugriff: open, send, recv (verifiziert)

Der W5500 hat 8 Hardware-Sockets mit eigenem TCP/IP-Stack. Ein Socket wird über seinen
Register-Block (BSB = 1) gesteuert und nutzt eigene Puffer: TX-Puffer (BSB = 2),
RX-Puffer (BSB = 3). Die wichtigsten Socket-0-Register:

| Offset (BSB 1) | Name | Bedeutung |
|---|---|---|
| 0x0000 | Sn_MR | Modus (0x01 = TCP, 0x02 = UDP) |
| 0x0001 | Sn_CR | Kommando: OPEN 0x01, SEND 0x20, RECV 0x40, CLOSE 0x10 |
| 0x0003 | Sn_SR | Status: SOCK_INIT 0x13, SOCK_ESTABLISHED 0x17, SOCK_CLOSED 0x00 |
| 0x0024 / 0x0025 | Sn_TX_WR | Schreibzeiger im TX-Puffer (hi/lo) |
| 0x0026 / 0x0027 | Sn_RX_RSR | Anzahl empfangener Bytes (hi/lo) |
| 0x0028 / 0x0029 | Sn_RX_RD | Lesezeiger im RX-Puffer (hi/lo) |

Der Ablauf (TCP, vereinfacht) hat drei Schritte – und genau so ist er getestet:

```c
// Ein-Byte-Helfer auf Basis von w5500_rw (SPI-Rahmen aus WIZ.4):
static void w1(unsigned bsb, unsigned a, unsigned v){ unsigned char b=v; w5500_rw(bsb,a,1,&b,1); }
static unsigned r1(unsigned bsb, unsigned a){ unsigned char b=0; w5500_rw(bsb,a,0,&b,1); return b; }

// 1) Socket 0 im TCP-Modus OEFFNEN
w1(1, 0x0000, 0x01);                 // Sn_MR = TCP
w1(1, 0x0001, 0x01);                 // Sn_CR = OPEN
// danach muss Sn_SR = 0x13 (SOCK_INIT) sein:  r1(1, 0x0003)

// 2) SENDEN: Nutzdaten in den TX-Puffer, Laenge setzen, SEND-Kommando
w5500_rw(2, 0x0000, 1, msg, len);    // in den TX-Puffer (BSB=2)
w1(1, 0x0024, len>>8); w1(1, 0x0025, len & 0xFF);   // Sn_TX_WR = len
w1(1, 0x0001, 0x20);                 // Sn_CR = SEND

// 3) EMPFANGEN: wie viele Bytes? aus dem RX-Puffer lesen, RECV quittieren
unsigned rsr = (r1(1,0x0026) << 8) | r1(1,0x0027);  // Sn_RX_RSR
w5500_rw(3, 0x0000, 0, rx, rsr);     // aus dem RX-Puffer (BSB=3)
w1(1, 0x0001, 0x40);                 // Sn_CR = RECV
```

`sim_eth.sh` fährt `test_eth.c` gegen das erweiterte Socket-Modell `w5500_sock_model.v`
(mit Loopback: Gesendetes erscheint im RX-Puffer). Ergebnis:

```
W5500 erkannt (VERSIONR=04)
Sn_SR=13 (SOCK_INIT) OK
RX_RSR=07 OK
Empfangen="Hi5500!" OK
PASS 3/3
```

Damit ist der komplette **open/send/recv**-Ablauf auf Registerebene verifiziert – am
echten Chip käme statt des Loopbacks die echte Gegenstelle über das Netz. Für einen
TCP-Server fehlt nur noch `LISTEN`/`CONNECT` und das Pollen von `Sn_SR` auf
`SOCK_ESTABLISHED`.

---

## WIZ.7 Vollständige Registertabellen

Die bisherigen Abschnitte zeigten nur die Register, die der Test unmittelbar
brauchte. Für eigene Treiber hier die vollständigeren Tabellen. Zuerst der
**Common-Block** (BSB = 0) – er gilt für den ganzen Chip, nicht für einen einzelnen
Socket:

| Adresse | Name | Breite | Bedeutung |
|---|---|---|---|
| 0x0000 | MR | 1 Byte | Mode: Reset (Bit7), Ping-Block, PPPoE u.a. |
| 0x0001 .. 0x0004 | GAR | 4 Byte | Gateway-IP (Router) |
| 0x0005 .. 0x0008 | SUBR | 4 Byte | Subnetzmaske |
| 0x0009 .. 0x000E | SHAR | 6 Byte | eigene MAC-Adresse (Source Hardware Address) |
| 0x000F .. 0x0012 | SIPR | 4 Byte | eigene IP-Adresse (Source IP) |
| 0x0017 | IR | 1 Byte | Interrupt-Sammelregister (welcher Socket meldet?) |
| 0x0039 | VERSIONR | 1 Byte | Chipkennung, fest 0x04 – der "Lebt der Chip?"-Check |

Dann die **Socket-0-Register** (BSB = 1). Für Socket n liegen dieselben Register im
Block n*4 + 1; die Offsets innerhalb des Blocks sind für alle Sockets gleich:

| Offset | Name | Breite | Bedeutung |
|---|---|---|---|
| 0x00 | Sn_MR | 1 Byte | Socket-Modus: 0x01 = TCP, 0x02 = UDP |
| 0x01 | Sn_CR | 1 Byte | Kommando (siehe Tabelle unten) – self-clearing nach Ausführung |
| 0x02 | Sn_IR | 1 Byte | Socket-Interrupt: CON, DISCON, RECV, TIMEOUT, SEND_OK |
| 0x03 | Sn_SR | 1 Byte | Socket-Status (siehe Tabelle unten) |
| 0x04 .. 0x05 | Sn_PORT | 2 Byte | eigener Port (Server-Listen-Port bzw. Quell-Port) |
| 0x20 .. 0x21 | Sn_TX_FSR | 2 Byte | freier Platz im TX-Puffer (Free Size), nur lesen |
| 0x22 .. 0x23 | Sn_TX_RD | 2 Byte | Lesezeiger des TX-Puffers (vom Chip gepflegt) |
| 0x24 .. 0x25 | Sn_TX_WR | 2 Byte | Schreibzeiger des TX-Puffers (Treiber erhöht ihn) |
| 0x26 .. 0x27 | Sn_RX_RSR | 2 Byte | Anzahl empfangener, noch ungelesener Bytes |
| 0x28 .. 0x29 | Sn_RX_RD | 2 Byte | Lesezeiger des RX-Puffers (Treiber erhöht ihn) |

Die **Kommandos** (Sn_CR) – der Treiber schreibt einen Wert, der Chip führt ihn aus
und setzt Sn_CR danach selbst auf 0 zurück:

| Wert | Kommando | Wirkung |
|---|---|---|
| 0x01 | OPEN | Socket im gewählten Modus (Sn_MR) öffnen |
| 0x02 | LISTEN | als TCP-Server auf eingehende Verbindung warten |
| 0x04 | CONNECT | als TCP-Client zur Gegenstelle verbinden |
| 0x08 | DISCON | TCP-Verbindung ordentlich beenden (FIN) |
| 0x10 | CLOSE | Socket sofort schließen |
| 0x20 | SEND | Inhalt des TX-Puffers bis Sn_TX_WR absenden |
| 0x40 | RECV | gelesene RX-Bytes quittieren (Sn_RX_RD wirksam machen) |

Die wichtigsten **Statuswerte** (Sn_SR) – daran erkennt der Treiber, wo die
Verbindung gerade steht:

| Wert | Status | Bedeutung |
|---|---|---|
| 0x00 | SOCK_CLOSED | Socket zu (Ausgangszustand) |
| 0x13 | SOCK_INIT | nach OPEN im TCP-Modus, bereit für LISTEN/CONNECT |
| 0x14 | SOCK_LISTEN | Server wartet auf eingehende Verbindung |
| 0x17 | SOCK_ESTABLISHED | Verbindung steht – jetzt dürfen Daten fließen |

---

## WIZ.8 TCP-Server und TCP-Client

Der Unterschied zwischen Server und Client liegt nur in **einem** Kommando nach dem
OPEN – danach ist der Ablauf identisch (auf Sn_SR = SOCK_ESTABLISHED warten, dann
senden/empfangen).

**TCP-Server (lauscht, wartet auf einen Client):**

| Schritt | Register-Aktion | Warten bis |
|---|---|---|
| 1 | Sn_MR = 0x01 (TCP) | — |
| 2 | Sn_PORT = gewünschter Port (z.B. 5000) | — |
| 3 | Sn_CR = OPEN (0x01) | Sn_SR == SOCK_INIT (0x13) |
| 4 | Sn_CR = LISTEN (0x02) | Sn_SR == SOCK_LISTEN (0x14) |
| 5 | (passiv warten) | Sn_SR == SOCK_ESTABLISHED (0x17) |
| 6 | senden/empfangen | — |

**TCP-Client (baut die Verbindung aktiv auf):**

| Schritt | Register-Aktion | Warten bis |
|---|---|---|
| 1 | Sn_MR = 0x01 (TCP) | — |
| 2 | Sn_PORT = beliebiger Quell-Port | — |
| 3 | Sn_CR = OPEN (0x01) | Sn_SR == SOCK_INIT (0x13) |
| 4 | Ziel-IP (Sn_DIPR) und Ziel-Port (Sn_DPORT) setzen | — |
| 5 | Sn_CR = CONNECT (0x04) | Sn_SR == SOCK_ESTABLISHED (0x17) |
| 6 | senden/empfangen | — |

Das Pollen auf Sn_SR ist hier der Dreh- und Angelpunkt. Wichtig ist – wie schon im
E4-Kapitel am Webserver gelernt – dass man nicht blind auf **einen** flüchtigen
Zwischenzustand wartet, sondern robust prüft: "Ziel erreicht oder weitergefallen?".
Eine gute Schleife bricht auch bei SOCK_CLOSED ab (die Gegenstelle hat abgelehnt oder
getrennt), statt ewig zu hängen.

---

## WIZ.9 Die Puffer-Ringverwaltung (Sn_TX_WR / Sn_RX_RD)

Jeder Socket hat einen **TX-** und einen **RX-Puffer** (standardmäßig je 2 KB), die als
**Ringpuffer** arbeiten. Der Treiber adressiert sie aber trotzdem mit einfachen,
stetig steigenden 16-Bit-Zeigern – der Chip faltet die Adresse selbst in den Ring
(Maskierung mit der Puffergröße). Man muss den Umbruch also nicht von Hand rechnen.

**Senden (TX):**

```
1. Sn_TX_FSR lesen  -> genug freier Platz fuer 'len' Byte? (sonst warten)
2. Sn_TX_WR lesen   -> aktueller Schreibzeiger
3. Nutzdaten in den TX-Puffer (BSB=2) ab diesem Zeiger schreiben
4. Sn_TX_WR = alter Wert + len   (Zeiger weiterruecken)
5. Sn_CR = SEND                  -> Chip sendet alles bis zum neuen Sn_TX_WR
6. (optional) auf Sn_IR Bit SEND_OK warten
```

**Empfangen (RX):**

```
1. Sn_RX_RSR lesen  -> wie viele Bytes liegen bereit? (0 -> nichts tun)
2. Sn_RX_RD lesen   -> aktueller Lesezeiger
3. Nutzdaten aus dem RX-Puffer (BSB=3) ab diesem Zeiger lesen
4. Sn_RX_RD = alter Wert + gelesene Laenge
5. Sn_CR = RECV     -> quittieren; erst jetzt gibt der Chip den Platz frei
```

Der häufigste Anfängerfehler ist, Schritt 4 oder das RECV/SEND-Kommando zu vergessen:
Dann bleibt der Zeiger stehen, der Chip meint, es sei nichts passiert, und der Puffer
läuft scheinbar nie leer bzw. voll. Weil der Chip die Ringfaltung selbst macht, ist
die ganze Arithmetik erfreulich simpel: immer nur "alter Zeiger + Länge", nie ein
Modulo im Treiber.

---

## WIZ.10 Größeres Beispiel: TCP-Echo-Server (kommentiert)

Das folgende Beispiel baut auf `w5500_rw`, `w1` und `r1` aus den Abschnitten WIZ.4
und WIZ.6 auf und setzt alles zusammen: zuerst die **Netzwerkidentität** (MAC, IP,
Maske, Gateway) in den Common-Block, dann ein **TCP-Server auf Port 5000**, der jedes
empfangene Byte zurückschickt (Echo).

```c
// --- Common-Block: Netzwerkidentitaet setzen (einmal beim Start) ---
static void w5500_netconfig(void){
    unsigned char mac[6] = {0x00,0x08,0xDC,0x11,0x22,0x33}; // OUI 00:08:DC = WIZnet
    unsigned char ip [4] = {192,168,1,50};
    unsigned char sub[4] = {255,255,255,0};
    unsigned char gw [4] = {192,168,1,1};
    w5500_rw(0, 0x0009, 1, mac, 6);   // SHAR  = eigene MAC
    w5500_rw(0, 0x000F, 1, ip , 4);   // SIPR  = eigene IP
    w5500_rw(0, 0x0005, 1, sub, 4);   // SUBR  = Subnetzmaske
    w5500_rw(0, 0x0001, 1, gw , 4);   // GAR   = Gateway
}

// --- 16-Bit-Register lesen (hi/lo), z.B. fuer RSR/WR/RD ---
static unsigned r16(unsigned bsb, unsigned a){
    return (r1(bsb,a) << 8) | r1(bsb,a+1);
}
static void w16(unsigned bsb, unsigned a, unsigned v){
    w1(bsb,a, (v>>8)&0xFF); w1(bsb,a+1, v&0xFF);
}

// --- TCP-Server oeffnen und auf eine Verbindung warten ---
static int tcp_listen(unsigned port){
    w1(1, 0x0000, 0x01);                       // Sn_MR = TCP
    w16(1, 0x0004, port);                      // Sn_PORT = Listen-Port
    w1(1, 0x0001, 0x01);                       // Sn_CR = OPEN
    while (r1(1,0x0003) != 0x13){}             // warten: SOCK_INIT
    w1(1, 0x0001, 0x02);                       // Sn_CR = LISTEN
    while (r1(1,0x0003) != 0x14){}             // warten: SOCK_LISTEN
    for(;;){                                   // auf Client warten, robust:
        unsigned s = r1(1,0x0003);
        if (s == 0x17) return 1;               // SOCK_ESTABLISHED -> Verbindung steht
        if (s == 0x00) return 0;               // SOCK_CLOSED -> abgebrochen
    }
}

// --- Einmal empfangen und unveraendert zuruecksenden (Echo) ---
static void tcp_echo_once(void){
    unsigned rsr = r16(1, 0x0026);             // Sn_RX_RSR: wie viele Bytes?
    if (rsr == 0) return;                      // nichts empfangen
    if (rsr > 256) rsr = 256;                  // Beispielpuffer begrenzen

    unsigned char buf[256];
    unsigned rd = r16(1, 0x0028);              // Sn_RX_RD: Lesezeiger
    w5500_rw(3, rd, 0, buf, rsr);              // aus RX-Puffer (BSB=3) lesen
    w16(1, 0x0028, rd + rsr);                  // Sn_RX_RD weiterruecken
    w1 (1, 0x0001, 0x40);                      // Sn_CR = RECV -> quittieren

    unsigned wr = r16(1, 0x0024);              // Sn_TX_WR: Schreibzeiger
    w5500_rw(2, wr, 1, buf, rsr);              // in TX-Puffer (BSB=2) schreiben
    w16(1, 0x0024, wr + rsr);                  // Sn_TX_WR weiterruecken
    w1 (1, 0x0001, 0x20);                      // Sn_CR = SEND -> absenden
}

// --- Zusammengesetzt ---
void echo_server(void){
    w5500_netconfig();                         // Identitaet setzen
    if (!tcp_listen(5000)) return;             // Server auf Port 5000
    for(;;){                                    // solange verbunden: echoen
        if (r1(1,0x0003) != 0x17) break;       // Verbindung weg -> raus
        tcp_echo_once();
    }
    w1(1, 0x0001, 0x08);                       // Sn_CR = DISCON (sauber trennen)
}
```

Dieses Beispiel enthält alle vier Bausteine der vorigen Abschnitte zusammen: die
Common-Register (Identität), den Server-Ablauf (OPEN/LISTEN, Pollen auf
ESTABLISHED), die Ringpuffer-Zeiger (Sn_RX_RD/Sn_TX_WR mit "alter Wert + Länge") und
die Kommandos RECV/SEND/DISCON. Am echten Modul verbindet man sich z.B. mit
`nc 192.168.1.50 5000` und sieht jede getippte Zeile sofort zurückkommen.

---

## WIZ.11 Ehrliche Grenze und Ausblick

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
