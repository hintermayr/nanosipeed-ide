# E4 – Ethernet & TCP/IP: eine ausführliche Einführung

Bisher sprach unser RISC-V nur über UART mit der Außenwelt. Jetzt geben wir ihm
einen **Netzwerkanschluss**: eine Ethernet-Buchse, eine IP-Adresse, und am Ende
einen **kleinen Webserver**, den man vom Browser aus aufrufen kann. Dieses Kapitel
erklärt von Grund auf, *wie* Netzwerke funktionieren – vom einzelnen Kabel-Bit bis
zur HTTP-Antwort – und *wie* wir das mit überschaubarer Hardware erreichen.

> **Roter Faden:** Wir bauen die Erklärung Schicht für Schicht von unten nach oben
> auf (Kabel → Ethernet → IP → TCP → HTTP). Jede Schicht fügt einen „Umschlag"
> hinzu. Wer das Prinzip der Umschläge verstanden hat, versteht das ganze Internet.

## E4.1 Warum Netzwerke in Schichten denken?

Ein Netzwerk muss sehr viele Probleme gleichzeitig lösen: elektrische Signale auf
Kabeln, die Frage „welches Gerät ist gemeint?", den Weg über mehrere Router, den
Umgang mit verlorenen Paketen und schließlich die eigentliche Anwendung (Web,
E-Mail, …). Würde man all das in *einem* Programm erschlagen, wäre es unwartbar.

Deshalb zerlegt man die Aufgabe in **Schichten**. Jede Schicht:
- erfüllt genau eine Teilaufgabe,
- bietet der Schicht darüber einen einfachen Dienst an,
- und nutzt die Schicht darunter, ohne deren Interna zu kennen.

Es gibt zwei gängige Modelle: das **OSI-Modell** (7 Schichten, didaktisch) und das
**TCP/IP-Modell** (4 Schichten, das real benutzte). Wir arbeiten mit TCP/IP, nennen
aber die OSI-Nummern dazu, weil man sie überall hört („Layer 2", „Layer 7").

```mermaid
flowchart TB
    subgraph TCPIP["TCP/IP-Modell (real)"]
        A4["Anwendung<br/>HTTP, DNS, SSH"]
        A3["Transport<br/>TCP, UDP"]
        A2["Internet<br/>IP, ICMP"]
        A1["Netzzugang<br/>Ethernet, WLAN"]
    end
    A4 --> A3 --> A2 --> A1
    A1 -. "entspricht OSI 1+2" .-> A2
```

| TCP/IP-Schicht | OSI | Einheit | Adresse | Beispiel |
|---|---|---|---|---|
| Anwendung | 5–7 | Nachricht | – | HTTP, DNS, SSH |
| Transport | 4 | Segment | Portnummer | TCP, UDP |
| Internet | 3 | Paket | IP-Adresse | IPv4, ICMP |
| Netzzugang | 1–2 | Rahmen (Frame) | MAC-Adresse | Ethernet |

## E4.2 Das Umschlag-Prinzip (Kapselung)

Wenn unser Webserver „Hallo" senden will, wandert diese Nutzlast von oben nach
unten durch die Schichten. Jede Schicht packt einen eigenen **Header** davor (und
Ethernet zusätzlich einen Prüfwert dahinter). Das nennt man **Kapselung**:

```
            [ HTTP-Daten "Hallo"                                   ]
       [ TCP-Header | HTTP-Daten                                   ]
   [ IP-Header | TCP-Header | HTTP-Daten                           ]
[ Eth-Header | IP-Header | TCP-Header | HTTP-Daten | Eth-CRC       ]
 \__________________________ geht aufs Kabel _____________________/
```

Beim Empfänger läuft es umgekehrt: Ethernet entfernt seinen Header, reicht den Rest
an IP, IP an TCP, TCP an die Anwendung. Jede Schicht „liest nur ihren eigenen
Umschlag". Genau dieses Prinzip erlaubt es, dass ein W5500 die unteren drei
Umschläge komplett in Hardware erledigt und uns nur noch die Nutzlast übergibt.

## E4.3 Schicht 1/2: Ethernet

### Physik

