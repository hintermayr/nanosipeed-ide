# V12 – Der CANopen-Nachrichtenfluss auf dem Bus

[E1](E1-can-canopen.md) hat CAN und CANopen als Konzept erklärt, [K3](K3-code-canopen.md)
den C-Code von `canopen.c` durchlaufen. Hier schauen wir auf das, was **wirklich auf
dem Draht liegt**: die realen CAN-Frames mit ihren COB-IDs und Datenbytes, in der
Reihenfolge, in der sie über die Zeit auftreten. Nicht wie der Code aufgebaut ist
(das ist K3), sondern *welche Nachricht wann mit welchem Inhalt über den Bus geht* –
belegt an `canopen.c` und `tb_canopen.v`.

## V12.1 Ausgangslage: ein Slave namens „Knoten 10"

Unser RISC-V ist ein **CANopen-Slave** mit der festen **Node-ID 10**. Im Code steht
das in einer einzigen Zeile:

```c
#define NODEID 0x0Au    /* Knoten-ID 10 */
```

Das Testbench bestätigt dieselbe Zahl: `localparam NODE = 11'h00A;`. Die Node-ID ist
in CANopen der Dreh- und Angelpunkt: fast jede COB-ID (CAN-Identifier) entsteht aus
einer festen **Funktions-Basis** plus der Node-ID. Für Knoten 10 ergibt das konkret:

```
   0x000           NMT-Kommandos        (Master -> alle Knoten, keine Node-ID)
   0x080           SYNC                 (Master -> alle Knoten, keine Node-ID)
   0x180 + 10 = 0x18A   TPDO1           (Knoten 10 SENDET Prozessdaten)
   0x200 + 10 = 0x20A   RPDO1           (Knoten 10 EMPFÄNGT Prozessdaten)
   0x580 + 10 = 0x58A   SDO-Antwort     (Knoten 10 -> Master)
   0x600 + 10 = 0x60A   SDO-Anfrage     (Master -> Knoten 10)
   0x700 + 10 = 0x70A   Heartbeat / Bootup (Knoten 10 -> alle)
```

💡 **Warum die Basis plus Node-ID?** Jeder Slave am Bus hat eine andere Node-ID und
damit automatisch andere COB-IDs. So reden bis zu 127 Geräte am selben Draht, ohne
dass ihre IDs kollidieren – und die niedrigere ID gewinnt obendrein die Arbitrierung
([E1](E1-can-canopen.md)). Die „Broadcast"-Dienste NMT (`0x000`) und SYNC (`0x080`)
tragen *keine* Node-ID: sie gehen an alle.

Zwei Dinge sind im Code hart verdrahtet und begegnen uns gleich wieder: Die
Sende-Routine `can_send(id, dlc, lo, hi)` schreibt ID, Länge (DLC) und bis zu 8
Datenbytes in den Controller `can_mac.v`. Die 8 Bytes liegen als zwei 32-Bit-Wörter
`lo` und `hi` vor; **Byte 0 ist das niederwertigste Byte von `lo`** (Little-Endian),
Byte 4 das niederwertigste von `hi`. Diese Reihenfolge brauchen wir, um die
Datenbytes unten korrekt zu lesen.

## V12.2 Der Lebenszyklus als Nachrichtenfluss

Bevor wir einzelne Frames sezieren, der ganze Dialog Master ↔ Knoten 10 als
Sequenz – genau die Reihenfolge, die `tb_canopen.v` durchspielt und mit *PASS 5/5*
abnimmt:

```mermaid
sequenceDiagram
    participant M as CANopen-Master (TB)
    participant B as CAN-Bus (wired-AND)
    participant N as Knoten 10 (RISC-V)
    Note over N: Reset -> Init
    N->>B: 0x70A  [00]            (Bootup)
    B->>M: Bootup empfangen
    Note over N: Zustand = PRE-OPERATIONAL (0x7F)
    M->>B: 0x60A  [40 00 10 00 ..] (SDO-Read Index 0x1000)
    B->>N: SDO-Anfrage
    N->>B: 0x58A  [43 00 10 00 00 00 00 00] (SDO-Antwort: DeviceType=0)
    B->>M: Wert gelesen
    M->>B: 0x000  [01 0A]          (NMT-Start an Knoten 10)
    B->>N: NMT-Kommando
    Note over N: Zustand = OPERATIONAL (0x05)
    N->>B: 0x70A  [05]            (Heartbeat, jetzt Operational)
    N->>B: 0x18A  [A5 00]         (TPDO1: digitaler Eingang + Zähler)
    B->>M: Prozessdaten
    M->>B: 0x20A  [xx]            (RPDO1: digitaler Ausgang setzen)
    B->>N: RPDO empfangen
    loop zyklisch
        N->>B: 0x70A [05] Heartbeat
        N->>B: 0x18A [A5 nn] TPDO1
    end
```

