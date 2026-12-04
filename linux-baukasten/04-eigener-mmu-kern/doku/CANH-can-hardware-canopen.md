# CANH – CAN-Kommunikation komplett: Hardware-Controller und CANopen

Dieses Kapitel fasst die gesamte CAN-Kommunikation des Projekts in einer
einzigen, in sich geschlossenen Darstellung zusammen: von den einzelnen Bits
auf dem Bus über den selbstgebauten Hardware-Controller bis hinauf zum
CANopen-Protokoll-Stack in Software. Es ist für Lernende gedacht, die CAN
nicht nur benutzen, sondern wirklich verstehen und selbst programmieren
wollen.

Kürzere Blickwinkel auf dasselbe Thema gibt es bereits an anderer Stelle:

- **E1 (`E1-can-canopen.md`)** – knapper Überblick über CAN und CANopen im
  Projekt.
- **K3 (`K3-code-canopen.md`)** – der Software-Code (`canopen.c`) aus der
  Programmierperspektive.
- **V12 (`V12-canopen-fluss-detail.md`)** – der Nachrichtenfluss im Detail
  (wer sendet wann was).

Dieses Kapitel wiederholt jene drei nicht Zeile für Zeile, sondern bündelt
Hardware und Software zu einer vollständigen, präzisen Gesamtschau. Wo es
sinnvoll ist, wird auf E1/K3/V12 verwiesen.

---

## 1. Einleitung: Hardware unten, Software oben

Die wohl wichtigste Frage zuerst, klar beantwortet:

> **Ist der CAN-Port Hardware?** – **JA.**

Die eigentliche CAN-Bitübertragung und das Zusammensetzen der Datenrahmen
(Framing) laufen in echter Logik auf dem FPGA, nicht in Software. Das Projekt
besitzt dafür zwei eigene Verilog-Cores:

- `can_tx.v` – der **Sender** auf Bit-Ebene (erzeugt einen vollständigen
  CAN-2.0A-Datenrahmen),
- `can_rx.v` – der **Empfänger** auf Bit-Ebene (erkennt Rahmen und zerlegt
  sie wieder).

Darüber sitzt ein speicher-gemappter **Controller** `can_mac.v`. Er stellt dem
Prozessor eine Handvoll Register zur Verfügung, über die man eine
CAN-Nachricht abschickt oder eine empfangene Nachricht ausliest. Das ist die
Nahtstelle zwischen Hardware und Software.

Ganz oben, als reine Software auf dem RISC-V-Kern, läuft der **CANopen-Stack**
`canopen.c`. CANopen ist ein genormtes Anwendungsprotokoll (CiA 301), das aus
den rohen 8-Byte-Botschaften ein ordentliches Gerätemodell macht:
Zustandsmaschine, Objektverzeichnis, Dienste zum Lesen/Schreiben von
Parametern und zum zyklischen Austausch von Prozessdaten.

Die Schichtung von unten nach oben:

```
  +-----------------------------------------------+
  |  canopen.c       (CANopen, CiA 301, Software)  |
  +-----------------------------------------------+
  |  can_mac.v       (Register-Controller, HW)     |
  +-----------------------------------------------+
  |  can_tx.v / can_rx.v   (Bit & Framing, HW)     |
  +-----------------------------------------------+
  |  CAN-Bus  (dominant=0 / rezessiv=1)            |
  +-----------------------------------------------+
```

Merksatz für das ganze Kapitel: **CAN ist Hardware, CANopen ist Software
darauf.** Auf dem Bus gilt durchgehend: **rezessiv = 1**, **dominant = 0**.

---

## 2. CAN-Grundlagen

### 2.1 Der differenzielle Bus

CAN (Controller Area Network) ist ein serieller Zweidraht-Bus. Die beiden
Leitungen heißen CAN_H und CAN_L. Übertragen wird **differenziell**: nicht der
Spannungspegel einer einzelnen Leitung zählt, sondern die *Differenz* zwischen
CAN_H und CAN_L. Das macht den Bus robust gegen Störungen, denn eine
eingekoppelte Störung trifft beide Leitungen gleich und fällt bei der
Differenzbildung weitgehend heraus. Deshalb ist CAN im Auto und in der
Industrie so beliebt.

Alle Teilnehmer hängen am selben Leitungspaar (eine lineare Topologie mit
Abschlusswiderständen an den Enden). Es gibt keinen Master, der Sendezeiten
vergibt – jeder darf grundsätzlich senden. Damit das trotzdem ohne
zerstörerische Kollisionen funktioniert, nutzt CAN zwei Buszustände mit einer
besonderen Eigenschaft.

### 2.2 Dominant und rezessiv

Jedes Bit auf dem Bus ist entweder **dominant (0)** oder **rezessiv (1)**. Der
Bus verhält sich wie ein verdrahtetes UND (wired-AND): Sobald *irgendein*
Teilnehmer dominant (0) sendet, ist der Bus dominant – egal wie viele andere
gleichzeitig rezessiv (1) senden. Rezessiv setzt sich nur durch, wenn *alle*
rezessiv senden.