Klassisches Ethernet über Twisted-Pair (100BASE-TX) nutzt zwei Adernpaare, je eines
pro Richtung, mit differenzieller Signalübertragung. Ein Baustein namens **PHY**
(Physical Layer Transceiver) wandelt zwischen den Bits der Digitalwelt und den
Spannungspegeln auf dem Kabel. Der PHY kümmert sich um Taktrückgewinnung,
Leitungscodierung (MLT-3/4B5B bei 100 MBit), Auto-Negotiation (Geschwindigkeit,
Voll-/Halbduplex) und die galvanische Trennung über einen kleinen Übertrager in der
RJ45-Buchse.

> **Wichtig für unser Projekt:** Einen PHY selbst zu bauen ist im FPGA praktisch
> nicht möglich (analoge Hochfrequenztechnik). Deshalb nehmen wir ein fertiges
> Modul – das WIZnet W5500 – das PHY **und** die darüberliegenden Schichten enthält
> (siehe E4.9).

### Der Ethernet-II-Rahmen

Auf Schicht 2 werden Daten in **Rahmen** (Frames) verpackt. Der heute übliche
Ethernet-II-Rahmen sieht so aus:

```
 Präambel(7) SFD(1) | Ziel-MAC(6) | Quell-MAC(6) | Typ(2) | Nutzlast(46..1500) | FCS/CRC(4)
 \___ Taktsync ___/   \________ vom W5500 verwaltet ________/                    \_ Prüfsumme _/
```

- **MAC-Adresse:** 48 Bit, meist als `00:08:DC:01:02:03` geschrieben. Die oberen
  24 Bit (OUI) gehören einem Hersteller; `00:08:DC` ist WIZnet. Sie ist (anders als
  die IP) an die Hardware gebunden und gilt **nur im lokalen Netz**.
- **Typ-Feld:** `0x0800` = darin steckt ein IPv4-Paket, `0x0806` = ARP.
- **FCS:** eine CRC-32 über den Rahmen; defekte Rahmen werden verworfen.

### Switch vs. Hub, Broadcast-Domäne

Ein **Switch** merkt sich, hinter welchem Port welche MAC sitzt, und leitet Rahmen
gezielt weiter. Eine **Broadcast-MAC** `FF:FF:FF:FF:FF:FF` erreicht alle Geräte im
selben lokalen Netz – das braucht ARP (nächster Abschnitt).

## E4.4 Wer hat welche MAC? – ARP

IP-Software denkt in IP-Adressen (`192.168.1.50`), Ethernet aber in MAC-Adressen.
Die Brücke schlägt **ARP** (Address Resolution Protocol):

```mermaid
sequenceDiagram
    participant A as PC 192.168.1.10
    participant N as Netz (Broadcast)
    participant B as RISC-V 192.168.1.50
    A->>N: ARP-Request "Wer hat 192.168.1.50?" (an FF:FF:FF:FF:FF:FF)
    B->>A: ARP-Reply "Ich – meine MAC ist 00:08:DC:01:02:03"
    Note over A,B: Beide tragen die Zuordnung in ihren ARP-Cache ein
```

Danach kann der PC IP-Pakete an unsere MAC adressieren. Auch das erledigt das W5500
selbständig – wir setzen nur einmal unsere MAC und IP.

## E4.5 Schicht 3: IP – Adressen, Netzmaske, Gateway

### IPv4-Adressen

Eine IPv4-Adresse ist 32 Bit groß, geschrieben als vier Dezimal-Oktette:
`192.168.1.50`. Sie zerfällt in einen **Netz-** und einen **Host-Anteil**. Die
Grenze bestimmt die **Netzmaske**:

```
 IP     192.168.1.50   = 11000000.10101000.00000001.00110010
 Maske  255.255.255.0  = 11111111.11111111.11111111.00000000
                          \_________ Netz _________/\_ Host _/
 Netz   192.168.1.0      (alle Host-Bits 0)
 Broadcast 192.168.1.255 (alle Host-Bits 1)
```

Mit `/24` (= 255.255.255.0) hat man 254 nutzbare Hosts (`.1` bis `.254`). Geräte im
selben Netz erreichen sich direkt über Ethernet/ARP.

### Gateway und Routing