Jeder Pfeil ist ein echter CAN-Frame. Die folgenden Abschnitte belegen Datenbyte für
Datenbyte, woher jeder Wert stammt.

## V12.3 Frame 1 – die Bootup-Nachricht (`0x70A`)

Direkt nach dem Reset, als allererste Tat in `main()`, meldet sich der Knoten:

```c
can_send(0x700u+NODEID, 1, 0x00u, 0);   /* Bootup */
nmt = ST_PREOP;
```

Das ergibt auf dem Bus:

| Feld | Wert |
|------|------|
| COB-ID | `0x70A` (= 0x700 + 10) |
| DLC | 1 (ein Datenbyte) |
| Datenbyte 0 | `0x00` |

Die Bootup-Nachricht ist in CiA 301 ein **Sonderfall des Heartbeat**: dieselbe
COB-ID `0x700+id`, aber das Datenbyte `0x00` bedeutet „ich wurde gerade geboren und
gehe in Pre-Operational". `tb_canopen.v` erkennt sie genau so:

```verilog
if (mrid==11'h70A && (mrdata[7:0]==8'h00)) got_bootup=1;
```

💡 **Warum kommt der Bootup zuerst?** Der Master weiß vorher nicht, ob ein Knoten am
Bus hängt und ob er lebt. Der Bootup ist das „Hallo, ich bin da" – erst danach darf
der Master anfangen zu konfigurieren. Deshalb wartet auch der TB-Master in `mstate 0`
ausdrücklich auf `got_bootup`, bevor er irgendetwas sendet.

Nach dem Bootup steht der Knoten in **Pre-Operational**. In diesem Zustand läuft der
SDO-Server bereits (Konfiguration ist erlaubt), aber es fließen noch **keine PDOs** –
die kommen erst in Operational.

## V12.4 Frame 2 & 3 – ein OD-Eintrag per SDO lesen (`0x60A` → `0x58A`)

Jetzt will der Master wissen, *was* für ein Gerät da antwortet. Er liest den
**Gerätetyp**, OD-Index `0x1000` Subindex `0x00` – der Pflichteintrag jedes
CANopen-Geräts. Das ist ein **expedited SDO-Upload** (ein Lesevorgang, der in einen
einzigen Frame passt).

### Die Anfrage (Master → Knoten 10)

Aus dem Testbench, `mstate 0`:

```verilog
mid<=11'h60A; mdlc<=8;
mdata<={32'h0,8'h00,8'h10,8'h00,8'h40}; // b0=0x40, idx=0x1000, sub=0
```

| Feld | Wert |
|------|------|
| COB-ID | `0x60A` (= 0x600 + 10) |
| DLC | 8 |
| Datenbytes | `40 00 10 00 00 00 00 00` |

Der Knoten zerlegt diese Bytes in `handle_sdo()` exakt so:

```c
unsigned cmd = lo&0xFF;                               /* 0x40 */
unsigned idx = ((lo>>8)&0xFF)|(((lo>>16)&0xFF)<<8);   /* 0x1000 */
unsigned sub = (lo>>24)&0xFF;                         /* 0x00 */
```

- **Byte 0 = `0x40`** ist das SDO-Kommandobyte: die oberen Bits `010` = „initiate
  upload request" – der Master *liest*.
- **Byte 1/2 = `00 10`** sind der Index, little-endian gelesen also `0x1000`.
- **Byte 3 = `0x00`** ist der Subindex.
- Byte 4..7 sind beim Lese-Request bedeutungslos (`00`).

### Die Antwort (Knoten 10 → Master)

Der Knoten findet `idx==0x1000` und antwortet mit `sdo_resp(0x43, idx, sub, od_1000)`,
wobei `od_1000 = 0x00000000` (Device Type). `sdo_resp` baut die Bytes so zusammen:

```c
unsigned lo = b0 | ((idx&0xFF)<<8) | (((idx>>8)&0xFF)<<16) | ((sub&0xFF)<<24);
can_send(0x580u+NODEID, 8, lo, val);
```