| Teilnehmer A sendet | Teilnehmer B sendet | Buszustand |
|---|---|---|
| rezessiv (1) | rezessiv (1) | rezessiv (1) |
| rezessiv (1) | dominant (0) | dominant (0) |
| dominant (0) | rezessiv (1) | dominant (0) |
| dominant (0) | dominant (0) | dominant (0) |

Diese Eigenschaft ist der Kern von CAN. Sie erlaubt die Arbitrierung ohne
Kollisionsschaden.

### 2.3 Arbitrierung per ID (Konzept)

Will ein Teilnehmer senden, beginnt er mit einem dominanten Startbit und
schickt dann seine 11-Bit-**Identifier (ID)** heraus, MSB zuerst. Während er
sendet, liest er gleichzeitig den Buszustand zurück. Solange das, was er
zurückliest, dem entspricht, was er gesendet hat, darf er weitersenden.

Senden zwei Teilnehmer gleichzeitig, entscheidet die ID: Sendet einer an einer
Bitstelle rezessiv (1), ein anderer aber dominant (0), gewinnt dank wired-AND
die dominante 0. Der Teilnehmer, der die 1 wollte, aber eine 0 zurückliest,
erkennt: "Ich habe die Arbitrierung verloren." Er zieht sich sofort zurück und
versucht es später erneut. Der Gewinner merkt von alledem nichts und sendet
seinen Rahmen zu Ende.

Folge: **Die kleinere ID gewinnt** (mehr führende Nullen = höhere Priorität).
Die Arbitrierung ist zerstörungsfrei – die Botschaft des Gewinners wird nicht
beschädigt.

> Wichtig für dieses Projekt: Dieses Konzept ist der CAN-Norm entnommen. Die
> *Hardware dieses Projekts* setzt die echte Arbitrierung noch **nicht** um
> (siehe Abschnitt 3.3). Man muss das Prinzip aber kennen, um CAN zu verstehen.

### 2.4 Aufbau eines Standard-Datenrahmens

Ein CAN-2.0A-Datenrahmen (Standard-Format, 11-Bit-ID) besteht aus diesen
Feldern, in dieser Reihenfolge:

| Feld | Länge | Bedeutung |
|---|---|---|
| SOF | 1 Bit (dominant) | Start of Frame, markiert den Rahmenanfang |
| Identifier | 11 Bit | CAN-ID, MSB zuerst, zugleich Priorität |
| RTR | 1 Bit | Remote Transmission Request (0 = Datenrahmen) |
| IDE | 1 Bit | Identifier Extension (0 = Standard, 11 Bit) |
| r0 | 1 Bit | reserviert |
| DLC | 4 Bit | Data Length Code, Anzahl Datenbytes 0 bis 8 |
| Daten | 0 bis 8 Byte | Nutzdaten, Byte 0 zuerst, je Byte MSB zuerst |
| CRC | 15 Bit | Prüfsumme über die vorangehenden Felder |
| CRC-Delimiter | 1 Bit (rezessiv) | Trennzeichen |
| ACK-Slot | 1 Bit | Empfänger bestätigen hier mit dominant |
| ACK-Delimiter | 1 Bit (rezessiv) | Trennzeichen |
| EOF | 7 Bit (rezessiv) | End of Frame |

### 2.5 Bit-Stuffing

CAN kennt kein eigenes Taktsignal; die Empfänger synchronisieren sich auf die
Flanken im Datenstrom. Kämen sehr viele gleiche Bits hintereinander, gäbe es
lange keine Flanke und die Empfänger liefen aus dem Takt. Dagegen hilft
**Bit-Stuffing**: Nach **fünf gleichen Bits** fügt der Sender automatisch ein
sechstes, entgegengesetztes Bit ein. Der Empfänger kennt die Regel und entfernt
dieses eingeschobene Stuff-Bit wieder (De-Stuffing).

Das Stuffing gilt für den Bereich von **SOF bis einschließlich CRC**. Die
Felder danach (CRC-Delimiter, ACK, EOF) sind fest und werden nicht gestopft.

### 2.6 CRC-15

Zur Fehlererkennung trägt der Rahmen eine 15-Bit-Prüfsumme (CRC-15) mit dem
Polynom **0x4599**. Sender und Empfänger rechnen dieselbe Prüfsumme über die
Bits von SOF bis zum letzten Datenbit. Stimmen die CRC des Senders und die
selbst berechnete CRC des Empfängers nicht überein, ist die Botschaft defekt.

Die Rechenregel, Bit für Bit, ist in diesem Projekt exakt diese (`b` ist das
gerade verarbeitete Eingangsbit, `crc` das 15-Bit-Register):