Soll ein Paket in ein **anderes** Netz (z. B. ins Internet), schickt der Host es an
das **Standard-Gateway** (den Router, meist `192.168.1.1`). Der Router entscheidet
anhand seiner Routing-Tabelle, wohin es weitergeht. Entscheidungslogik des Senders:

```mermaid
flowchart TD
    S["Ziel-IP bestimmen"] --> Q{"Ziel im eigenen<br/>Netz? (IP & Maske)"}
    Q -->|ja| L["direkt: ARP nach Ziel-MAC, senden"]
    Q -->|nein| G["an Gateway-MAC senden<br/>(Router routet weiter)"]
```

Deshalb braucht unser Webserver drei Einstellungen: **IP**, **Netzmaske** und
**Gateway** – genau die drei, die `web_demo.c` in die W5500-Register `SIPR`, `SUBR`
und `GAR` schreibt.

### Der IPv4-Header (gekürzt)

```
 Version|IHL | DSCP/ECN | Gesamtlänge | ID | Flags/Fragment-Offset
 TTL | Protokoll(6=TCP,17=UDP,1=ICMP) | Header-Prüfsumme
 Quell-IP (4) | Ziel-IP (4) | [Optionen] | Daten...
```

- **TTL** (Time To Live): jeder Router zählt sie herunter; bei 0 wird das Paket
  verworfen (verhindert Endlosschleifen). `ping`/`traceroute` nutzen das.
- **Protokoll:** sagt, was in der Nutzlast steckt (TCP/UDP/ICMP).

### DHCP – die IP automatisch beziehen

Bisher haben wir IP, Maske und Gateway **fest** eingetragen (statische Konfiguration).
Im Heim- und Büronetz macht das meist ein Server automatisch: **DHCP** (Dynamic Host
Configuration Protocol). Die Grundidee ist ein kurzer Vier-Schritt-Dialog, oft mit
dem Merkwort **DORA**:

| Schritt | Name | Richtung | Inhalt |
|---|---|---|---|
| 1 | DISCOVER | Client -> Broadcast | "Ist ein DHCP-Server da? Ich habe noch keine IP." |
| 2 | OFFER | Server -> Client | "Hier ist ein Angebot: IP 192.168.1.50, Maske, Gateway, Lease-Dauer." |
| 3 | REQUEST | Client -> Broadcast | "Ich nehme dieses Angebot (von diesem Server)." |
| 4 | ACK | Server -> Client | "Bestätigt, die IP gehört dir für die Lease-Zeit." |

DHCP läuft über **UDP** (Client-Port 68, Server-Port 67) und nutzt anfangs
Broadcast, weil der Client ja noch keine eigene IP hat. Die zugeteilte Adresse gilt
nur für eine **Lease-Dauer** und muss vorher erneuert werden.

> **Für unser Projekt:** Der W5500 erledigt ARP, IP und ICMP selbst, aber **DHCP
> nicht** – das ist ein Anwendungsprotokoll und müsste im Treiber nachgebaut werden
> (UDP-Socket öffnen, DORA-Pakete von Hand bauen). Für ein Laborgerät ist eine
> **feste IP** darum einfacher und völlig ausreichend; DHCP ist ein möglicher
> späterer Komfort, kein Muss.

### MTU und Fragmentierung

Ein Ethernet-Rahmen trägt höchstens **1500 Byte** Nutzlast – das ist die **MTU**
(Maximum Transmission Unit). Passt ein IP-Paket nicht hinein, muss es **fragmentiert**
(zerstückelt) und beim Empfänger wieder zusammengesetzt werden; dafür dienen die
Felder ID, Flags und Fragment-Offset im IP-Header. Fragmentierung ist langsam und
fehleranfällig, deshalb vermeidet man sie: TCP handelt beim Verbindungsaufbau eine
**MSS** (Maximum Segment Size) aus – typisch 1460 Byte (1500 MTU minus 20 Byte
IP- minus 20 Byte TCP-Header) – und schneidet seinen Byte-Strom von vornherein so zu,
dass jedes Segment in genau einen Rahmen passt.