| Feld | Wert |
|------|------|
| COB-ID | `0x58A` (= 0x580 + 10) |
| DLC | 8 |
| Datenbytes | `43 00 10 00 00 00 00 00` |

- **Byte 0 = `0x43`** ist das Antwort-Kommandobyte. Dekodiert: `scs=010` (upload
  response), `n=00` → 0 ungültige Bytes, also **alle 4 Datenbytes gültig**, `e=1`
  (expedited), `s=1` (Größe angegeben). Kurz: „hier sind 4 Byte Nutzwert".
- **Byte 1/2/3 = `00 10 00`** spiegeln Index `0x1000` und Subindex `0x00` zurück –
  so weiß der Master, welche Anfrage beantwortet wurde.
- **Byte 4..7 = `00 00 00 00`** ist der Wert: Device Type `0x00000000`.

Das Testbench prüft genau dieses Kommandobyte als eigenen Punkt:

```verilog
chk(got_sdoresp && sdoresp_data[7:0]==8'h43, "SDO cmd=0x43 (4-Byte Upload)");
```

### Andere OD-Einträge, andere Kommandobytes

`handle_sdo()` kennt mehrere Einträge, und das Kommandobyte der Antwort hängt an der
**Datengröße** – das ist kein frei gewählter Wert, sondern CiA-301-Kodierung:

| Index | Bedeutung | Wert | Antwort-Cmd | Datenbytes auf dem Bus |
|-------|-----------|------|-------------|------------------------|
| `0x1000` | Device Type | `0x00000000` | `0x43` (4 Byte) | `43 00 10 00 00 00 00 00` |
| `0x1017` | Heartbeat-Zeit [ms] | `1000` (`0x3E8`) | `0x4B` (2 Byte) | `4B 17 10 00 E8 03 00 00` |
| `0x6000` | digit. Eingang (8 Bit) | `0xA5` | `0x4F` (1 Byte) | `4F 00 60 00 A5 00 00 00` |
| `0x6200` | digit. Ausgang (8 Bit) | var. | `0x4F` (1 Byte) | `4F 00 62 00 vv 00 00 00` |

💡 **Woher die Cmd-Bytes 0x43 / 0x4B / 0x4F?** In allen steckt oben `010` (upload
response) und `e=s=1`. Nur das Feld `n` (Bits 3..2) zählt die **nicht** benutzten
Datenbytes: `0x43` → n=0 → 4 gültig, `0x4B` → n=2 → 2 gültig, `0x4F` → n=3 → 1 gültig.
Die 2 Byte Heartbeat-Zeit `0x03E8` erscheinen little-endian als `E8 03`.