```
x   = b XOR crc[14]            // oberstes CRC-Bit mit Eingangsbit verknüpfen
crc = (crc << 1) XOR (x ? 0x4599 : 0)
```

In Worten: das Eingangsbit wird mit dem obersten CRC-Bit (Bit 14) XOR-verknüpft;
dann wird das CRC-Register um eins nach links geschoben, und falls das Ergebnis
`x` gleich 1 war, wird zusätzlich das Polynom 0x4599 hineinge-XOR-t. Mehr zur
CRC-Idee allgemein steht in `G15-fehlererkennung-crc.md`.

---

## 3. Die Hardware im Detail

### 3.1 Der Sender `can_tx.v`

`can_tx.v` ist ein CAN-2.0A-Sender auf Bit-Ebene. Er erzeugt **genau einen**
Standard-Datenrahmen und legt dessen Bits nacheinander auf die Busleitung. Die
Reihenfolge der Felder ist exakt die aus Abschnitt 2.4:

1. **SOF** – ein dominantes Bit (0).
2. **11-Bit-ID**, MSB zuerst.
3. **RTR**, **IDE**, **r0**.
4. **4-Bit-DLC** (Datenlänge 0 bis 8).
5. **0 bis 8 Datenbytes**, Byte 0 zuerst, innerhalb jedes Bytes MSB zuerst.
6. **CRC-15** (Polynom 0x4599).
7. **CRC-Delimiter** (rezessiv).
8. **ACK-Slot**.
9. **ACK-Delimiter**.
10. **EOF** (7 rezessive Bits).

Während er SOF bis CRC sendet, wendet er **Bit-Stuffing** an: Nach fünf gleichen
Bits schiebt er ein entgegengesetztes Bit ein. Die CRC rechnet er nach der Regel
aus Abschnitt 2.6 mit (`x = b XOR crc[14]; crc = (crc << 1) XOR (x ? 0x4599 :
0)`).

Die **Bitzeit** – wie viele Takte ein einzelnes Busbit dauert – wird über den
Parameter **`DIV`** eingestellt (Bitzeit = `DIV` Takte). Daraus ergibt sich die
Busgeschwindigkeit: Baudrate = Systemtakt / `DIV`.

### 3.2 Der Empfänger `can_rx.v`

`can_rx.v` ist das Gegenstück. Sein Ablauf:

1. **SOF erkennen**: Er wartet auf die fallende Flanke rezessiv-nach-dominant
   (1 nach 0), die den Rahmenanfang markiert.
2. **Abtasten in der Bitmitte**: Ein Bitzeit-Zähler misst die Bitzeit ab und
   tastet jedes Bit in seiner *Mitte* ab – dort ist der Pegel am stabilsten.
3. **De-Stuffing**: Nach fünf gleichen Bits erwartet er das eingeschobene
   Stuff-Bit und entfernt es wieder.
4. **Zerlegen**: Er trennt die Felder ID, RTR, IDE, r0, DLC und die Datenbytes
   heraus.
5. **CRC prüfen**: Er rechnet die CRC-15 parallel mit und vergleicht sie mit der
   empfangenen CRC.

Seine Ausgänge:

| Ausgang | Bedeutung |
|---|---|
| `valid` | Ein-Takt-Puls, sobald ein vollständiger Rahmen empfangen wurde |
| `crcok` | 1, wenn die berechnete CRC mit der empfangenen übereinstimmt |
| `busy` | 1, solange ein Rahmen gerade empfangen wird |

Der Parameter `DIV` muss **zum Sender passen** – beide Seiten müssen dieselbe
Bitzeit verwenden, sonst tastet der Empfänger an den falschen Stellen ab.

### 3.3 Ehrliche Einschränkungen

Diese Hardware ist bewusst schlank gehalten, damit sie klein, verständlich und
auf das Tang Nano 20K passend bleibt. Sie ist **kein** vollständiger
CAN-Controller nach Norm. Was fehlt, soll offen benannt werden:

- **Nur ein Sender, keine echte Arbitrierung.** `can_tx` liest den Bus nicht
  bitweise zurück und zieht sich nicht zurück, wenn ein anderer dominant sendet.
  In der Testbench ist deshalb immer nur ein Knoten gleichzeitig am Senden; es
  gibt keinen Wettstreit um den Bus wie in Abschnitt 2.3.
- **Keine Fehlerbehandlung / keine Error-Frames.** Normgerechtes CAN kennt
  Error-Frames und Fehlerzähler (TEC/REC), die defekte Teilnehmer vom Bus
  nehmen. Davon ist hier nichts umgesetzt. Erkennt `can_rx` einen CRC-Fehler,
  meldet er nur `crcok = 0`; er sendet keinen Error-Frame.
- **Keine Resynchronisation innerhalb des Rahmens.** `can_rx` synchronisiert
  nur beim SOF. Driften die Takte während eines langen Rahmens auseinander,
  gibt es keine Nachregelung.