| Begriff | Wert (typisch) | Was er begrenzt |
|---|---|---|
| MTU | 1500 Byte | Nutzlast eines Ethernet-Rahmens (IP-Paket) |
| MSS | 1460 Byte | TCP-Nutzlast pro Segment (MTU minus IP- und TCP-Header) |
| Jumbo-Frames | bis ~9000 Byte | nur in speziellen LANs, nicht allgemein |

> **Bezug zum W5500:** Dessen 2-KB-Socketpuffer und der interne Stack sorgen selbst
> dafür, dass abgehende Daten in MSS-große Segmente zerlegt werden. Wir schieben nur
> einen Byte-Strom in den TX-Puffer; die Aufteilung auf Rahmen macht der Chip.

## E4.6 ICMP – „ping" und Fehlermeldungen

**ICMP** transportiert Steuer- und Fehlernachrichten. Am bekanntesten ist
`ping` (Echo-Request/Echo-Reply): Erreichbarkeit und Laufzeit prüfen. Erhält man
„Destination unreachable" oder „Time exceeded", stammt das ebenfalls von ICMP. Das
W5500 beantwortet Pings automatisch, sobald eine IP gesetzt ist – ein praktischer
erster Test (`ping 192.168.1.50`), noch bevor ein einziger Socket offen ist.

## E4.7 Schicht 4: UDP und TCP

Die Internet-Schicht liefert Pakete **ohne Garantie** aus: sie können verloren
gehen, sich überholen oder doppelt ankommen. Die Transportschicht repariert das –
auf zwei grundverschiedene Arten.

### Ports

Beide nutzen **Portnummern** (16 Bit), um mehrere Gespräche auf einem Host zu
unterscheiden. Ein Webserver lauscht per Konvention auf **Port 80** (HTTP) bzw.
**443** (HTTPS). Eine Verbindung ist eindeutig durch das **Vier-Tupel**
(Quell-IP, Quell-Port, Ziel-IP, Ziel-Port) bestimmt.

### UDP – schnell und verbindungslos

UDP fügt nur Quell-/Ziel-Port, Länge und Prüfsumme hinzu – sonst nichts. Kein
Verbindungsaufbau, keine Wiederholung, keine Reihenfolge. Ideal für DNS, Zeit (NTP),
Audio/Video, wo Tempo vor Vollständigkeit geht.

```
 UDP-Header: Quell-Port(2) | Ziel-Port(2) | Länge(2) | Prüfsumme(2) | Daten...
```

### TCP – zuverlässig und verbindungsorientiert

TCP macht aus dem unzuverlässigen Paketdienst einen **zuverlässigen Byte-Strom**:

- **Sequenznummern** nummerieren jedes Byte → Reihenfolge und Doppelerkennung.
- **ACKs** bestätigen empfangene Bytes → verlorene werden erneut gesendet.
- **Fenster (Window)** steuert, wie viele Daten unbestätigt unterwegs sein dürfen
  → Flusskontrolle.
- **Prüfsumme** sichert die Daten.

```
 TCP-Header: Quell-Port | Ziel-Port | Sequenznr(4) | ACK-Nr(4)
             DataOffset|Flags(SYN,ACK,FIN,RST,PSH,URG) | Window | Prüfsumme | Urg
```

### Der Drei-Wege-Handschlag

Bevor Daten fließen, handeln beide Seiten Sequenznummern aus:

```mermaid
sequenceDiagram
    participant C as Client (Browser)
    participant S as Server (unser RISC-V)
    C->>S: SYN (seq=x)
    S->>C: SYN, ACK (seq=y, ack=x+1)
    C->>S: ACK (ack=y+1)
    Note over C,S: Verbindung ESTABLISHED – jetzt fließen HTTP-Daten
    C->>S: PSH "GET / HTTP/1.1 ..."
    S->>C: PSH "HTTP/1.1 200 OK ..."
    C->>S: FIN
    S->>C: FIN, ACK
    Note over C,S: Verbindung geschlossen
```

Diese Zustände – LISTEN, SYN-RECEIVED, ESTABLISHED, CLOSE-WAIT, … – verwaltet beim
W5500 der Baustein selbst. In unserem Treiber sehen wir sie im Register `Sn_SR`
wieder (E4.10).

### Prüfsummen – jede Schicht sichert ihren Teil

