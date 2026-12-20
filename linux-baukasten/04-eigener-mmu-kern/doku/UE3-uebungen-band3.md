# UE3 – Übungen, Aufgaben und Lösungen (Band 3)

Dieses Übungskapitel fasst den Stoff von **Band 3 – „Ich baue die Schnittstellen für
meinen Prozessor und Linux"** zu durchgerechneten Aufgaben zusammen. Es ist zum
*Selbstprüfen* gedacht: Lies nur den **Aufgabe**-Block, nimm Papier (oder den Editor),
und klappe erst dann die **Lösung** darunter auf. Jede Lösung zeigt den **Rechenweg,
die Begründung oder den Code** – nicht bloß das Ergebnis.

Die Aufgaben sind nach Themen gruppiert, innerhalb jeder Gruppe von
**leicht → mittel → anspruchsvoll** sortiert. Die 💡-Hinweise verweisen auf das
Kapitel, in dem der Stoff ausführlich steht.

> **Die beiden Kryptoeinheiten im Speicher (für mehrere Aufgaben gebraucht).**
>
> | Einheit | Basis | Register (Offset) |
> |---|---|---|
> | SHA-256 | `0x02008000` | `BLOCK[0..15]` = `0x00..0x3C`, `INIT[0..7]` = `0x40..0x5C`, `CTRL` = `0x60`, `STATUS` = `0x64` (Bit0 busy, Bit1 done), `HASH[0..7]` = `0x80..0x9C` |
> | AES-128 | `0x02009000` | `KEY[0..3]` = `0x00..0x0C`, `BLOCK[0..3]` = `0x10..0x1C`, `CTRL` = `0x20`, `STATUS` = `0x24` (Bit0 busy, Bit1 done), `OUT[0..3]` = `0x30..0x3C` |

---

## Gruppe 1 – CAN und CANopen

💡 Stoff: [E1 – CAN/CANopen](E1-can-canopen.md),
[CANH – CAN-Hardware & CANopen](CANH-can-hardware-canopen.md),
[K3 – CANopen-Code](K3-code-canopen.md),
[V12 – CANopen-Flussdetail](V12-canopen-fluss-detail.md).

### A1 – Der CAN-Datenrahmen *(leicht)*

**Aufgabe.** Nenne die Felder eines CAN-2.0A-Datenrahmens in der richtigen
Reihenfolge und sage, wie viele Bits das ID-Feld und das DLC-Feld haben. Welcher
CRC wird verwendet, und mit welchem Generatorpolynom? Erkläre in einem Satz, wozu
**Bit-Stuffing** dient.

**Lösung.**

Reihenfolge der Felder eines Standard-Datenrahmens:

| Feld | Bits | Bedeutung |
|---|---|---|
| SOF | 1 | *Start of Frame*, eine dominante `0`, synchronisiert alle Knoten |
| Identifier (ID) | 11 | Nachrichten-ID, bestimmt zugleich die Priorität (kleiner = höher) |
| RTR | 1 | Remote-Bit (Daten- vs. Anforderungsrahmen) |
| Control (IDE, r0, DLC) | 6 | enthält **DLC** = 4 Bit, die Datenlänge 0..8 Byte angeben |
| Data | 0..64 | so viele Bytes, wie DLC sagt |
| CRC | 15 + 1 | 15-Bit-Prüfsumme + Delimiter |
| ACK | 1 + 1 | ACK-Slot + Delimiter |
| EOF | 7 | *End of Frame*, sieben rezessive Bits |

Der CRC ist eine **CRC-15** mit dem Generatorpolynom **`0x4599`**, also
`x¹⁵ + x¹⁴ + x¹⁰ + x⁸ + x⁷ + x⁴ + x³ + 1`.

**Bit-Stuffing:** Nach **fünf gleichen Bits** in Folge fügt der Sender automatisch
ein invertiertes Bit ein (und der Empfänger entfernt es wieder). So gibt es immer
genug Flanken für die Resynchronisation, obwohl CAN keine eigene Taktleitung hat.

### A2 – Eine COB-ID bestimmen *(mittel, konkret)*

**Aufgabe.** Ein CANopen-Knoten hat die Node-ID **5** (`0x05`). Gib die 11-Bit-COB-IDs
(in Hex) an für: (a) das **erste TPDO** dieses Knotens, (b) den **SDO-Request** an diesen
Knoten (Client → Server), (c) die **SDO-Response** dieses Knotens (Server → Client),
(d) das **Heartbeat** dieses Knotens, (e) die **NMT**-Nachricht an alle Knoten.

**Lösung.**

CANopen bildet die COB-ID aus einer **Funktionsbasis** plus der **Node-ID**
(Ausnahme: NMT ist immer `0x000` und adressiert über ein Datenbyte):