- **`DIV` muss auf beiden Seiten gleich sein** – es gibt keine automatische
  Baudraten-Erkennung.

Das reicht vollkommen aus, um CANopen auf einem geschlossenen, gut getakteten
Bus (etwa in der Simulation oder zwischen wenigen, synchron getakteten FPGAs)
zu betreiben und zu verstehen. Für den Betrieb an einem echten, gemischten
CAN-Bus wären die obigen Punkte nachzurüsten (siehe Abschnitt 8).

---

## 4. Der Controller `can_mac.v`

`can_mac.v` ist der speicher-gemappte Controller, der `can_tx`/`can_rx` an den
Systembus hängt. Der Prozessor spricht ihn über einen Registerblock an. Als
Basisadresse dient im Projekt z. B. **0x0200_2000**; der Offset ist jeweils
`addr[7:0]`.

| Offset | Zugriff | Name | Bedeutung |
|---|---|---|---|
| 0x00 | W | TX_ID | Bits 10..0 = CAN-ID (11 Bit) |
| 0x04 | W | TX_DLC | Bits 3..0 = Datenlänge 0 bis 8 |
| 0x08 | W | TX_DATA_LO | Datenbytes 0..3 (Byte 0 = Bits 7..0) |
| 0x0C | W | TX_DATA_HI | Datenbytes 4..7 |
| 0x10 | W | TX_START | Schreiben startet das Senden, wenn nicht busy |
| 0x10 | R | TX_STAT | Bit 0 = tx_busy |
| 0x14 | R | RX_STAT | Bit 0 = rx_pending, Bit 1 = crcok, Bit 2 = rx_busy |
| 0x18 | R | RX_ID | Bits 10..0 = empfangene CAN-ID |
| 0x1C | R | RX_DLC | Bits 3..0 = empfangene Datenlänge |
| 0x20 | R | RX_DATA_LO | empfangene Datenbytes 0..3 |
| 0x24 | R | RX_DATA_HI | empfangene Datenbytes 4..7 |
| 0x28 | W | RX_ACK | Schreiben quittiert/löscht rx_pending |

Der typische **Sendeablauf** aus Softwaresicht:

1. Prüfen, dass `TX_STAT` Bit 0 (tx_busy) gleich 0 ist (Sender frei).
2. `TX_ID`, `TX_DLC`, `TX_DATA_LO`, `TX_DATA_HI` beschreiben.
3. In `TX_START` schreiben – der Sender beginnt.

Der typische **Empfangsablauf** (Polling):

1. `RX_STAT` lesen und Bit 0 (rx_pending) prüfen.
2. Ist etwas da, `RX_ID`, `RX_DLC`, `RX_DATA_LO`, `RX_DATA_HI` auslesen.
   (Bit 1 `crcok` sagt, ob der Rahmen fehlerfrei war.)
3. In `RX_ACK` schreiben, um `rx_pending` zu löschen und Platz für den nächsten
   Rahmen zu schaffen.

---

## 5. Rohes CAN programmieren (C)

Bevor wir zu CANopen kommen, lohnt es sich, den Controller einmal "nackt"
anzusprechen. Das zeigt, worauf CANopen aufsetzt.

### 5.1 Byte-Reihenfolge

Die acht möglichen Datenbytes werden in zwei 32-Bit-Register verpackt:

- `TX_DATA_LO` enthält die Bytes 0 bis 3, **Byte 0 in den untersten 8 Bit**
  (Bits 7..0), Byte 1 in Bits 15..8, Byte 2 in Bits 23..16, Byte 3 in Bits
  31..24.
- `TX_DATA_HI` enthält analog die Bytes 4 bis 7.

Auf dem Bus geht Byte 0 zuerst heraus, innerhalb jedes Bytes das MSB zuerst.
Für den Empfang gilt dieselbe Aufteilung mit `RX_DATA_LO`/`RX_DATA_HI`.

### 5.2 Senden und Empfangen