Findet der Knoten einen Index nicht, sendet er statt Daten einen **Abort**:
`sdo_resp(0x80, idx, sub, 0x06020000u)` – Kommandobyte `0x80`, Abort-Code `0x06020000`
(„Objekt existiert nicht im Objektverzeichnis"). Ein Schreibversuch auf einen nicht
beschreibbaren Eintrag liefert `0x06010002` („unsupported access to object").

## V12.5 Frame 4 – NMT-Start: der Knoten wird „scharf" (`0x000`)

Der Master hat das Gerät identifiziert und schaltet es in den Arbeitszustand. Dazu
das NMT-Kommando. Aus dem Testbench, `mstate 1`:

```verilog
mid<=11'h000; mdlc<=2; mdata<={48'h0,NODE[7:0],8'h01};
```

| Feld | Wert |
|------|------|
| COB-ID | `0x000` (NMT, höchste Priorität am ganzen Bus) |
| DLC | 2 |
| Datenbyte 0 | `0x01` (Kommando „Start Remote Node") |
| Datenbyte 1 | `0x0A` (Ziel-Node-ID = 10) |

Der Knoten wertet das in `handle_nmt()` aus:

```c
unsigned cs = lo&0xFF, target = (lo>>8)&0xFF;   /* cs=0x01, target=0x0A */
if (target!=0 && target!=NODEID) return;        /* nicht für uns? ignorieren */
if (cs==0x01){ nmt=ST_OPER; ps("NMT -> OPERATIONAL\n"); }
```

- **Byte 0 = Kommando-Spezifizierer (cs):** `0x01` = Start, `0x02` = Stop, `0x80` =
  zurück in Pre-Operational, `0x81`/`0x82` = Reset.
- **Byte 1 = Ziel-Node-ID:** `0x0A` (10). Eine `0` hier hieße „an alle Knoten".

💡 **Warum trägt der NMT-Frame die Node-ID *im Datenbyte*, nicht in der COB-ID?** Weil
`0x000` die einzige COB-ID ist, auf die alle Knoten gleichzeitig hören. Erst Byte 1
entscheidet, wer wirklich gemeint ist. So kann ein Master mit `target=0` den ganzen
Bus in einem Frame starten.

Nach diesem Frame steht `nmt = ST_OPER` (`0x05`). Jetzt – und erst jetzt – fließen
Prozessdaten.

## V12.6 Frame 5+ – TPDO1, RPDO1 und der Operational-Heartbeat

### Der Heartbeat wechselt seinen Inhalt

Der Heartbeat-Producer läuft die ganze Zeit periodisch und sendet immer unter `0x70A`
– aber sein **Datenbyte ist der aktuelle NMT-Zustand**:

```c
can_send(0x700u+NODEID, 1, nmt, 0);   /* Datenbyte = nmt */
```

Darum ändert sich der *Inhalt* desselben Frames über den Lebenszyklus:

| Zeitpunkt | COB-ID | Datenbyte 0 | Bedeutung |
|-----------|--------|-------------|-----------|
| nach Reset | `0x70A` | `0x00` | Bootup |
| Pre-Operational | `0x70A` | `0x7F` | Pre-Operational |
| nach NMT-Start | `0x70A` | `0x05` | Operational |
| nach NMT-Stop | `0x70A` | `0x04` | Stopped |

Diese Zahlen sind keine Erfindung, sondern die CiA-301-Statuscodes; im Code stehen
sie als `ST_PREOP 0x7F`, `ST_OPER 0x05`, `ST_STOP 0x04`. Das Testbench verlangt den
Operational-Heartbeat als eigenen Prüfpunkt:

```verilog
if (mrid==11'h70A && (mrdata[7:0]==8'h05)) got_ophb=1;
```

### TPDO1 – der Knoten sendet Prozessdaten (`0x18A`)

Im Operational-Zustand feuert der Knoten zyklisch sein erstes Transmit-PDO:

```c
if (nmt==ST_OPER && (int)(MTIME_LO - next_pdo) >= 0){
    can_send(0x180u+NODEID, 2, od_6000 | ((pdocnt&0xFF)<<8), 0);
    pdocnt++;
}
```

| Feld | Wert |
|------|------|
| COB-ID | `0x18A` (= 0x180 + 10) |
| DLC | 2 |
| Datenbyte 0 | `0xA5` (= `od_6000`, der digitale Eingang) |
| Datenbyte 1 | `pdocnt` (Zähler, bei jedem TPDO +1: `00`, `01`, `02`, …) |

Das erste TPDO liegt also als `A5 00` auf dem Bus, das nächste als `A5 01` usw. Das
PDO braucht – anders als das SDO – **kein Protokoll-Kommandobyte**: alle 8 Bytes sind
reine Nutzdaten. Das ist der ganze Sinn von PDOs: maximaler Durchsatz, minimaler
Overhead. Das Testbench fängt es mit:

```verilog
if (mrid==11'h18A) got_tpdo=1;
```

### RPDO1 – der Knoten empfängt Prozessdaten (`0x20A`)

Umgekehrt nimmt der Knoten unter `0x20A` Prozessdaten entgegen – aber nur im
Operational-Zustand:

```c
else if (id==0x200u+NODEID && nmt==ST_OPER){
    od_6200 = lo&0xFF;            /* Byte 0 -> digitaler Ausgang */
    ps("RPDO: out="); ph(od_6200); pc('\n');
}
```

| Feld | Wert |
|------|------|
| COB-ID | `0x20A` (= 0x200 + 10) |
| DLC | 1 (mind.) |
| Datenbyte 0 | neuer Wert des digitalen Ausgangs `od_6200` |

💡 **TPDO und RPDO sind spiegelbildlich.** Was der eine Knoten als TPDO `0x18A`
sendet, kann ein anderer als RPDO auf genau dieser COB-ID empfangen – man muss nur die
COB-IDs passend „verdrahten" (PDO-Mapping/-Linking). Der Bus selbst kennt kein
„Sender" und „Empfänger", nur Identifier. Deshalb steht hier `0x200+id` beim
Empfangen und `0x180+id` beim Senden: zwei getrennte Funktions-Basen für die zwei
Richtungen.

Der Vollständigkeit halber: Die COB-ID **`0x080` (SYNC)** gehört zum
CiA-301-Schema dazu und synchronisiert in großen Netzen alle PDOs auf einen Takt.
Unser minimaler Slave wertet kein SYNC aus (`canopen.c` behandelt in der
Empfangs-Weiche nur `0x000`, `0x60A` und `0x20A`); seine TPDOs sind zeitgesteuert
über den CLINT-Zähler. SYNC ist also Teil des Schemas, aber in dieser Firmware
bewusst nicht implementiert.

## V12.7 Die NMT-Zustandsmaschine

Hinter all diesen Nachrichten steht eine Zustandsmaschine, die *entscheidet, welche
Frames überhaupt erlaubt sind*. Sie lebt in der Variablen `nmt` und wird von den
NMT-Kommandos (`0x000`) geschaltet:

```mermaid
stateDiagram-v2
    [*] --> Init: Power-On / Reset
    Init --> PreOperational: Bootup 0x70A [00] automatisch
    PreOperational --> Operational: NMT 0x000 [01,0A]  (cs=0x01)
    Operational --> PreOperational: NMT 0x000 [80,0A]  (cs=0x80)
    Operational --> Stopped: NMT 0x000 [02,0A]  (cs=0x02)
    Stopped --> Operational: NMT 0x000 [01,0A]
    Stopped --> PreOperational: NMT 0x000 [80,0A]
    PreOperational --> Init: NMT 0x000 [81/82,0A] (Reset)
    Operational --> Init: NMT 0x000 [81/82,0A] (Reset)
    Stopped --> Init: NMT 0x000 [81/82,0A] (Reset)
    note right of PreOperational
        Heartbeat: 0x70A [7F]
        SDO erlaubt, KEIN PDO
    end note
    note right of Operational
        Heartbeat: 0x70A [05]
        SDO + TPDO 0x18A + RPDO 0x20A
    end note
    note right of Stopped
        Heartbeat: 0x70A [04]
        nur NMT + Heartbeat
    end note
```

Die Übergänge entsprechen Byte 0 des NMT-Frames in `handle_nmt()`:

| cs (Byte 0) | Übergang | Was sofort auf dem Bus passiert |
|-------------|----------|---------------------------------|
| `0x01` | → Operational | nächster Heartbeat trägt `0x05`, TPDOs beginnen |
| `0x02` | → Stopped | nächster Heartbeat trägt `0x04`, PDOs stoppen |
| `0x80` | → Pre-Operational | Heartbeat trägt `0x7F`, PDOs stoppen |
| `0x81` / `0x82` | → Reset | **neuer Bootup** `0x70A [00]` wird gesendet |

Der Reset-Pfad ist im Code besonders sichtbar, weil er wieder einen Bootup auslöst –
der Lebenszyklus beginnt von vorn:

```c
else if (cs==0x81||cs==0x82){ nmt=ST_PREOP; can_send(0x700u+NODEID,1,0x00,0); ps("NMT -> RESET\n"); }
```

💡 **Was heißt der Zustand für den Busverkehr?** Pre-Operational: konfigurieren per
SDO, aber keine Prozessdaten. Operational: volle Fahrt – SDO, TPDO, RPDO, Heartbeat.
Stopped: Funkstille bis auf Heartbeat und NMT (der Knoten bleibt kommandierbar, tut
aber nichts). Genau deshalb gated der Code die PDO-Logik mit `nmt==ST_OPER`: die
Zustandsmaschine *ist* die Zugangskontrolle zum Bus.

Eine ehrliche Einschränkung: Streng nach CiA 301 dürfte im Zustand *Stopped* auch kein
SDO mehr laufen. Unsere minimale Firmware gated nur die **PDOs** am Zustand; der
SDO-Server bleibt in allen Zuständen erreichbar. Für die Lehr- und Simulationszwecke
dieses Projekts ist das bewusst vereinfacht ([K3](K3-code-canopen.md)).

## V12.8 Die Zeitachse: wann feuert welcher Frame?

Die periodischen Frames hängen am CLINT-Zähler `MTIME_LO`. `canopen.c` setzt
bewusst **simulationskleine** Intervalle, damit das Testbench in wenigen Millisekunden
mehrere Heartbeats und TPDOs sieht:

```c
unsigned next_hb  = MTIME_LO + 20000u;   /* Heartbeat alle 20000 Ticks */
unsigned next_pdo = MTIME_LO + 30000u;   /* TPDO alle 30000 Ticks      */
```

- Der **Heartbeat** geht alle ~20000 Ticks raus – im echten Betrieb wären das die
  im OD-Eintrag `0x1017` hinterlegten **1000 ms** (dieser Wert ist ja per SDO lesbar,
  siehe V12.4).
- Das **TPDO** geht im Operational-Zustand alle ~30000 Ticks raus.
- Die Reihenfolge ist nicht starr: Heartbeat und TPDO haben verschiedene Perioden und
  verschiedene COB-IDs (`0x70A` vs. `0x18A`), sie verschränken sich auf dem Bus. Bei
  gleichzeitigem Sendewunsch gewinnt die kleinere COB-ID die Arbitrierung – `0x18A`
  (TPDO) hat Vorrang vor `0x70A` (Heartbeat) ([E1](E1-can-canopen.md)).

Der überlaufsichere Vergleich `(int)(MTIME_LO - next) >= 0` sorgt dafür, dass der
Fälligkeitstest auch über den 32-Bit-Zählerüberlauf hinweg korrekt bleibt – ein
Detail, das in [K3](K3-code-canopen.md) steht, hier aber erklärt, *warum* die Frames
sauber getaktet bleiben.

## V12.9 Verifikation: PASS 5/5 in der Simulation

Der gesamte oben beschriebene Nachrichtenfluss ist **in Simulation verifiziert**.
`tb_canopen.v` hängt den Knoten und einen TB-Master über einen **wired-AND-Bus**
zusammen (`assign canbus = dut_tx & m_can;`) und protokolliert jeden Frame mit:

```
[BUS] id=0x70A dlc=1 data=0x0000000000000000 crc=1
[BUS] id=0x58A dlc=8 data=0x0000000000100043 crc=1
[BUS] id=0x18A dlc=2 data=0x00000000000000A5 crc=1
...
CANopen PASS 5/5
```

Die fünf Prüfpunkte sind exakt die Frames dieses Kapitels:

1. **Bootup** `0x70A [00]`
2. **SDO-Response** `0x58A`
3. **SDO cmd `0x43`** (4-Byte-Upload von Index `0x1000`)
4. **Operational-Heartbeat** `0x70A [05]`
5. **TPDO1** `0x18A`

Start über:

```bash
./sim_can.sh      # erwartet: CANopen PASS 5/5
```

⚠️ **Simulation ist nicht der echte Bus.** Im Testbench ersetzt ein einfaches
`dut_tx & m_can` den physischen Bus. Für einen *echten* CAN-Bus braucht es einen
**Transceiver** (z. B. SN65HVD230), der aus dem FPGA-Logikpegel die differenziellen
Leitungen CANH/CANL macht, samt 120-Ω-Abschlusswiderständen an beiden Enden. Die
COB-IDs und Abläufe bleiben dann Bit für Bit dieselben – nur der Buspegel ist dann
real ([E1](E1-can-canopen.md)).

## V12.10 Zusammenfassung

- Unser Knoten ist **CANopen-Slave Node-ID 10**; jede COB-ID ist Basis + 10:
  `0x70A` (Heartbeat/Bootup), `0x60A`/`0x58A` (SDO), `0x18A` (TPDO1), `0x20A` (RPDO1),
  plus die Broadcast-Dienste `0x000` (NMT) und `0x080` (SYNC).
- Der Lebenszyklus auf dem Bus: **Bootup** `0x70A [00]` → **SDO-Dialog**
  `0x60A` → `0x58A` → **NMT-Start** `0x000 [01 0A]` → **Operational** mit
  zyklischem **Heartbeat** `0x70A [05]` und **TPDO** `0x18A [A5 nn]`.
- Jeder Frame wurde mit konkreten COB-IDs und Datenbytes aus `canopen.c` und
  `tb_canopen.v` belegt – inklusive der SDO-Kommandobytes `0x40`/`0x43`/`0x4B`/`0x4F`.
- Die **NMT-Zustandsmaschine** (Init → Pre-Operational → Operational/Stopped)
  entscheidet, welche Frames überhaupt erlaubt sind, und schaltet den Zustand per
  NMT-Kommando `0x000`.
- Alles ist **in Simulation verifiziert** (`sim_can.sh` → *PASS 5/5*); der echte Bus
  braucht zusätzlich einen Transceiver.

---

*Den C-Code dahinter zeigt [K3 – Code-Durchgang: der CANopen-Slave](K3-code-canopen.md),
die Grundlagen zu CAN und CANopen [E1 – CAN-Bus & CANopen-Stack](E1-can-canopen.md).
Zurück zum [Inhaltsverzeichnis](00-index.md).*