| Dienst | Basis | Rechnung | COB-ID |
|---|---|---|---|
| (a) TPDO1 | `0x180` | `0x180 + 5` | **`0x185`** |
| (b) SDO-Request (rx) | `0x600` | `0x600 + 5` | **`0x605`** |
| (c) SDO-Response (tx) | `0x580` | `0x580 + 5` | **`0x585`** |
| (d) Heartbeat | `0x700` | `0x700 + 5` | **`0x705`** |
| (e) NMT | `0x000` | — (Broadcast) | **`0x000`** |

Merkhilfe: `0x180` TPDO1, `0x200` RPDO1, `0x580` SDO-Antwort, `0x600` SDO-Frage,
`0x700` Heartbeat – jeweils `+ Node-ID`. Die NMT-Nachricht hat Priorität 0 (COB-ID
`0x000`), damit Start/Stopp des Netzes alles andere verdrängt.

### A3 – Einen SDO-Upload von Hand bauen + NMT-Zustände *(anspruchsvoll)*

**Aufgabe.** Baue den **SDO-Upload-Request** (der Master *liest* ein Objekt), mit dem
der Master vom Knoten `0x05` das Objekt **`0x1018` Subindex `0x01`** (Vendor-ID aus dem
Identity-Objekt) anfordert. Gib COB-ID und alle 8 Datenbytes an. Nenne außerdem die
vier NMT-Zustände, die der Knoten durchläuft, und in welchem davon PDOs laufen.

**Lösung.**

Ein SDO überträgt 8 Datenbytes: ein **Command-Specifier (CS)** plus **Index (2 Byte,
little-endian!)**, **Subindex (1 Byte)** und 4 Bytes Nutzlast/Reserve. Für den
*Upload-Initiate-Request* (lesen) ist `CS = 0x40`.

- COB-ID: SDO-Request an Knoten 5 → `0x600 + 5` = **`0x605`**
- Index `0x1018` little-endian zerlegt in Low-Byte zuerst: `0x18`, dann `0x10`
- Subindex: `0x01`
- Datenbytes 4..7: beim Upload-Request unbenutzt → `0x00`

| Byte | 0 (CS) | 1 (Idx-Lo) | 2 (Idx-Hi) | 3 (Sub) | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| Wert | `40` | `18` | `10` | `01` | `00` | `00` | `00` | `00` |

Vollständig: **COB-ID `0x605`, Daten `40 18 10 01 00 00 00 00`**. Der Knoten antwortet
auf COB-ID `0x585` mit `CS = 0x43` (expedited, 4 Byte gültig) und der Vendor-ID in den
Bytes 4..7.

**NMT-Zustände:** `Initialisation` → `Pre-Operational` → `Operational` → `Stopped`.
Nach dem Hochlauf geht der Knoten automatisch in **Pre-Operational** (SDOs und
Heartbeat laufen, PDOs **nicht**). Erst das NMT-Kommando *Start Remote Node* bringt ihn
nach **Operational** – nur dort werden **PDOs** gesendet und empfangen.

---

## Gruppe 2 – PWM, SPI, I²C und I²S

💡 Stoff: [E2 – PWM/SPI/I²C/I²S](E2-pwm-spi-i2c-i2s.md).

### A4 – Tastverhältnis einer PWM *(leicht)*

**Aufgabe.** Ein PWM-Zähler läuft von `0` bis `TOP = 999` (also 1000 Schritte) am
**27-MHz**-Takt. Der Vergleichswert (Compare) ist `250`. Berechne (a) das
**Tastverhältnis** in Prozent und (b) die **PWM-Frequenz**.

**Lösung.**

(a) Das Tastverhältnis ist die Einschaltzeit geteilt durch die Periode. Bei 1000
Schritten pro Periode und Compare `250`:

```
Duty = Compare / (TOP + 1) = 250 / 1000 = 0,25 = 25 %
```

(b) Eine volle Periode dauert `TOP + 1 = 1000` Takte. Also:

```
f_PWM = f_clk / (TOP + 1) = 27 000 000 Hz / 1000 = 27 000 Hz = 27 kHz
```

Merke: die **Auflösung** hängt an `TOP+1` (hier 1000 Stufen ≈ 10 Bit), die **Frequenz**
sinkt mit größerem `TOP`. Mehr Feinheit kostet Frequenz – ein klassischer Zielkonflikt.

### A5 – I²C-Adressierung und ACK *(mittel)*

**Aufgabe.** Ein I²C-Sensor hat die 7-Bit-Adresse `0x3C`. Welches **erste Byte** legt der
Master auf den Bus, wenn er (a) schreiben und (b) lesen will? Wer erzeugt das **ACK**,
und wann (physikalisch) ist es sichtbar?

**Lösung.**

Bei I²C steht die 7-Bit-Adresse in den **oberen 7 Bits**, das unterste Bit ist das
**R/W-Bit** (`0` = Write, `1` = Read). Das erste Byte ist also `(Adresse << 1) | R/W`:

```
Adresse 0x3C = 011 1100
(a) Schreiben:  0x3C<<1 | 0 = 0111 1000 = 0x78
(b) Lesen:      0x3C<<1 | 1 = 0111 1001 = 0x79
```