Damit kaputte Daten auffallen, trägt fast jede Schicht eine eigene **Prüfsumme**:

| Schicht | Prüfsumme | Deckt ab | Wer rechnet sie |
|---|---|---|---|
| Ethernet | FCS (CRC-32) | ganzer Rahmen | MAC/PHY in Hardware |
| IP | Header-Prüfsumme (16 Bit) | nur den IP-Header | IP-Stack |
| UDP/TCP | Prüfsumme (16 Bit) | Header + Daten + "Pseudo-Header" | Transport-Stack |

Die **IP-Prüfsumme** schützt nur den Kopf, nicht die Daten – dafür sind Transport und
Ethernet zuständig. TCP und UDP beziehen in ihre Prüfsumme zusätzlich einen
**Pseudo-Header** (Quell-IP, Ziel-IP, Protokoll, Länge) ein; so fällt auch ein
fehlgeleitetes Paket auf, dessen Nutzdaten selbst intakt wären. Das Verfahren ist das
**Einerkomplement der 16-Bit-Wortsumme**: alle 16-Bit-Wörter aufaddieren, Überträge
zurückaddieren, Ergebnis invertieren – bewusst einfach, weil es millionenfach pro
Sekunde laufen muss.

> **Bezug zum W5500:** Alle drei Prüfsummen rechnet der Chip selbst – beim Senden
> erzeugt er sie, beim Empfangen prüft er sie und verwirft Defektes stillschweigend.
> Unser Treiber sieht nie eine Prüfsumme. Nur wer (siehe Kapitel E5) einen eigenen
> Stack in Software baut, muss das Einerkomplement selbst programmieren.

### Byte-Reihenfolge: "Network Byte Order"

Multibyte-Zahlen in allen Internet-Headern (Ports, Längen, Sequenznummern,
IP-Adressen) stehen in **Big-Endian**: das höchstwertige Byte zuerst. Das nennt man
**Network Byte Order**. Viele CPUs – auch unser RISC-V – arbeiten intern dagegen in
**Little-Endian** (niederwertiges Byte zuerst). Wer Header von Hand baut oder liest,
muss darum umsortieren:

```
 Port 5000 = 0x1388
   Little-Endian im Speicher der CPU:   88 13
   Network Byte Order auf dem Kabel:    13 88   <- High-Byte zuerst
```

In klassischen Socket-Programmen erledigen das die Makros `htons`/`htonl` (host to
network, short/long) und zurück `ntohs`/`ntohl`.

> **Bezug zum W5500:** Unser Treiber schreibt 16-Bit-Register wie `Sn_PORT` oder
> `Sn_TX_WR` ohnehin **byteweise high-vor-low** (siehe `w16`-Helfer im WIZnet-Kapitel)
> – damit treffen wir die Network Byte Order automatisch, ohne `htons` zu brauchen.
> Genau deshalb steht in den Treibern immer erst das High-, dann das Low-Byte.

## E4.8 Schicht 7: HTTP

**HTTP** ist ein textbasiertes Anfrage/Antwort-Protokoll. Eine Anfrage:

```
GET / HTTP/1.1
Host: w5500

```

(Leerzeile = Ende der Kopfzeilen.) Die Antwort unseres Servers:

```
HTTP/1.1 200 OK
Content-Type: text/html
Connection: close
Content-Length: 217

<html>...</html>
```

- **Statuszeile** mit Code: `200 OK`, `404 Not Found`, `500 …`.
- **Kopfzeilen**: `Content-Type` (MIME-Typ), `Content-Length` (Bytezahl des
  Rumpfs), `Connection: close` (Server schließt nach der Antwort).
- **Leerzeile**, dann der **Rumpf** (unsere HTML-Seite).

Genau diese Antwort baut `build_response()` in `web_demo.c` Byte für Byte zusammen –
inklusive korrekt berechneter `Content-Length`.

## E4.9 Die Hardware: WIZnet W5500

### Warum ein Offload-Chip?

Ein vollständiger TCP/IP-Stack in Software (wie lwIP) braucht Treiber für einen
Ethernet-MAC, einige zehn KB Code und sorgfältiges Puffermanagement. Für unseren
kleinen RISC-V mit 8 MB RAM ist das machbar, aber aufwändig – und wir müssten
trotzdem einen MAC+PHY im FPGA haben. Das **W5500** dreht den Spieß um: Es enthält