```c
#include <stdint.h>

/* Basisadresse des CAN-Controllers (siehe B-speicherkarte.md) */
#define CAN_BASE   0x02002000u

#define CAN_TX_ID        (*(volatile uint32_t *)(CAN_BASE + 0x00))
#define CAN_TX_DLC       (*(volatile uint32_t *)(CAN_BASE + 0x04))
#define CAN_TX_DATA_LO   (*(volatile uint32_t *)(CAN_BASE + 0x08))
#define CAN_TX_DATA_HI   (*(volatile uint32_t *)(CAN_BASE + 0x0C))
#define CAN_TX_START     (*(volatile uint32_t *)(CAN_BASE + 0x10))
#define CAN_TX_STAT      (*(volatile uint32_t *)(CAN_BASE + 0x10))
#define CAN_RX_STAT      (*(volatile uint32_t *)(CAN_BASE + 0x14))
#define CAN_RX_ID        (*(volatile uint32_t *)(CAN_BASE + 0x18))
#define CAN_RX_DLC       (*(volatile uint32_t *)(CAN_BASE + 0x1C))
#define CAN_RX_DATA_LO   (*(volatile uint32_t *)(CAN_BASE + 0x20))
#define CAN_RX_DATA_HI   (*(volatile uint32_t *)(CAN_BASE + 0x24))
#define CAN_RX_ACK       (*(volatile uint32_t *)(CAN_BASE + 0x28))

/* Statusbits */
#define TX_BUSY       (1u << 0)   /* in TX_STAT */
#define RX_PENDING    (1u << 0)   /* in RX_STAT */
#define RX_CRCOK      (1u << 1)   /* in RX_STAT */
#define RX_BUSY       (1u << 2)   /* in RX_STAT */

/* Eine CAN-Nachricht abschicken.
 *   id  : 11-Bit-CAN-ID
 *   dlc : Datenlaenge 0..8
 *   lo  : Bytes 0..3 (Byte0 in Bits 7..0)
 *   hi  : Bytes 4..7
 */
void can_send(uint32_t id, uint32_t dlc, uint32_t lo, uint32_t hi)
{
    while (CAN_TX_STAT & TX_BUSY)   /* warten, bis der Sender frei ist */
        ;
    CAN_TX_ID      = id & 0x7FFu;   /* nur 11 Bit */
    CAN_TX_DLC     = dlc & 0xFu;    /* 0..8 */
    CAN_TX_DATA_LO = lo;
    CAN_TX_DATA_HI = hi;
    CAN_TX_START   = 1;             /* Senden starten */
}

/* Eine empfangene Nachricht abholen (Polling).
 * Rueckgabe 1 = Nachricht geliefert, 0 = nichts da.
 * Bei Rueckgabe 1 enthalten *id/*dlc/*lo/*hi die Daten,
 * *crcok sagt, ob der Rahmen fehlerfrei war.
 */
int can_poll(uint32_t *id, uint32_t *dlc,
             uint32_t *lo, uint32_t *hi, int *crcok)
{
    uint32_t st = CAN_RX_STAT;
    if (!(st & RX_PENDING))
        return 0;                  /* nichts empfangen */

    *crcok = (st & RX_CRCOK) ? 1 : 0;
    *id    = CAN_RX_ID & 0x7FFu;
    *dlc   = CAN_RX_DLC & 0xFu;
    *lo    = CAN_RX_DATA_LO;
    *hi    = CAN_RX_DATA_HI;

    CAN_RX_ACK = 1;                /* rx_pending loeschen, Platz schaffen */
    return 1;
}
```

Ein einzelnes Datenbyte aus den gepackten Registern holt man mit einer
Schiebe-/Maskieroperation, z. B. Byte 2:

```c
uint8_t byte2 = (uint8_t)((lo >> 16) & 0xFF);
```

Mehr Beispiele und den Bezug zum fertigen Stack-Code zeigt
`K3-code-canopen.md`.

---

## 6. CANopen im Detail

CANopen (hier nach **CiA 301**) macht aus den rohen Botschaften ein genormtes
Gerätemodell. Jeder Knoten hat eine konfigurierbare **Node-ID** (`NODEID`), ein
Objektverzeichnis mit seinen Parametern, eine Zustandsmaschine und mehrere
standardisierte Dienste. Die folgende Darstellung entspricht der Umsetzung in
`canopen.c`.

### 6.1 Das COB-ID-Schema

Jede CANopen-Botschaft bekommt ihre CAN-ID nach einem festen Schema, dem
**Communication Object Identifier (COB-ID)**: die oberen 4 Bit sind der
Funktionscode, die unteren 7 Bit die Node-ID.

| Dienst | COB-ID | Richtung / Zweck |
|---|---|---|
| NMT | 0x000 | Netzwerk-Management (an alle), immer höchste Priorität |
| SYNC | 0x080 | Synchronisations-Botschaft |
| Emergency | 0x080 + id | Fehlermeldung eines Knotens |
| TPDO1 | 0x180 + id | Prozessdaten, Knoten sendet (Transmit PDO) |
| RPDO1 | 0x200 + id | Prozessdaten, Knoten empfängt (Receive PDO) |
| SDO-TX | 0x580 + id | SDO-Antwort, Server nach Client |
| SDO-RX | 0x600 + id | SDO-Anfrage, Client nach Server |
| Heartbeat / NMT-Error | 0x700 + id | Lebenszeichen und Bootup |

Weil NMT die COB-ID 0x000 hat (lauter führende Nullen), hat es auf dem Bus die
höchste Priorität – genau wie in Abschnitt 2.3 beschrieben.

### 6.2 Die NMT-Zustandsmaschine