**ACK:** Nach jedem übertragenen Byte gibt der **Empfänger** die Quittung. Der Sender
lässt SDA im **9. Taktpuls** los (rezessiv/high); zieht der Empfänger SDA in diesem
9. Takt aktiv auf **low**, ist das ein ACK (Byte angekommen), bleibt SDA high, ist es
ein **NACK**. Beim Adressbyte quittiert also der adressierte Slave – antwortet keiner,
sieht der Master ein NACK und weiß: niemand unter `0x3C` am Bus.

### A6 – SPI-Modus-0-Bytetransfer *(anspruchsvoll)*

**Aufgabe.** Erkläre SPI-**Modus 0** über CPOL/CPHA. Zeichne für die Übertragung des
Bytes `0xA5` (MSB first) auf, in welcher Reihenfolge die Bits erscheinen und an welcher
Taktflanke der Slave sie **übernimmt**.

**Lösung.**

**Modus 0 = CPOL 0, CPHA 0.** CPOL 0 heißt: Ruhepegel von SCLK ist **low**. CPHA 0
heißt: Daten werden an der **ersten (steigenden) Flanke** jedes Taktes **abgetastet**
und an der **fallenden Flanke** gewechselt (geschoben). Der Master legt das erste Bit
also schon mit dem Fallen von CS / vor der ersten steigenden Flanke an.

`0xA5` = `1010 0101`, MSB first ergibt die Bitfolge auf MOSI:

| Takt | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
|---|---|---|---|---|---|---|---|---|
| Bit (MOSI) | 1 | 0 | 1 | 0 | 0 | 1 | 0 | 1 |
| Übernahme durch Slave | ↑ | ↑ | ↑ | ↑ | ↑ | ↑ | ↑ | ↑ |

Jedes `↑` ist eine **steigende** SCLK-Flanke – genau dort liest der Slave MOSI ein,
während er gleichzeitig sein Antwortbit auf MISO legt (Full-Duplex). Nach 8 steigenden
Flanken ist `0xA5` komplett übertragen. Falsche CPOL/CPHA-Wahl verschiebt die Abtastung
um eine halbe Taktperiode und liefert Datenmüll – daher muss der Modus **exakt** zum
Datenblatt des Slaves passen.

---

## Gruppe 3 – SD-Karte und FAT

💡 Stoff: [E3 – Grafik/Tastatur/SD](E3-grafik-tastatur-sd.md),
[K8 – SD-/FAT-Code](K8-code-sd-fat.md),
[V11 – SD-Blockread-Detail](V11-sd-blockread-detail.md).

### A7 – Einen 512-Byte-Block lesen *(leicht)*

**Aufgabe.** Mit welchem SD-Kommando liest man genau **einen** Datenblock? Wie groß ist
ein Block, und was adressiert bei einer modernen SDHC-Karte das Argument des Kommandos –
eine Byte- oder eine Blocknummer?

**Lösung.**

Das Kommando ist **CMD17** (`READ_SINGLE_BLOCK`). Ein SD-Datenblock ist **512 Byte**
groß. Bei **SDHC/SDXC** adressiert das 32-Bit-Argument eine **Blocknummer**, nicht eine
Byteadresse – Block `n` beginnt also physikalisch bei Byte `n · 512`. (Nur die alten
Standard-Capacity-Karten adressierten noch byteweise.)

Ablauf: CMD17 mit Blocknummer senden → auf das Datentoken `0xFE` warten → 512 Datenbytes
einlesen → 2 CRC-Bytes lesen (und verwerfen, wenn CRC im SPI-Modus abgeschaltet ist).

### A8 – Eine FAT32-Clusterkette verfolgen *(mittel)*

**Aufgabe.** Eine Datei belegt die Cluster `5 → 6 → 9`. Skizziere, wie die
FAT32-Tabelle das abbildet (Einträge für Index 5, 6, 9) und welcher Wert das **Dateiende**
markiert. Gib außerdem die Formel an, mit der man aus einer **Clusternummer** die
erste **Sektornummer** berechnet.

**Lösung.**

Jeder FAT32-Eintrag ist 32 Bit breit (28 Bit genutzt) und zeigt auf den **nächsten**
Cluster der Kette. Für `5 → 6 → 9`:

| FAT-Index | Inhalt | Bedeutung |
|---|---|---|
| 5 | `0x00000006` | nach Cluster 5 kommt Cluster 6 |
| 6 | `0x00000009` | nach Cluster 6 kommt Cluster 9 |
| 9 | `0x0FFFFFFF` | **End of Clusterchain** (EOC) – hier endet die Datei |

Werte `0x0FFFFFF8`..`0x0FFFFFFF` bedeuten EOC, `0x00000000` = freier Cluster,
`0x0FFFFFF7` = defekter Cluster. Die ersten beiden Einträge (Index 0 und 1) sind
reserviert, Datencluster beginnen daher bei **2**.

Von der Clusternummer zum Sektor:

```
erster_sektor = cluster_begin_lba + (cluster - 2) * sektoren_pro_cluster
```