- den **PHY** (RJ45, 10/100 MBit, Auto-Negotiation),
- den **Ethernet-MAC**,
- und einen **kompletten TCP/IP-Stack in Hardware** (ARP, IP, ICMP, UDP, TCP) für
  bis zu **8 gleichzeitige Sockets**, mit 16 KB TX- und 16 KB RX-Puffer.

Wir sprechen es nur über **SPI** an. Für uns reduziert sich „Netzwerk" damit auf:
Register setzen, Socket öffnen, Bytes schieben.

Man kann das Schichtenmodell aus E4.1 direkt darauf abbilden – es zeigt genau, wo die
Trennlinie zwischen Chip und eigenem Code liegt:

| TCP/IP-Schicht | Wer erledigt es | Konkret |
|---|---|---|
| Physik + Ethernet (1–2) | **W5500-Hardware** | PHY, MAC, FCS/CRC-32, MAC-Adresse (SHAR) |
| ARP, IP, ICMP (3) | **W5500-Hardware** | ARP-Cache, IP-Routing über Gateway, Ping-Antwort |
| UDP, TCP (4) | **W5500-Hardware** | Handshake, Sequenz/ACK, Fenster, Prüfsummen, Ringpuffer |
| DHCP (Hilfsprotokoll) | **unser Code** (optional) | sonst feste IP in SIPR/SUBR/GAR |
| Anwendung, z.B. HTTP (5–7) | **unser Code** | Anfrage lesen, Antwort bauen, über Socket schieben |

Alles unterhalb der Anwendungsschicht steckt also im Chip – deshalb ist unser Treiber
so kurz. Alles, was unsere Firmware noch tun muss, ist die oberste Zeile: die
Anwendungsdaten formen und durch den Socket schieben. (Die untere DHCP-Zeile bleibt
optional, weil wir mit fester IP arbeiten – siehe E4.5.)

```mermaid
flowchart LR
    subgraph FPGA["Tang Nano 20K (eigener RISC-V)"]
        CPU["RISC-V-Kern"] --> EMAC["eth_mac<br/>(SPI-Master)"]
    end
    EMAC -- "SCK/MOSI/MISO/CS" --> W["W5500<br/>PHY + MAC + TCP/IP"]
    W -- "RJ45" --> NET(("LAN / Router"))
```

### Das SPI-Rahmenformat des W5500

Jeder Zugriff ist ein SPI-Rahmen aus **2 Adressbytes + 1 Kontrollbyte + N
Datenbytes**, während CS (Chip-Select) die ganze Zeit aktiv (low) bleibt:

```
  | Adresse[15:8] | Adresse[7:0] | Kontrolle | Daten0 | Daten1 | ... |
                                   \_ BSB(5) | RW(1) | OM(2) _/
```

- **BSB** (Block Select Bits, 5 Bit): wählt den **Block**:
  `0` = Common-Register, `1` = Socket-0-Register, `2` = Socket-0-TX-Puffer,
  `3` = Socket-0-RX-Puffer. (Socket *n*: `n·4 + {1,2,3}`.)
- **RW**: 1 = schreiben, 0 = lesen.
- **OM** = `00`: Variable Data Length Mode – beliebig viele Datenbytes, die
  Adresse zählt pro Byte automatisch hoch. Dadurch liest/schreibt man einen ganzen
  512- oder 1460-Byte-Block in **einem** Rahmen.

### Wichtige Register

```
 Common:  MR(0x0000)  GAR(0x0001..04 Gateway)  SUBR(0x0005..08 Maske)
          SHAR(0x0009..0E MAC)  SIPR(0x000F..12 eigene IP)  VERSIONR(0x0039=0x04)
 Socket0: Sn_MR(0x00 Modus TCP/UDP)  Sn_CR(0x01 Kommando)  Sn_SR(0x03 Status)
          Sn_PORT(0x04..05)  Sn_TX_WR(0x24..25)  Sn_RX_RSR(0x26..27)  Sn_RX_RD(0x28..29)
```