Das Netzwerk-Management (NMT) legt fest, in welchem Betriebszustand ein Knoten
ist. Nach dem Einschalten durchläuft er automatisch *Initialisierung* und
sendet dann seine Bootup-Nachricht; danach ist er *Pre-Operational*. Ein
NMT-Master steuert die weiteren Übergänge über Botschaften auf COB-ID 0x000.

| Zustand | Was läuft | Was nicht läuft |
|---|---|---|
| Initialisierung | interner Hochlauf, danach Bootup senden | keine PDOs, keine SDOs |
| Pre-Operational | SDO, Heartbeat, NMT | keine PDOs |
| Operational | SDO, Heartbeat, NMT, TPDO, RPDO | – (alles aktiv) |
| Stopped | nur NMT und Heartbeat | keine PDOs, keine SDOs |

Die NMT-Botschaft hat in Byte 0 das Kommando und in Byte 1 die adressierte
Node-ID (0 = alle Knoten):

| Byte 0 | Kommando | Wirkung |
|---|---|---|
| 0x01 | Start | nach Operational wechseln |
| 0x02 | Stop | nach Stopped wechseln |
| 0x80 | Enter Pre-Operational | nach Pre-Operational wechseln |
| 0x81 | Reset Node | zurücksetzen, nach Pre-Op, Bootup erneut senden |
| 0x82 | Reset Communication | Kommunikation zurücksetzen, nach Pre-Op, Bootup erneut senden |

Ein knapper Ausschnitt im Stil von `canopen.c`, der eine NMT-Botschaft
verarbeitet:

```c
/* NMT-Zustaende */
enum { NMT_INIT, NMT_PREOP, NMT_OPERATIONAL, NMT_STOPPED };

static int nmt_state = NMT_PREOP;   /* nach Bootup */

void handle_nmt(uint32_t lo)
{
    uint8_t cmd  = (uint8_t)(lo & 0xFF);          /* Byte 0 */
    uint8_t node = (uint8_t)((lo >> 8) & 0xFF);   /* Byte 1 */

    if (node != 0 && node != NODEID)
        return;                                   /* nicht an uns adressiert */

    switch (cmd) {
    case 0x01: nmt_state = NMT_OPERATIONAL; break;   /* Start */
    case 0x02: nmt_state = NMT_STOPPED;     break;   /* Stop  */
    case 0x80: nmt_state = NMT_PREOP;       break;   /* Enter Pre-Op */
    case 0x81:                                       /* Reset Node */
    case 0x82:                                       /* Reset Comm */
        nmt_state = NMT_PREOP;
        send_bootup();                               /* Bootup erneut */
        break;
    }
}
```

### 6.3 Heartbeat und Bootup

Beim Start sendet jeder Knoten **einmal** eine Bootup-Nachricht: ein
Heartbeat-Frame auf COB-ID **0x700 + NODEID** mit einem einzigen Datenbyte
**0x00**. Das signalisiert dem Netz: "Ich bin da, ich bin jetzt
Pre-Operational."

Danach arbeitet der **Heartbeat-Producer**: Er sendet zyklisch auf **0x700 +
NODEID** ein Byte mit dem aktuellen NMT-Zustand. Das Intervall in Millisekunden
steht im Objektverzeichnis unter **0x1017** (Heartbeat-Producer-Zeit). So kann
jeder Teilnehmer erkennen, ob ein Knoten noch lebt und in welchem Zustand er
ist.

```c
void send_bootup(void)
{
    can_send(0x700 + NODEID, 1, 0x00, 0);   /* ein Datenbyte = 0x00 */
}

/* periodisch aufgerufen, Intervall = OD-Eintrag 0x1017 (ms) */
void heartbeat_tick(void)
{
    uint8_t state;
    switch (nmt_state) {
    case NMT_STOPPED:     state = 0x04; break;
    case NMT_OPERATIONAL: state = 0x05; break;
    case NMT_PREOP:       state = 0x7F; break;
    default:              state = 0x00; break;
    }
    can_send(0x700 + NODEID, 1, state, 0);
}
```

### 6.4 SDO-Server: Parameter lesen und schreiben

Der **SDO-Dienst (Service Data Object)** dient dem gezielten Lesen und
Schreiben von Objekten im Objektverzeichnis. Ein Client schickt eine Anfrage auf
**0x600 + NODEID**, der Server antwortet auf **0x580 + NODEID**. Für kleine
Werte (bis 4 Byte) nutzt man die **expedited**-Variante: Anfrage und Antwort
passen in je einen Rahmen.

Der Aufbau einer SDO-Botschaft: Byte 0 ist das Command-Byte (Spezifier), Byte 1
und 2 der Objekt-Index (little-endian), Byte 3 der Sub-Index, Byte 4 bis 7 die
Daten.

**Upload (Client liest ein Objekt):**

- Anfrage: Command 0x40, Index + Sub.
- Antwort des Servers, Command je nach Objektgröße:

| Command | Bedeutung |
|---|---|
| 0x43 | expedited Upload-Antwort, 4 Byte gültig |
| 0x4B | expedited Upload-Antwort, 2 Byte gültig |
| 0x4F | expedited Upload-Antwort, 1 Byte gültig |

**Download (Client schreibt ein Objekt):**

- Anfrage: Command 0x2x (mit Größenangabe), Index + Sub + Daten.
- Antwort bei Erfolg: Command **0x60** (Download bestätigt).

**Abbruch (Abort):** Geht etwas schief, antwortet der Server mit Command
**0x80** und einem 4-Byte-Abort-Code in Byte 4..7:

| Abort-Code | Bedeutung |
|---|---|
| 0x06020000 | Objekt nicht vorhanden |
| 0x06010002 | falscher Zugriff (z. B. Schreiben auf Nur-Lese-Objekt) |

**Beispiel Upload** – Client liest 0x6000 (digitaler Eingang, 1 Byte, Wert
0xA5) von einem Knoten mit NODEID 5:

```
Anfrage  (COB 0x605):  40 00 60 00 00 00 00 00
Antwort  (COB 0x585):  4F 00 60 00 A5 00 00 00
                       ^^       ^^ ^^ ^^
                       |        |  |  Index 0x6000 (low,high)
                       |        |  Sub-Index 0
                       |        Command 0x4F = 1 Byte gueltig
                       Daten: A5
```

Ein knapper Ausschnitt eines SDO-Servers im Stil von `canopen.c`:

```c
/* SDO-Anfrage auf 0x600+NODEID verarbeiten, Antwort auf 0x580+NODEID */
void handle_sdo(uint32_t lo, uint32_t hi)
{
    uint8_t  cmd = (uint8_t)(lo & 0xFF);
    uint16_t idx = (uint16_t)(((lo >> 8) & 0xFF) | ((lo >> 8) & 0xFF00));
    uint8_t  sub = (uint8_t)((lo >> 24) & 0xFF);
    uint32_t val;
    int      size;

    if ((cmd & 0xE0) == 0x40) {          /* Upload (lesen) */
        if (od_read(idx, sub, &val, &size)) {
            uint8_t rcmd = (size == 4) ? 0x43 :
                           (size == 2) ? 0x4B : 0x4F;
            uint32_t rlo = rcmd | ((uint32_t)(idx & 0xFF) << 8)
                                | ((uint32_t)(idx >> 8)   << 16)
                                | ((uint32_t)sub          << 24);
            can_send(0x580 + NODEID, 8, rlo, val);
        } else {
            sdo_abort(idx, sub, 0x06020000);   /* nicht vorhanden */
        }
    } else if ((cmd & 0xE0) == 0x20) {   /* Download (schreiben) */
        if (od_write(idx, sub, hi)) {
            uint32_t rlo = 0x60 | ((uint32_t)(idx & 0xFF) << 8)
                                | ((uint32_t)(idx >> 8)   << 16)
                                | ((uint32_t)sub          << 24);
            can_send(0x580 + NODEID, 8, rlo, 0);   /* bestaetigen */
        } else {
            sdo_abort(idx, sub, 0x06010002);   /* falscher Zugriff */
        }
    }
}
```

### 6.5 PDO: Prozessdaten

Während SDO für gelegentliches Konfigurieren gedacht ist, transportieren
**PDOs (Process Data Objects)** die laufenden Prozessdaten – schnell und ohne
Protokoll-Overhead. PDOs laufen nur im Zustand **Operational**.

- **TPDO1** (COB **0x180 + NODEID**): Der Knoten *sendet* damit im
  Operational-Zustand periodisch den digitalen Eingang aus Objekt **0x6000**.
- **RPDO1** (COB **0x200 + NODEID**): Der Knoten *empfängt* damit im
  Operational-Zustand und schreibt den Wert in den digitalen Ausgang **0x6200**.

```c
/* TPDO1 senden: traegt den digitalen Eingang (0x6000) */
void send_tpdo1(void)
{
    if (nmt_state != NMT_OPERATIONAL)
        return;
    uint8_t din = od_digital_input();      /* Objekt 0x6000 */
    can_send(0x180 + NODEID, 1, din, 0);
}

/* RPDO1 empfangen: schreibt den digitalen Ausgang (0x6200) */
void handle_rpdo1(uint32_t lo)
{
    if (nmt_state != NMT_OPERATIONAL)
        return;
    od_set_digital_output((uint8_t)(lo & 0xFF));   /* Objekt 0x6200 */
}
```

Der zeitliche Zusammenhang (wann TPDO, wann RPDO, wie das mit NMT-Start
zusammenspielt) ist in `V12-canopen-fluss-detail.md` ausführlich dargestellt.

### 6.6 Das Objektverzeichnis