Dabei ist `cluster_begin_lba` der LBA des ersten Datenclusters (= Ende der beiden
FAT-Kopien). Die `-2` fängt genau die beiden reservierten Einträge ab.

---

## Gruppe 4 – Ethernet und WIZnet W5500

💡 Stoff: [E4 – Ethernet/TCP-IP](E4-ethernet-tcpip.md),
[K9 – Ethernet-Code](K9-code-ethernet.md).

### A9 – Little-Endian trifft Network-Byte-Order *(leicht)*

**Aufgabe.** Unser RISC-V-Kern ist **little-endian**, das Netzwerk benutzt
**big-endian** (Network Byte Order). Was macht `htons()` bzw. `htonl()`? Welche Bytefolge
steht im Speicher, nachdem `htons(0x1234)` auf unserem Kern ausgeführt wurde?

**Lösung.**

`htons` = *host to network short* (16 Bit), `htonl` = *host to network long* (32 Bit).
Auf einer little-endian-Maschine **vertauschen** sie die Bytes, auf einer big-endian-
Maschine sind sie Nulloperationen. Sie sorgen dafür, dass Portnummern, IP-Adressen und
Längenfelder „auf der Leitung" immer mit dem **höchstwertigen Byte zuerst** stehen.

`0x1234` liegt auf unserem LE-Kern als Bytes `34 12` im Speicher. `htons(0x1234)`
liefert den Wert, dessen Bytes als **`12 34`** gesendet werden:

```
Host-Zahl:   0x1234  -> Bytes im Speicher (LE):  34 12
htons(...)   ergibt Bytes auf dem Draht:          12 34   (High-Byte zuerst)
```

Wer `htons` vergisst, verschickt Port `0x3412` statt `0x1234` – und wundert sich, warum
keine Verbindung zustande kommt.

### A10 – W5500-SPI-Rahmen und VERSIONR prüfen (in C) *(mittel, konkret)*

**Aufgabe.** Der W5500 wird über SPI mit einem **3-Byte-Kopf** angesprochen:
16 Bit Adresse + 1 Control-Byte. Das Control-Byte ist aufgebaut als
`BSB[4:0] | RWB | OM[1:0]` (BSB = Block-Select, RWB = Read/Write, OM = Mode). Schreibe
eine C-Funktion, die das Register **`VERSIONR`** (Common-Register-Block, Offset `0x0039`)
liest, und prüfe, ob sie `0x04` zurückliefert. Welches Control-Byte ergibt sich?

**Lösung.**

VERSIONR liegt im **Common Register Block** → BSB = `00000`. Wir **lesen** → RWB = `0`.
Variable Length Data Mode → OM = `00`. Das Control-Byte ist also
`00000 0 00` = **`0x00`**. Gesendet wird: Adresse-High `0x00`, Adresse-Low `0x39`,
Control `0x00`, dann wird 1 Byte zurückgetaktet.

```c
#include <stdint.h>

/* niedrigste Ebene: ein voller SPI-Transfer mit CS low/high */
extern void     w5500_cs(int low);
extern uint8_t  spi_xfer(uint8_t out);   /* sendet out, gibt gelesenes Byte zurueck */

#define W5500_BSB_COMMON  0x00u   /* Block-Select-Bits der Common Registers */
#define W5500_RWB_READ    0x00u   /* Read  = 0 */
#define W5500_OM_VDM      0x00u   /* Variable Length Data Mode */

uint8_t w5500_read8(uint16_t addr)
{
    uint8_t ctrl = (W5500_BSB_COMMON << 3) | W5500_RWB_READ | W5500_OM_VDM;
    uint8_t val;

    w5500_cs(1);                       /* CS low (aktiv) */
    spi_xfer((uint8_t)(addr >> 8));    /* Adresse High   */
    spi_xfer((uint8_t)(addr & 0xFF));  /* Adresse Low    */
    spi_xfer(ctrl);                    /* Control-Byte   */
    val = spi_xfer(0x00);              /* Dummy senden, Antwort lesen */
    w5500_cs(0);                       /* CS high (inaktiv) */
    return val;
}

int w5500_check(void)
{
    uint8_t ver = w5500_read8(0x0039); /* VERSIONR */
    return (ver == 0x04);              /* W5500 meldet immer 0x04 */
}
```

Begründung: `BSB << 3` schiebt die 5 Block-Bits an ihre Position (Bits 7..3), die
restlichen drei Bits sind RWB (Bit 2) und OM (Bits 1..0). Für diesen Lesezugriff im
Common-Block ist das Control-Byte `0x00`. Liefert `w5500_read8(0x0039)` den Wert `0x04`,
ist der Chip korrekt verdrahtet und der SPI-Kanal läuft – das ist der klassische
„Lebt der W5500 überhaupt?"-Test.

### A11 – Warum der W5500 kein EtherCAT kann *(anspruchsvoll)*

**Aufgabe.** Begründe technisch, warum man mit einem WIZnet W5500 zwar bequem TCP/UDP
über Ethernet machen, aber **kein EtherCAT** aufbauen kann.