Kommandos (`Sn_CR`): `OPEN=0x01`, `LISTEN=0x02`, `CONNECT=0x04`, `DISCON=0x08`,
`CLOSE=0x10`, `SEND=0x20`, `RECV=0x40`. Statuscodes (`Sn_SR`): `CLOSED=0x00`,
`INIT=0x13`, `LISTEN=0x14`, `ESTABLISHED=0x17`.

## E4.10 Unsere Hardware-Seite: `eth_mac.v`

`eth_mac.v` ist ein schlanker **SPI-Master** (Modus 0, MSB zuerst), memory-mapped
auf `0x02005000`. Er gibt der CPU nur drei Register:

| Offset | Name | Schreiben | Lesen |
|---|---|---|---|
| `0x00` | DATA | startet eine 8-Bit-Übertragung des Bytes | zuletzt empfangenes Byte |
| `0x04` | CS | Bit0 = 1 → CS aktiv (low), 0 → CS inaktiv | – |
| `0x08` | STAT | – | Bit0 = busy |

Die CPU steuert CS also selbst und schiebt die Rahmen-Bytes einzeln durch. Der Kern
der Byte-Engine (identisch zum Prinzip bei SD/SPI) toggelt SCK im DIV-Takt und
tastet MISO an der steigenden Flanke ab:

```verilog
if (!eth_sck) begin
    eth_sck <= 1'b1; shreg <= {shreg[6:0], eth_miso};   // steigende Flanke: abtasten
end else begin
    eth_sck <= 1'b0;
    if (bbit == 4'd1) begin brun<=0; rxb<=shreg; busy<=0; end
    else begin bbit<=bbit-1; eth_mosi<=shreg[7]; end     // fallende Flanke: ausgeben
end
```

## E4.11 Der Webserver: `web_demo.c` Schritt für Schritt

Die Treiberfunktionen setzen das Rahmenformat um. `wr`/`rd` übertragen einen ganzen
Block in einem Rahmen (CS low → Adresse → Kontrolle → Daten → CS high):

```c
static void wr(int bsb, unsigned a, const unsigned char*buf, unsigned n){
    cs(1);
    spi((a>>8)&0xFF); spi(a&0xFF); spi((bsb<<3)|(1<<2));   // Adresse + Kontrolle (RW=1)
    for(unsigned i=0;i<n;i++) spi(buf[i]);
    cs(0);
}
```

Der Ablauf des Servers als Zustandsmaschine:

```mermaid
stateDiagram-v2
    [*] --> Pruefen
    Pruefen --> Konfig: VERSIONR == 0x04
    Konfig --> Oeffnen: IP/Maske/GW/MAC gesetzt
    Oeffnen --> Lauschen: Sn_CR=OPEN, Sn_SR==INIT
    Lauschen --> Warten: Sn_CR=LISTEN, Sn_SR==LISTEN
    Warten --> Verbunden: Sn_SR==ESTABLISHED
    Verbunden --> Lesen: Sn_RX_RSR > 0
    Lesen --> Senden: Anfrage gelesen, Sn_CR=RECV
    Senden --> Schliessen: Antwort in TX, Sn_CR=SEND
    Schliessen --> [*]: Sn_CR=DISCON
```

Konkret in Code (gekürzt):

```c
if (rd8(BSB_COMMON, VERSIONR) != 0x04) { /* Fehler */ }
wr(BSB_COMMON, SIPR, ip, 4);           // 192.168.1.50
wr8 (BSB_S0_REG, Sn_MR, 0x01);         // TCP
wr16(BSB_S0_REG, Sn_PORT, 80);
wr8 (BSB_S0_REG, Sn_CR, CR_OPEN);   while(rd8(..,Sn_SR)!=SR_INIT){}
wr8 (BSB_S0_REG, Sn_CR, CR_LISTEN); while(rd8(..,Sn_SR)!=SR_LISTEN){}
while (rd8(BSB_S0_REG, Sn_SR) != SR_ESTAB){}   // auf Verbindung warten
/* Anfrage lesen: RX_RSR, RX_RD -> RX-Puffer; dann Sn_CR=RECV */
/* Antwort bauen und senden: in TX-Puffer, TX_WR erhöhen, Sn_CR=SEND */
wr8 (BSB_S0_REG, Sn_CR, CR_DISCON);
```