Das Objektverzeichnis (Object Dictionary, OD) ist die zentrale Tabelle aller
Parameter eines Knotens, adressiert über Index und Sub-Index. Im Projekt
enthält es mindestens diese Einträge:

| Index | Name | Wert / Bedeutung |
|---|---|---|
| 0x1000 | Device Type | = 0 |
| 0x1017 | Heartbeat-Producer-Zeit | = 1000 ms |
| 0x6000 | 8-Bit digitaler Eingang | = 0xA5, wird per TPDO gesendet |
| 0x6200 | 8-Bit digitaler Ausgang | per RPDO/SDO gesetzt |

So greifen die Dienste ineinander: SDO liest/schreibt diese Objekte gezielt,
TPDO1 verschickt zyklisch 0x6000, RPDO1 beschreibt zyklisch 0x6200, und 0x1017
bestimmt das Heartbeat-Intervall.

---

## 7. Verifikation

Der gesamte Stapel – Hardware plus Software – wird automatisiert geprüft. Das
Skript **`sim_can.sh`** baut `canopen.c` und lässt es auf dem SoC laufen
(`rv32ima_mmu_core` zusammen mit `can_mac`), und zwar gegen einen simulierten
CAN-Master in der Testbench **`tb_canopen.v`**. Mehrere Knoten sind dort über
ein **wired-AND** zum gemeinsamen Bus verbunden – genau das dominant/rezessiv-
Verhalten aus Abschnitt 2.2.

Die Prüfung umfasst fünf Teiltests:

| Nr. | Teiltest | Prüft |
|---|---|---|
| 1 | Bootup / Heartbeat | Knoten sendet Bootup 0x700+id und zyklischen Heartbeat |
| 2 | SDO-Upload | gezieltes Lesen eines Objekts liefert den richtigen Wert |
| 3 | SDO-Download | gezieltes Schreiben wird übernommen und bestätigt |
| 4 | NMT-Start mit TPDO | nach NMT-Start sendet der Knoten TPDO1 |
| 5 | RPDO | empfangenes RPDO1 setzt den digitalen Ausgang 0x6200 |

Das Ergebnis des Laufs lautet:

```
CANopen PASS 5/5
```

Damit sind Bootup/Heartbeat, beide SDO-Richtungen sowie TPDO und RPDO im
Zusammenspiel mit der NMT-Zustandsmaschine nachgewiesen.

---

## 8. Einsatz und Ausblick

### 8.1 Wofür CANopen gut ist

CANopen ist ein in Industrie und Fahrzeugtechnik weit verbreitetes Protokoll
für **verteilte I/O** und Gerätevernetzung: Sensoren, Aktoren, Antriebe,
Steuerungen hängen am selben Zweidraht-Bus und tauschen über ein genormtes
Gerätemodell Daten aus. Dank des COB-ID-Prioritätsschemas kommen wichtige
Nachrichten zuerst durch, und die Zustandsmaschine macht das Hoch- und
Herunterfahren des Netzes beherrschbar. Für ein selbstgebautes SoC ist CANopen
ein greifbares Beispiel dafür, wie aus roher Bitübertragung ein echtes
Anwendungsprotokoll wird.

### 8.2 Nächste Hardware-Schritte (ehrlich)

Die Projekt-Hardware ist bewusst minimal (Abschnitt 3.3). Um an einen echten,
gemischten CAN-Bus zu gehen, wären diese Schritte nötig:

- **Echte Arbitrierung:** `can_tx` müsste während der ID-Phase den Bus
  zurücklesen und die Arbitrierung *verlieren*, sobald es rezessiv (1) sendet,
  aber dominant (0) einer fremden, höherprioren ID zurückliest – dann
  zurückziehen und später erneut senden.
- **Error-Frames und Fehlerzähler:** Error-Frames nach CAN-Norm sowie
  Sende-/Empfangsfehlerzähler (TEC/REC) mit den Zuständen Error-Active,
  Error-Passive und Bus-Off, damit defekte Teilnehmer den Bus nicht blockieren.
- **Extended-Frames:** Unterstützung der 29-Bit-IDs (CAN 2.0B) zusätzlich zum
  jetzigen 11-Bit-Standardformat.
- **Mehr PDOs:** über TPDO1/RPDO1 hinaus weitere PDO-Kanäle und deren
  Konfiguration (PDO-Mapping) im Objektverzeichnis.
- **Linux-Anbindung:** ein **SocketCAN**-Treiber, damit der CAN-Controller
  unter Linux als normale Netzwerk-Schnittstelle (`can0`) erscheint und
  Standard-Werkzeuge wie `candump`/`cansend` nutzbar werden. Das passt zum
  Linux-Baukasten-Fahrplan dieses Projekts.

Mit diesen Erweiterungen würde aus dem heutigen, gut verständlichen Minimal-CAN
ein normnäherer Controller – ohne dass sich an der sauberen Schichtung
(Bit-Ebene, Controller, CANopen) etwas ändern müsste.