**Lösung.**

Der W5500 ist ein **Hardwired-TCP/IP-Offload-Chip**: MAC, PHY und ein fester Satz von
TCP/UDP/IP-Sockets sind in Silizium gegossen. Er nimmt dem Prozessor den Stack ab, aber
er kann **nur** das, was fest verdrahtet ist – ganze, adressierte IP-Pakete empfangen
und senden.

**EtherCAT** verlangt etwas prinzipiell anderes:

| Anforderung EtherCAT | Was der W5500 bietet |
|---|---|
| *Processing on the fly*: der Frame wird im Durchlauf gelesen/verändert und sofort weitergereicht | W5500 empfängt ganze Pakete erst vollständig in einen Socket-Puffer |
| Spezieller **EtherCAT Slave Controller (ESC)** mit zwei Ports (Durchschleifen) | W5500 hat einen Port, Standard-MAC/PHY |
| **Distributed Clocks**, Synchronität im Sub-Mikrosekunden-Bereich | W5500 hat keine solche Zeitbasis, Latenz hängt am Software-Stack |
| Arbeitet auf **Ethernet-Frame-Ebene** mit eigenem EtherType `0x88A4` ohne IP | W5500 denkt in IP-Sockets, nicht in rohen Feldbus-Frames |

Kurz: EtherCAT ist ein **Echtzeit-Feldbus**, der dedizierte ESC-Hardware (z. B. von
Beckhoff) braucht, um Frames im Durchlauf zu bearbeiten und Knoten über verteilte
Uhren mikrosekundengenau zu synchronisieren. Der W5500 ist ein komfortabler, aber
**fest verdrahteter** Allerwelts-Ethernet-Chip – er kennt diese Mechanismen schlicht
nicht und lässt sich auch nicht dazu umprogrammieren.

---

## Gruppe 5 – Sockets und SSH

💡 Stoff: [E5 – Socket-Programmierung](E5-socket-programmierung.md),
[E6 – SSH & Sicherheit](E6-ssh-sicherheit.md).

### A12 – TCP-Handshake und wozu Schlüsselaustausch/HMAC *(mittel)*

**Aufgabe.** Beschreibe den **TCP-Drei-Wege-Handshake** mit den gesetzten Flags.
Erkläre dann, wofür SSH einen **Schlüsselaustausch** und einen **HMAC** braucht – warum
reicht das eine ohne das andere nicht?

**Lösung.**

**Drei-Wege-Handshake** – beide Seiten tauschen Startsequenznummern aus:

| Schritt | Richtung | Flags | Inhalt |
|---|---|---|---|
| 1 | Client → Server | `SYN` | „Ich will verbinden", Seq = x |
| 2 | Server → Client | `SYN,ACK` | „Ok, meine Seq = y, bestätige x+1" |
| 3 | Client → Server | `ACK` | „Bestätige y+1" – ab jetzt steht die Verbindung |

Danach fließen Daten; am Ende baut `FIN`/`ACK` die Verbindung wieder ab. TCP sichert
damit **Reihenfolge und Vollständigkeit**, aber **keine Vertraulichkeit** – jeder im
Pfad liest mit.

Deshalb setzt SSH obendrauf:

- **Schlüsselaustausch (z. B. Diffie-Hellman):** Beide Seiten einigen sich über einen
  unsicheren Kanal auf einen **gemeinsamen geheimen Sitzungsschlüssel**, *ohne* ihn je
  zu übertragen. Daraus werden die Schlüssel zum **Verschlüsseln** gewonnen – das schützt
  vor **Mitlesen**.
- **HMAC:** Ein Schlüssel-gebundener Hash über jedes Paket. Er schützt vor **Verändern**
  – ein Angreifer, der den Schlüssel nicht kennt, kann kein gültiges HMAC erzeugen,
  manipulierte Pakete fallen auf.

Beides zusammen ist nötig: Verschlüsselung allein verhindert Mitlesen, aber nicht, dass
jemand Bytes im Chiffrat kippt; HMAC allein erkennt Manipulation, hält den Inhalt aber
nicht geheim. Erst **Schlüsselaustausch + Verschlüsselung + HMAC** geben Vertraulichkeit
*und* Integrität.

---

## Gruppe 6 – Kryptografie in Hardware (SHA-256, AES)

💡 Stoff: [CRP – Krypto-Programmierung](CRP-krypto-programmierung.md),
[CR – Kryptoeinheit SHA-256](CR-kryptoeinheit-sha256.md),
[AESU – AES-Einheit](AESU-aes-einheit.md). Die Registerkarten stehen oben im
Kasten.

### A13 – SHA-256-Padding für „abc" von Hand *(mittel, konkret)*

**Aufgabe.** Rechne das **Padding** für die 3-Byte-Nachricht `"abc"` von Hand aus und
gib das vollständige **512-Bit-Blocklayout** `M0..M15` (als 16 32-Bit-Worte) an, so wie
es in die `BLOCK`-Register der SHA-Einheit geschrieben würde. ASCII: `'a'=0x61`,
`'b'=0x62`, `'c'=0x63`.