### Puffer-Zeiger richtig bedienen

Beim **Senden** liest man `Sn_TX_WR` (aktueller Schreibzeiger), schreibt die Daten
in den TX-Puffer-Block ab dieser Position, erhöht `Sn_TX_WR` um die Länge und löst
`SEND` aus. Beim **Empfangen** liest man `Sn_RX_RSR` (empfangene Bytezahl) und
`Sn_RX_RD`, liest aus dem RX-Puffer-Block, erhöht `Sn_RX_RD` und quittiert mit
`RECV`. Diese Zeiger-Arithmetik ist der häufigste Fehlerquell – im Buch-Code steht
sie vollständig und getestet.

## E4.12 In Simulation verifiziert

Damit wir den Webserver ohne echtes Modul testen können, gibt es `w5500_model.v` –
ein Verhaltensmodell, das das SPI-Rahmenformat, die Register und eine **simulierte
eingehende Verbindung** nachbildet. Es legt eine HTTP-GET-Anfrage in den RX-Puffer
und gibt alles, was der Server per `SEND` in den TX-Puffer schreibt, auf der Konsole
aus. Der Testlauf (`sim_web.sh`) zeigt:

```
W5500 VERSIONR = 0x4
Socket 0 lauscht auf Port 80 ... warte auf Verbindung.
Verbindung hergestellt!
--- HTTP-Anfrage (31 Byte) ---  GET / HTTP/1.1  Host: w5500
[W5500 TX 301 Byte]
HTTP/1.1 200 OK ... <html>...Hallo vom eigenen RISC-V!...</html>
HTTP-Antwort gesendet (301 Byte).  Verbindung geschlossen. FERTIG.
```

Ein subtiler, lehrreicher Fehler trat dabei auf: Das Modell schaltete nach `LISTEN`
zu schnell auf `ESTABLISHED`. Da ein einzelner Registerzugriff ~256 Takte dauert,
„verpasste" die Firmware den `LISTEN`-Zustand und hing in der Warteschleife. Lösung:
Die simulierte Verbindung wird erst angestoßen, **nachdem** der Host `Sn_SR` im
`LISTEN`-Zustand gelesen hat – realistischer, denn eine Verbindung ist ein externes
Ereignis. Merke: Warteschleifen auf einen *flüchtigen* Zustand sind heikel; besser
auf „Ziel erreicht **oder** weiter" prüfen.

## E4.13 Auf echter Hardware

1. W5500-Modul an die SPI-Pins (SCK/MOSI/MISO/CS) des Tang Nano 20K anschließen,
   `3V3` und `GND` verbinden, RJ45 ans LAN.
2. `eth_mac` in den Board-SoC einbinden (Adresse `0x02005000`, Pins im `.cst`
   zuweisen – gleiches Vorgehen wie bei SD/SPI in Kapitel S4).
3. Bitstream bauen und flashen, `web_demo` als Firmware laden.
4. Vom PC `ping 192.168.1.50`, dann im Browser `http://192.168.1.50/` öffnen.

> **Sicherheit:** Dies ist ein Lern-Webserver ohne TLS und ohne Eingabeprüfung.
> Er gehört ins lokale Labornetz, nicht ans offene Internet.

## E4.14 Zusammenfassung

- Netzwerke sind **geschichtet**; jede Schicht fügt einen Umschlag hinzu.
- **Ethernet/MAC** adressiert im lokalen Netz, **IP** über Netze hinweg, **TCP**
  macht daraus einen zuverlässigen Byte-Strom, **HTTP** ist die Anwendung.
- Das **W5500** erledigt die unteren vier Umschläge in Hardware; wir brauchen nur
  einen **SPI-Master** (`eth_mac.v`) und einen schlanken Treiber (`web_demo.c`).
- Alles ist in Simulation (`w5500_model.v`, `sim_web.sh`) **verifiziert**.

Im nächsten Kapitel (E5) vertiefen wir die **Socket-Programmierung** – das
Programmiermodell hinter all dem, vom W5500-Socket bis zu BSD-Sockets unter Linux.