**Lösung.**

SHA-256 verarbeitet 512-Bit-Blöcke. Die Padding-Regel lautet: an die Nachricht ein
`1`-Bit (als Byte `0x80`) anhängen, dann mit `0`-Bits auffüllen, und in die **letzten
64 Bit** die **Nachrichtenlänge in Bit** schreiben.

- Nachricht: `61 62 63`, Länge **L = 24 Bit** (= 3 Byte · 8).
- Anhängen: `0x80`, danach Nullen.
- Das erste Wort fasst `'a' 'b' 'c'` + das Pad-Byte zusammen:
  `0x61 0x62 0x63 0x80` → als 32-Bit-Wort (big-endian) **`M0 = 0x61626380`**.
- Alle mittleren Worte sind `0`.
- Länge 24 = `0x18` steht ganz am Ende in `M15` (`M14` = oberes Längenwort = 0):

| Wort | Wert |
|---|---|
| `M0` | `0x61626380` |
| `M1 .. M13` | `0x00000000` |
| `M14` | `0x00000000` |
| `M15` | `0x00000018` |

Dieser eine Block (es ist genau einer, weil `24 + 1 + k ≡ 448 mod 512` mit einem Block
aufgeht) ergibt, durch die Hardware gejagt, den bekannten NIST-Testvektor:

```
SHA256("abc") = ba7816bf 8f01cfea 414140de 5dae2223
                b00361a3 96177a9c b410ff61 f20015ad
```

Wer diese 16 Worte in `BLOCK[0..15]` schreibt, die IV in `INIT[0..7]` setzt und `CTRL`
anstößt, bekommt in `HASH[0..7]` genau diese acht Worte zurück.

### A14 – AES-128: Runden, Transformationen und warum CTR entschlüsselt wie es verschlüsselt *(mittel)*

**Aufgabe.** (a) Wie viele **Runden** hat AES-128, und welche vier **Transformationen**
stecken in einer Runde? Was ist in der Schlussrunde anders? (b) Im **CTR-Modus** gilt
`Keystream = AES(Counter)` und `C = P ⊕ Keystream`. Begründe, warum man zum
**Entschlüsseln dieselbe** AES-Verschlüsselung benutzt – die AES-Entschlüsselung wird gar
nicht gebraucht.

**Lösung.**

**(a)** AES-128 hat **10 Runden**. Jede normale Runde besteht aus vier Schritten:

1. **SubBytes** – jedes Byte durch die S-Box ersetzen (nichtlinear),
2. **ShiftRows** – Zeilen der 4×4-State-Matrix zyklisch verschieben,
3. **MixColumns** – Spalten über eine Matrixmultiplikation in GF(2⁸) mischen,
4. **AddRoundKey** – XOR mit dem Rundenschlüssel.

Davor steht ein einleitendes **AddRoundKey** (Runde 0). In der **letzten Runde (10)
entfällt MixColumns** – sonst ließe sich der letzte Schritt beim Entschlüsseln nicht
sauber umkehren.

**(b)** Im CTR-Modus wird der Klartext **nie** direkt durch AES geschickt. AES erzeugt
nur den **Keystream** aus dem hochzählenden Counter: `S = AES(Counter)`. Verschlüsseln:

```
C = P ⊕ S
```

Entschlüsseln bildet man **denselben** Keystream `S` (gleicher Schlüssel, gleicher
Counter!) und rechnet:

```
C ⊕ S = (P ⊕ S) ⊕ S = P ⊕ (S ⊕ S) = P ⊕ 0 = P
```

Weil XOR seine eigene Umkehrung ist, löscht das zweite `⊕ S` das erste wieder aus.
Deshalb braucht man **nur die AES-Vorwärtsrichtung** (die `OUT`-Register liefern den
Keystream) – die AES-Entschlüsselung (Inverse S-Box, InvMixColumns) muss in Hardware gar
nicht existieren. Das spart Logik und macht Ver- und Entschlüsselung bitgleich schnell.

### A15 – SHA-MMIO-Zugriff in C + Midstate + HMAC-Konstruktion *(anspruchsvoll, konkret)*

**Aufgabe.** (a) Schreibe eine C-Funktion `sha_block()`, die **einen** 512-Bit-Block
über die MMIO-SHA-Einheit (`0x02008000`) verarbeitet: Blockworte in `BLOCK`, Startzustand
in `INIT`, `CTRL` anstoßen, auf `busy = 0` pollen, Ergebnis aus `HASH` lesen.
(b) Erkläre, wie daraus die **Midstate-Verkettung** für mehrere Blöcke wird und warum das
beim Bitcoin-Mining nützlich ist. (c) Gib die **HMAC-Konstruktion** mit `ipad`/`opad`
an.

**Lösung.**

**(a)** Die Register (siehe Kasten oben): `BLOCK[0..15]` bei `0x00`, `INIT[0..7]` bei
`0x40`, `CTRL` bei `0x60`, `STATUS` bei `0x64` (Bit0 = busy), `HASH[0..7]` bei `0x80`.

```c
#include <stdint.h>

#define SHA          0x02008000u
#define SHA_BLK(i)  (*(volatile uint32_t*)(SHA + 0x00u + 4u*(i)))  /* BLOCK[0..15] */
#define SHA_INI(i)  (*(volatile uint32_t*)(SHA + 0x40u + 4u*(i)))  /* INIT[0..7]   */
#define SHA_CTRL    (*(volatile uint32_t*)(SHA + 0x60u))
#define SHA_STAT    (*(volatile uint32_t*)(SHA + 0x64u))
#define SHA_HASH(i) (*(volatile uint32_t*)(SHA + 0x80u + 4u*(i)))  /* HASH[0..7]   */

/* block[16] = M0..M15, state[8] = INIT (rein) und HASH (raus) */
void sha_block(const uint32_t block[16], uint32_t state[8])
{
    int i;
    for (i = 0; i < 16; i++) SHA_BLK(i) = block[i];   /* Block laden  */
    for (i = 0; i < 8;  i++) SHA_INI(i) = state[i];   /* Startzustand */
    SHA_CTRL = 1u;                                    /* eine Runde starten */
    while (SHA_STAT & 1u) { }                         /* auf busy=0 warten  */
    for (i = 0; i < 8;  i++) state[i] = SHA_HASH(i);  /* Ergebnis zurueck   */
}
```

Wichtig ist das **Pollen** von `STATUS` Bit0: liest man `HASH` zu früh, bekommt man das
alte Ergebnis. Erst wenn `busy` auf `0` fällt, sind die acht Worte gültig.

**(b) Midstate-Verkettung.** Ein Hash über `n` Blöcke sind `n` Aufrufe von `sha_block`:
Für den **ersten** Block ist `state` die SHA-256-**IV**; jeder weitere Block bekommt als
`INIT` einfach den **Hash des Vorblocks** – genau das steht nach dem Aufruf schon in
`state`. Das Zwischenergebnis nach einem Block heißt **Midstate**.

```c
/* n Bloecke verketten: state wandert von Block zu Block weiter */
for (b = 0; b < n; b++)
    sha_block(&blocks[16*b], state);   /* state = Midstate -> naechster INIT */
```

Beim **Bitcoin-Mining** ist der 80-Byte-Blockheader zwei SHA-Blöcke lang. Die **ersten
64 Byte** (Block 1) ändern sich beim Durchprobieren der **Nonce** nicht – die Nonce sitzt
im zweiten Block. Also berechnet man den **Midstate nach Block 1 einmal** und wiederholt
pro Nonce nur noch den billigen zweiten Block. Das halbiert die Arbeit je Hash-Versuch.

**(c) HMAC-Konstruktion.** HMAC bindet einen Schlüssel `K` über zwei feste Padding-Muster
an die Nachricht `m` (Blockgröße `B = 64` Byte):

- `ipad` = das Byte `0x36`, 64-mal,
- `opad` = das Byte `0x5C`, 64-mal.

```
HMAC(K, m) = H( (K ⊕ opad) || H( (K ⊕ ipad) || m ) )
```

Zuerst der **innere** Hash über `(K⊕ipad)‖m`, dessen Ergebnis mit `(K⊕opad)` davor noch
einmal **äußer** gehasht wird. (Ist `K` länger als 64 Byte, wird es erst gehasht; ist es
kürzer, rechts mit Nullen auf 64 Byte aufgefüllt.) Genau dieses HMAC-SHA-256 sichert als
MAC die Integrität jedes SSH-Pakets (vgl. A12).

---

## Gruppe 7 – MicroPython auf dem eigenen SoC

💡 Stoff: [S6 – MicroPython](S6-micropython.md),
[K10 – MicroPython-Code](K10-code-micropython.md),
[S13 – MicroPython nutzen](S13-micropython-nutzen.md).

### A16 – Ein MMIO-Register mit `machine.mem32` ansprechen *(mittel)*

**Aufgabe.** Schreibe ein kurzes MicroPython-Skript, das mit `machine.mem32` die
**AES-Einheit** (`0x02009000`) anstößt: einen Block in `BLOCK[0..3]` schreiben, über
`CTRL` starten, auf `STATUS` Bit0 (`busy`) warten und das Ergebnis aus `OUT[0..3]` lesen.
Warum passt `mem32` hier, und was leistet es im Vergleich zum C-Pointer-Zugriff?

**Lösung.**

`machine.mem32[adresse]` liest/schreibt ein 32-Bit-Wort an einer **physischen Adresse** –
exakt das, was ein `volatile uint32_t*` in C tut, nur interaktiv aus der Python-Shell.
Das ist ideal, um Peripherie ohne Compile-Zyklus auszuprobieren.

```python
import machine, time

AES   = 0x02009000
KEY   = AES + 0x00    # KEY[0..3]
BLOCK = AES + 0x10    # BLOCK[0..3]
CTRL  = AES + 0x20
STAT  = AES + 0x24    # Bit0 = busy
OUT   = AES + 0x30    # OUT[0..3]

def wr4(base, words):
    for i, w in enumerate(words):
        machine.mem32[base + 4*i] = w

# Beispielschluessel und -block (vier 32-Bit-Worte, big-endian im Register)
wr4(KEY,   [0x2b7e1516, 0x28aed2a6, 0xabf71588, 0x09cf4f3c])
wr4(BLOCK, [0x6bc1bee2, 0x2e409f96, 0xe93d7e11, 0x7393172a])

machine.mem32[CTRL] = 1               # Verschluesselung starten
while machine.mem32[STAT] & 1:        # auf busy = 0 pollen
    time.sleep_us(1)

out = [machine.mem32[OUT + 4*i] for i in range(4)]
print("AES-Ergebnis:", " ".join("%08x" % w for w in out))
```

Begründung: Die Zugriffe müssen **genau 32 Bit breit** und **ungecacht** auf die feste
Adresse gehen – `machine.mem32` garantiert das (es gibt auch `mem8`/`mem16`). Gegenüber C
spart man den ganzen Build-Schritt: man kann ein Register im laufenden Betrieb antippen,
Werte beobachten und so die Hardware **live** erforschen. Für Produktivcode nimmt man
später wieder C (A15), für schnelles Ausprobieren ist `mem32` unschlagbar.

---

## Gruppe 8 – Takt, Speicher und SD-Update

Die Aufgaben dieser Gruppe gehören zu [S14](S14-takt-cache-sd-update.md).

### A17 – PLL-Teiler für einen Zieltakt rechnen *(mittel, konkret)*

**Aufgabe.** Die rPLL liefert `CLKOUT = 27 MHz × (FBDIV+1)/(IDIV+1)`, die interne
VCO `= CLKOUT × ODIV` muss im Fenster **500–1250 MHz** liegen. (a) Bestätige, dass
`IDIV=2, FBDIV=3, ODIV=16` genau **36 MHz** ergibt, und prüfe, ob die VCO im Fenster
liegt. (b) Welche Teiler ergeben **40,5 MHz**? (c) Warum ist 40,5 MHz trotz gültiger
PLL-Rechnung am Board **nicht** nutzbar?

**Lösung.** (a) `CLKOUT = 27 × 4/3 = 36 MHz`; `VCO = 36 × 16 = 576 MHz` → liegt im
Fenster. ✅ (b) `40,5 = 27 × 3/2` → `IDIV=1, FBDIV=2, ODIV=16`; `VCO = 648 MHz`, auch
gültig. (c) Die PLL ist nicht das Problem – die **SDRAM-Lesedatenabtastung** ist es:
Bei 40,5 MHz wird das Abtastfenster zu knapp, einzelne Bytes im Befehlsstrom kippen,
und Linux stirbt beim Start mit `mcause=0x2` (Illegal Instruction). Die Grenze liegt
**außerhalb des FPGA** und taucht im `soc.clk`-Timing-Report nicht auf.

### A18 – Drei Bedeutungen von „Maximaltakt" *(mittel, konzeptionell)*

**Aufgabe.** Nenne die drei Zahlen, die in diesem Projekt alle „Maximaltakt" heißen,
mit Größenordnung und Quelle – und sage, **welche** die reale Obergrenze bestimmt.

**Lösung.** (1) *Generische Fabric-Fmax* (~100–200 MHz, Datenblatt, gilt für ein
*beliebiges* einfaches Design, nicht unseres). (2) *Fmax dieses Designs* (~62 MHz,
gerouteter `soc.clk` aus unserem nextpnr-Report). (3) *Was real mit SDRAM läuft*
(36 MHz ok, 40,5 MHz kaputt, am Board gemessen). Die **dritte** Zahl bestimmt die
Obergrenze; die Logik hätte Luft, das externe SDRAM nicht.

### A19 – Warum der Cache ohne `fence.i` kohärent ist *(anspruchsvoll)*

**Aufgabe.** Der L1-Cache arbeitet **write-through mit invalidate-on-write** und
cacht Befehle *und* Daten gemeinsam. (a) Warum braucht dieser SoC trotz eingelagertem
Code kein `fence.i`? (b) Warum gibt es kein DMA-Kohärenzproblem? (c) Hebt der Cache
die 40,5-MHz-Wand an?

**Lösung.** (a) Weil I- und D-Zugriffe im **selben** Cache liegen und jeder Store die
betroffene Zeile sofort entwertet – ein danach geholter Befehl kommt frisch aus dem
SDRAM. (b) Weil **nur die CPU** je ins SDRAM schreibt; SD/Ethernet nutzen MMIO-Puffer,
es gibt **kein DMA ins SDRAM**, das stale Zeilen erzeugen könnte. (c) **Nein** – ein
Miss liest weiter mit Systemtakt aus dem SDRAM; bei 40,5 MHz kippen dieselben Bytes,
sie landen nur jetzt im Cache. Der Cache erhöht die Leistung beim selben Takt, nicht
den Takt selbst.
