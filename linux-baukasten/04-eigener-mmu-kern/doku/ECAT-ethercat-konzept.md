# ECAT – EtherCAT verstehen: Funktionsweise, warum kein WIZnet, und der Weg zum FPGA-Slave

## 1. Einleitung – die ehrliche Antwort zuerst

Der Wunsch war: "eine EtherCAT-Schnittstelle mit dem WIZ-Modul". Die ehrliche,
technisch korrekte Antwort lautet: **Das geht nicht.** Man kann aus einem
WIZnet-Modul (W5500) keinen EtherCAT-Teilnehmer machen – weder einen Master noch
einen Slave. Das ist keine Frage von Fleiß oder Geduld, sondern eine Frage des
Prinzips: Der W5500 arbeitet auf einer Ebene, die für EtherCAT grundsätzlich
ungeeignet ist. Weiter unten (Kapitel 4) wird das im Detail begründet.

Damit dieses Kapitel trotzdem nützlich ist, liefert es zwei Dinge, ohne etwas
Falsches vorzutäuschen:

1. **Verständnis** – was EtherCAT wirklich ist, warum es so schnell und so
   exakt synchron ist, und aus welchen Bausteinen ein EtherCAT-Slave besteht.
2. **Einen Fahrplan (Roadmap)** – was es bräuchte, um auf genau dieser Plattform
   (selbstgebauter RISC-V-SoC auf dem Tang Nano 20K, FPGA GW2AR-18) einen
   *echten* EtherCAT-Slave in FPGA-Logik zu bauen – ehrlich benannt mit Aufwand
   und den konkreten Blockern (vor allem: die passende PHY-Hardware fehlt auf dem
   Board).

Wichtig zur Einordnung: Dieses Kapitel beschreibt **kein** gebautes, kein
verifiziertes Hardware-Modul. Es ist reine Dokumentation und ein Fahrplan.
Im Gegensatz dazu ist der WIZnet für **Standard-Ethernet und TCP/IP** eine sehr
gute Wahl – das ist aber eine andere Aufgabe (siehe das separate WIZnet-Kapitel).
Und das Objektverzeichnis-Konzept, das EtherCAT über CoE nutzt, kennen wir schon
aus dem CANopen-Kapitel (CANH).

---

## 2. Was EtherCAT ist und warum es so schnell ist

**EtherCAT** steht für *Ethernet for Control Automation Technology*. Es wurde von
Beckhoff entwickelt, wird von der EtherCAT Technology Group (ETG) gepflegt und ist
in der Norm **IEC 61158** standardisiert. Es ist ein **industrieller
Echtzeit-Feldbus** – gedacht für die deterministische, zyklische Steuerung von
Antrieben, Ventilen, Sensoren und I/O-Modulen in Maschinen und Anlagen.

Der entscheidende Punkt für das Verständnis:

- EtherCAT nutzt **physikalisch ganz normale Ethernet-Rahmen** (100 Mbit/s Fast
  Ethernet, 100BASE-TX). Erkennbar am eigenen **EtherType 0x88A4**.
- EtherCAT ist **nicht TCP/IP**. Es läuft nicht "über" TCP oder UDP. Es setzt
  direkt auf der Ethernet-Schicht auf. Es gibt keinen Verbindungsaufbau, kein
  Routing, keine Sockets im klassischen Sinn.

### 2.1 Das Kernprinzip: "Processing on the fly"

Der große Trick von EtherCAT ist, dass **nicht** für jeden Teilnehmer ein eigener
Frame verschickt und beantwortet wird. Stattdessen:

- Der **Master** (oft ein PC oder eine Steuerung) schickt **einen einzigen
  Ethernet-Frame** auf die Reise.
- Dieser Frame **durchläuft alle Slaves hintereinander** (in Linie oder Ring).
- Jeder Slave liest und schreibt **seine** Datenbereiche **im Vorbeifliegen** des
  Frames – er hält den Frame nicht an, er bearbeitet ihn im Durchlauf und leitet
  ihn sofort weiter. Die Verzögerung pro Slave beträgt nur **wenige
  Nanosekunden**.
- Am Ende der Linie wird der Frame zurückgeschickt und kehrt – durch dieselben
  Slaves hindurch – zum Master zurück.

Dieses "Verarbeiten im Durchlauf" (engl. *processing on the fly*) ist der Grund
für zwei herausragende Eigenschaften:

- **Sehr kurze Zykluszeiten** – oft unter 100 µs für ein komplettes Netz.
- **Exakte Synchronität** – alle Slaves werden faktisch gleichzeitig bedient,
  und mit den Distributed Clocks (siehe Kapitel 3) lassen sich Aktionen
  netzweit auf **Nanosekunden** genau gleichzeitig auslösen.

Ein normales Ethernet-Netz würde für dieselbe Aufgabe pro Teilnehmer ein eigenes
Paket senden und empfangen, mit Switch-Latenzen, Stacks und Pufferzeiten – das ist
um Größenordnungen langsamer und nicht deterministisch.

### 2.2 Topologie

EtherCAT-Slaves haben typischerweise **zwei Ports** (IN und OUT). Dadurch lassen
sie sich zu einer **Linie** oder einem **Ring** verketten. Es braucht keine
Switches: Der Durchlauf-Mechanismus ersetzt sie. Ein Ring bietet zusätzlich
Redundanz (Kabelbruch-Toleranz).

### 2.3 ASCII-Skizze: ein durchlaufender Frame

Ein einziger Frame, der an drei Slaves vorbeifliegt und bei jedem genau dessen
Bereich bearbeitet:

```
   MASTER
     |
     |  (1) sendet EINEN Frame los
     v
  +----------------------------------------------------------+
  | ETH-Header (Ziel/Quelle, EtherType 0x88A4) | EtherCAT-   |
  |                                             | Datagramme  |
  +----------------------------------------------------------+
        |                |                |
        v                v                v
   +---------+      +---------+      +---------+
   | Slave 1 | ---> | Slave 2 | ---> | Slave 3 | ---> (Linienende)
   +---------+      +---------+      +---------+           |
     ESC: liest       ESC: liest       ESC: liest         | kehrt um
     Bereich A,       Bereich B,       Bereich C,         |
     schreibt A',     schreibt B',     schreibt C'        v
     ~ns Delay        ~ns Delay        ~ns Delay     zurueck zum Master
```

Ablauf in Worten:

```
t0  Master baut einen Frame: darin stehen Datenbereiche fuer A, B und C.
t1  Frame erreicht Slave 1: ESC liest/schreibt NUR Bereich A im Durchlauf,
    inkrementiert den Working Counter, leitet den Frame sofort weiter.
t2  Slave 2: dasselbe fuer Bereich B.
t3  Slave 3: dasselbe fuer Bereich C; danach Linienende -> Rueckweg.
t4  Frame laeuft (ueber den zweiten Port jedes Slaves) zum Master zurueck.
t5  Master liest aus demselben Frame alle Eingangsdaten A', B', C' aus.
    => EIN Frame, EIN Umlauf, ALLE Teilnehmer bedient.
```

Der **Working Counter (WKC)** ist dabei die eingebaute Quittung: Jeder Slave, der
einen für ihn bestimmten Datenbereich erfolgreich bearbeitet hat, erhöht diesen
Zähler. Der Master prüft am Ende, ob der WKC den erwarteten Wert hat, und erkennt
so sofort, ob alle Slaves korrekt mitgearbeitet haben.

---

## 3. Die Bausteine eines EtherCAT-Slaves

Ein EtherCAT-Slave kann seine Magie nicht in gewöhnlicher Software auf einer CPU
machen – dafür wäre jede CPU zu langsam und zu unregelmäßig. Das "on the fly"
passiert in dedizierter Hardware: dem **EtherCAT Slave Controller (ESC)**.

Ein ESC ist entweder

- ein **ASIC** (fertiger Chip, z.B. Beckhoff **ET1100** oder **ET1200**), oder
- **ESC-IP in einem FPGA** (eine Logikbeschreibung, die die ESC-Funktion in der
  FPGA-Fabric nachbildet).

Genau dieser zweite Weg wäre auf dem GW2AR-18 denkbar – dazu die Roadmap in
Kapitel 6.

### 3.1 Was der ESC alles leistet

| Baustein | Aufgabe |
| --- | --- |
| Datagramm-Verarbeitung | Liest den durchlaufenden EtherCAT-Frame, erkennt Kommandos und Adressen, bearbeitet die eigenen Bereiche im Durchlauf, erhoeht den Working Counter und leitet den Frame weiter. |
| FMMU (Fieldbus Memory Management Unit) | Bildet logische Prozessdaten-Adressen (die der Master im Frame verwendet) auf den lokalen physischen Speicher des Slaves ab – sogar bitweise. So liest jeder Slave genau "sein Fenster" aus dem gemeinsamen logischen Prozessabbild. |
| SyncManager (SM) | Puffern und synchronisieren den Datenaustausch, damit Master und lokale Anwendung sich nicht gegenseitig halbfertige Daten lesen. Es gibt SM fuer zyklische Prozessdaten und SM fuer die Mailbox. Ueblich sind mindestens 2 bis 4 SyncManager. |
| Distributed Clocks (DC) | Verteilte Uhren. Alle Slaves bekommen eine gemeinsame, auf Nanosekunden abgeglichene Netzzeit. Damit koennen z.B. Antriebe in einer ganzen Maschine exakt gleichzeitig einen Stellwert uebernehmen. |
| EtherCAT State Machine (ESM) | Der Zustandsautomat des Slaves (INIT, PRE-OP, SAFE-OP, OP), gesteuert ueber die Register AL-Control (Wunsch des Masters) und AL-Status (Antwort des Slaves). |
| Mailbox / CoE | Kanal fuer azyklische Daten (Parameter, Diagnose). CoE = CANopen over EtherCAT nutzt dasselbe Objektverzeichnis- und SDO-Konzept wie CANopen. |

### 3.2 Prozessdaten vs. Mailbox

EtherCAT trennt sauber zwischen zwei Arten von Daten:

- **Prozessdaten (PDO, Process Data Objects)** – laufen **zyklisch** und
  deterministisch. Das sind die schnellen Echtzeitdaten: Sollwerte, Istwerte,
  I/O-Zustände. Sie fahren im durchlaufenden Frame mit.
- **Mailbox-Daten** – laufen **azyklisch**, also nur bei Bedarf. Das sind
  Parameter, Konfiguration und Diagnose. Dafür gibt es mehrere
  Mailbox-Protokolle:

| Mailbox-Protokoll | Bedeutung / Zweck |
| --- | --- |
| CoE | CANopen over EtherCAT – Objektverzeichnis und SDO-Zugriffe wie bei CANopen (siehe Kapitel CANH). Der haeufigste Fall. |
| EoE | Ethernet over EtherCAT – tunnelt normales Ethernet/TCP-IP ueber den Bus (z.B. fuer Webserver im Geraet). |
| FoE | File over EtherCAT – Dateiuebertragung, typisch fuer Firmware-Updates. |
| SoE | Servo Drive Profile over EtherCAT – fuer Antriebe nach dem SERCOS-Profil. |

### 3.3 Die EtherCAT-Zustandsmaschine (ESM)

Ein Slave durchläuft beim Hochfahren feste Zustände. Der Master fordert einen
Zustand über das Register **AL-Control** an, der Slave meldet im Register
**AL-Status** zurück, welchen Zustand er tatsächlich erreicht hat (oder einen
Fehlercode).

| Zustand | Mailbox-Kommunikation | Prozessdaten | Bedeutung |
| --- | --- | --- | --- |
| INIT | nein | nein | Grundzustand nach dem Einschalten. Keine Kommunikation ausser den Basisregistern. Master richtet SyncManager fuer die Mailbox ein. |
| PRE-OP (Pre-Operational) | ja | nein | Mailbox laeuft, also Parameter per CoE moeglich. Prozessdaten noch nicht. Hier wird der Slave konfiguriert. |
| SAFE-OP (Safe-Operational) | ja | nur Eingaenge | Der Slave sendet seine Eingangs-Prozessdaten, uebernimmt aber noch KEINE Ausgaenge. Sicherer Zwischenzustand. |
| OP (Operational) | ja | Ein- und Ausgaenge | Vollbetrieb. Ein- und Ausgangs-Prozessdaten laufen zyklisch. Der Normalbetrieb der Anlage. |

Der Weg führt normalerweise aufsteigend **INIT -> PRE-OP -> SAFE-OP -> OP** und
bei Fehlern wieder zurück.

#### Die Übergänge im Einzelnen – wer löst was aus

Jeder Übergang hat einen festen Namen (z.B. "IP" für INIT->PRE-OP) und eine klar
umrissene Aufgabe. Der Master schreibt den Wunschzustand ins Register AL-Control;
der Slave prüft, ob er die Voraussetzungen erfüllt, und meldet über AL-Status
entweder den neuen Zustand oder im Register AL-Status-Code einen Fehlergrund.

| Übergang | Kurzname | Auslöser (Master schreibt AL-Control) | Was der Slave dabei tut | Typischer Fehler |
| --- | --- | --- | --- | --- |
| INIT -> PRE-OP | IP | Zustand PRE-OP anfordern | Mailbox-SyncManager (SM0/SM1) prüfen und aktivieren, Mailbox-Kommunikation starten | Mailbox-SM falsch konfiguriert (Adresse/Länge) |
| PRE-OP -> SAFE-OP | PS | Zustand SAFE-OP anfordern | Prozessdaten-SyncManager (SM2/SM3) und FMMU prüfen, Eingangsdaten beginnen zu laufen | PDO-Mapping ungültig, SM-Länge passt nicht zum FMMU |
| SAFE-OP -> OP | SO | Zustand OP anfordern | Ausgangs-Prozessdaten übernehmen, Vollbetrieb | Master liefert keine gültigen Ausgangsdaten / DC nicht eingerastet |
| OP -> SAFE-OP | OS | Rückfall anfordern (oder Slave erzwingt ihn) | Ausgänge in sicheren Zustand, nur noch Eingänge senden | Watchdog der Prozessdaten abgelaufen |
| beliebig -> INIT | xI | Neustart der Kommunikation | Alle SM/FMMU zurücksetzen | schwerer Fehler, Reinitialisierung |

Wichtig ist die Logik dahinter: Zustände werden **nie übersprungen** (kein direkter
Sprung INIT->OP). Der Master geht Stufe für Stufe hoch und wartet nach jeder Stufe,
bis der Slave sie im AL-Status bestätigt. Bleibt die Bestätigung aus oder kommt ein
Fehlercode, bleibt der Slave auf der letzten gültigen Stufe stehen – das ist das
gleiche Prinzip "nicht blind weiterfahren", das auch die Webserver-Zustandsmaschine
im WIZnet-Kapitel diszipliniert.

### 3.4 FMMU: die Adressabbildung durchgerechnet

Die FMMU ist der Baustein, der EtherCAT so effizient macht: Der Master adressiert im
durchlaufenden Frame **ein einziges, großes logisches Prozessabbild** (bis zu 4 GB
logischer Adressraum), und jeder Slave schneidet sich daraus mit seiner FMMU genau
sein Fenster heraus und legt es auf seinen lokalen physischen Speicher (das
Prozess-RAM im ESC). So muss der Master nicht wissen, an welcher physischen Adresse
im Slave die Daten liegen – er kennt nur die logische.

Eine FMMU-Konfiguration ist im Kern diese Zuordnung:

| FMMU-Feld | Bedeutung | Beispielwert |
| --- | --- | --- |
| Logische Startadresse | Wo im logischen Prozessabbild das Fenster beginnt | 0x0001_0000 |
| Länge | Größe des Fensters in Byte | 4 |
| Logischer Start-Bit / Stopp-Bit | bitgenaue Grenzen (EtherCAT kann bitweise mappen) | 0 / 7 |
| Physische Startadresse | Offset im lokalen ESC-RAM | 0x1000 |
| Physischer Start-Bit | Bit-Offset im lokalen RAM | 0 |
| Richtung | Lesen (Eingänge) oder Schreiben (Ausgänge) | Lesen |

**Durchgerechnetes Beispiel.** Drei Slaves hängen in Linie, jeder hat 4 Byte
Eingangsdaten. Der Master legt ein logisches Prozessabbild an und verteilt es:

| Slave | Logisches Fenster (Master-Sicht) | FMMU bildet ab auf (lokal) | Was dort liegt |
| --- | --- | --- | --- |
| 1 | 0x0001_0000 .. 0x0001_0003 | ESC-RAM 0x1000 .. 0x1003 | 4 Byte I/O von Slave 1 |
| 2 | 0x0001_0004 .. 0x0001_0007 | ESC-RAM 0x1000 .. 0x1003 | 4 Byte I/O von Slave 2 |
| 3 | 0x0001_0008 .. 0x0001_000B | ESC-RAM 0x1000 .. 0x1003 | 4 Byte I/O von Slave 3 |

Entscheidend: Alle drei Slaves haben lokal dasselbe physische RAM-Offset 0x1000 –
aber ihre FMMU ist jeweils auf ein **anderes logisches Fenster** eingestellt. Ein
einziges logisches Lesekommando des Masters (LRD über 12 Byte ab 0x0001_0000) wird
so im Durchlauf von Slave 1 in den Bytes 0..3 bedient, von Slave 2 in den Bytes
4..7, von Slave 3 in den Bytes 8..11 – jeder trifft "im Vorbeifliegen" genau seinen
Ausschnitt. Das ist der Grund, warum ein einziges LRW-Datagramm (Lesen und Schreiben
in einem) ein ganzes Netz zugleich bedienen kann.

Die bitweise Granularität ist kein Luxus: Ein Slave mit 3 digitalen Eingängen belegt
im logischen Abbild nur 3 Bit, nicht 3 Byte. Die FMMU verschiebt und packt diese
Bits passgenau – deshalb sind im obigen FMMU-Feld Start-Bit und Stopp-Bit so wichtig.

### 3.5 SyncManager: Betriebsarten im Detail

Der SyncManager (SM) verhindert, dass zwei Seiten (der durchlaufende Frame und die
lokale Anwendung) **halbfertige** Daten sehen. Er kennt zwei grundverschiedene
Betriebsarten:

| Betriebsart | Einsatz | Prinzip | Konsistenz |
| --- | --- | --- | --- |
| Buffered Mode (3-Buffer) | zyklische Prozessdaten (PDO) | Drei Puffer rotieren: eine Seite schreibt immer in einen freien Puffer, die andere liest stets den zuletzt vollständig geschriebenen | Leser bekommt immer einen vollständigen, konsistenten Datensatz – nie eine Mischung aus alt und neu; es wird nie blockiert |
| Mailbox Mode (1-Buffer, Handshake) | azyklische Mailbox (CoE/FoE/…) | Ein einziger Puffer mit Verriegelung: ist er beschrieben, muss er erst gelesen (geleert) werden, bevor neu geschrieben werden darf | kein Datenverlust; dafür kann der Schreiber warten müssen |

Der **3-Buffer-Mechanismus** ist der Clou für Echtzeitdaten: Weil immer ein freier
Puffer bereitsteht, muss weder der Frame im Durchlauf noch die lokale CPU jemals auf
den anderen warten. Egal wann der Frame vorbeikommt, er findet einen konsistenten
Puffer – und egal wann die Anwendung rechnet, sie blockiert den Bus nicht. Das ist
exakt die Eigenschaft, die EtherCAT seine harte Zyklustreue gibt.

Der **Mailbox-Mode** dagegen darf langsam sein: Parameter und Diagnose kommen nur
gelegentlich, dafür darf nichts verloren gehen – also Handshake statt Rotation.

Typische Zuordnung in einem einfachen Slave:

| SyncManager | Richtung | Betriebsart | Inhalt |
| --- | --- | --- | --- |
| SM0 | Master -> Slave | Mailbox | Mailbox-Ausgang (Parameter hinein) |
| SM1 | Slave -> Master | Mailbox | Mailbox-Eingang (Antworten heraus) |
| SM2 | Master -> Slave | Buffered (3) | Ausgangs-Prozessdaten (Sollwerte) |
| SM3 | Slave -> Master | Buffered (3) | Eingangs-Prozessdaten (Istwerte) |

### 3.6 Distributed Clocks: Offset- und Drift-Kompensation

Distributed Clocks (DC) lösen ein Problem, das normales Ethernet gar nicht kennt:
Alle Slaves sollen eine **gemeinsame Netzzeit** haben, auf **Nanosekunden** genau –
damit z.B. zehn Antriebe in einer Maschine exakt im selben Augenblick einen Stellwert
übernehmen, obwohl der Frame sie physikalisch nacheinander erreicht hat.

DC arbeitet in drei Stufen:

| Stufe | Aufgabe | Mechanismus |
| --- | --- | --- |
| 1. Referenz wählen | Eine Uhr ist die Wahrheit | Der erste DC-fähige Slave stellt die Referenzuhr; alle anderen gleichen sich an ihn an (nicht an den Master – der PC-Takt ist zu unruhig) |
| 2. Offset-Kompensation | Startversatz beseitigen | Jeder Slave misst den **Laufzeitversatz** des Frames bis zu ihm (durch Zeitstempel an Ein- und Ausgangsport) und zieht diesen konstanten Offset von seiner lokalen Uhr ab |
| 3. Drift-Kompensation | Auseinanderlaufen bremsen | Quarze laufen minimal unterschiedlich schnell; der Master liest zyklisch die lokalen Uhren aus, vergleicht sie mit der Referenz und schreibt eine kleine Korrektur – ein geschlossener Regelkreis, der die Uhren dauerhaft zusammenhält |

Die Laufzeitmessung nutzt aus, dass jeder Slave den Frame an beiden Ports mit einem
Zeitstempel versieht. Aus der Differenz der Zeitstempel beim Hin- und Rückweg lässt
sich die Leitungs- und Durchlaufverzögerung jedes einzelnen Slaves exakt bestimmen.
Der Master rechnet daraus für jeden Slave einen individuellen Offset aus – das Ergebnis
ist eine netzweit synchrone Zeit, als hinge jeder Slave an derselben Uhr.

Für einen ersten, einfachen Slave ist DC **optional**: Viele reale Geräte laufen ohne
DC (dann bestimmt der Frame-Durchlauf die Reihenfolge, nicht eine gemeinsame Zeit).
Volle ns-Synchronität ist der aufwendigste Baustein – siehe Roadmap, Schritt 8.

### 3.7 CoE und das Objektverzeichnis – die Brücke zu CANopen

CoE (CANopen over EtherCAT) ist das wichtigste Mailbox-Protokoll, und es ist für
dieses Buch besonders schön, weil es **kein neues Konzept** einführt: Es benutzt exakt
das **Objektverzeichnis** und die **SDO-Zugriffe** aus dem CANopen-Kapitel (CANH).

| CANopen (Kapitel CANH) | CoE (dieses Kapitel) | gemeinsames Konzept |
| --- | --- | --- |
| Objektverzeichnis mit Index/Subindex | identisches Objektverzeichnis | jedes Geräteobjekt hat eine 16-Bit-Index- plus 8-Bit-Subindex-Adresse |
| SDO (Service Data Object) für Parameterzugriff | SDO über die EtherCAT-Mailbox | gezieltes Lesen/Schreiben einzelner Objekte, azyklisch |
| PDO-Mapping-Objekte (0x1600/0x1A00) | identische PDO-Mapping-Objekte | legen fest, welche Objekte zyklisch in die Prozessdaten wandern |
| Geräteprofile (z.B. CiA 402 für Antriebe) | dieselben Profile | ein CiA-402-Antrieb verhält sich an CAN wie an EtherCAT gleich |

Konkret heißt das: Ein Parameter wie "Objekt 0x6040 (Controlword), Subindex 0" wird
bei CANopen per SDO über einen CAN-Rahmen geschrieben – bei CoE per SDO über die
EtherCAT-Mailbox. Der **Transport** ist verschieden (CAN-Bus gegen EtherCAT-Mailbox),
der **Inhalt** ist identisch. Wer das CANopen-Objektverzeichnis verstanden hat, muss
für CoE nur den Briefumschlag tauschen, nicht den Brief.

---

## 4. Warum der WIZnet (W5500) das NICHT kann

Jetzt die Begründung im Detail. Der W5500 ist ein sogenannter **"hardwired
TCP/IP"-Offload-Chip**, angebunden über **SPI**. Seine ganze Daseinsberechtigung
ist es, einer kleinen CPU die TCP/IP-Arbeit **abzunehmen**: Der Chip erledigt
intern Ethernet, IP, ARP, ICMP, TCP und UDP und reicht der CPU nur noch die
**Nutzdaten eines Sockets** weiter. Für normale Internet-Aufgaben ist das
hervorragend – für EtherCAT ist es genau das Falsche.

EtherCAT braucht Zugriff auf die **rohen Ethernet-Frames in der MAC-/PHY-Ebene**
und muss sie **im Durchlauf in Hardware** bearbeiten. Beides kann der W5500
prinzipbedingt nicht bieten.

### 4.1 Gegenüberstellung

| Anforderung von EtherCAT | EtherCAT-Slave-Controller (ESC) | WIZnet W5500 |
| --- | --- | --- |
| Zugriff auf rohe Ethernet-Frames (EtherType 0x88A4) | ja, direkt in der MAC-Ebene | nein, der Chip terminiert TCP/UDP/IP intern und gibt nur Socket-Nutzdaten heraus |
| Processing on the fly (Frame im Durchlauf lesen/schreiben und sofort weiterleiten) | ja, das ist sein Kern | nein, kein Durchleiten, keine Weiterleitung an einen zweiten Port |
| Zwei Ports fuer Linie/Ring | ja (IN/OUT) | nein, nur ein Anschluss |
| Latenz pro Teilnehmer | wenige Nanosekunden | SPI-Transfer paketweise, Mikro- bis Millisekunden, viel zu hoch und zu unregelmaessig |
| Durchsatz zur Anbindung | interne MAC bei 100 Mbit/s Fast Ethernet | SPI mit einigen MBit/s, paketweise – um Groessenordnungen zu langsam |
| Distributed Clocks (ns-genaue Netzzeit) | ja | nein, voellig abwesend |
| Working Counter, FMMU, SyncManager, ESM | ja, in Hardware | nein, keines davon |
| Determinismus / Echtzeit | ja, deterministisch | nein, best effort ueber einen Software-Stack |

### 4.2 Das Grundproblem in einem Satz

Der W5500 arbeitet **oberhalb** der Ebene, auf der EtherCAT lebt: Er versteckt
Ethernet und IP vor der CPU, während EtherCAT genau diese Ethernet-Ebene
**unverfälscht und in Echtzeit** braucht. Ein Chip, der dafür gebaut ist, Frames
zu *verbergen*, kann kein Gerät sein, das Frames im Nanosekundentakt *durchreicht
und mitbearbeitet*. Es ist kein Tuning-Problem, sondern ein Architektur-Problem.

---

## 5. Vergleich: EtherCAT vs. CAN/CANopen vs. Standard-Ethernet (WIZnet)

Zur Einordnung die drei Welten nebeneinander, die in diesem Buch vorkommen:

| Eigenschaft | EtherCAT (dieses Kapitel) | CAN / CANopen (Kapitel CANH) | Standard-Ethernet / TCP-IP (WIZnet-Kapitel) |
| --- | --- | --- | --- |
| Physik | 100BASE-TX, 100 Mbit/s, Ethernet-PHY, 2 Ports | CAN-Bus (verdrillte Zweidrahtleitung), typ. bis 1 Mbit/s | Ethernet, 10/100 Mbit/s (W5500) |
| Grundrahmen | Ethernet-Frame, EtherType 0x88A4 | CAN-Frame (11- oder 29-Bit-Identifier) | Ethernet + IP + TCP/UDP |
| Echtzeit / Determinismus | sehr hoch, Zyklen oft unter 100 us | gut, prioritaetsbasiert ueber Arbitrierung | gering, best effort |
| Synchronitaet | ns-genau ueber Distributed Clocks | keine netzweite ns-Synchronitaet | keine |
| Topologie | Linie oder Ring ohne Switches | Bus (Multidrop) | Stern ueber Switches |
| Parametermodell | Objektverzeichnis ueber CoE (wie CANopen) | Objektverzeichnis, SDO/PDO | frei, meist eigene Protokolle ueber Sockets |
| Rolle des W5500 | ungeeignet (siehe Kapitel 4) | nicht zutreffend (anderer Bus) | sehr gut geeignet |
| Aufwand auf diesem FPGA | sehr hoch, PHY fehlt (siehe Roadmap) | moderat (CAN-Controller-Logik) | gering (W5500 fertig anschliessbar) |

Die wichtigste Brücke: EtherCATs **CoE** und **CANopen** teilen sich dasselbe
Objektverzeichnis-Konzept (Index/Subindex, SDO-Zugriffe). Wer CANopen aus dem
CANH-Kapitel verstanden hat, versteht CoE sofort – der Unterschied liegt nur im
Transport.

---

## 6. Roadmap: ein echter EtherCAT-Slave in FPGA-Logik

Angenommen, man will auf dieser Plattform wirklich einen EtherCAT-Slave bauen –
nicht mit WIZnet, sondern als **ESC-IP in der FPGA-Fabric** des GW2AR-18. Hier
der ehrliche Fahrplan. Er ist umfangreich (Größenordnung mehrere Wochen Arbeit)
und hat einen harten Blocker gleich am Anfang.

### 6.1 Die Schritte

| Schritt | Was zu bauen / beschaffen ist | Aufwand | Blocker / Hinweis |
| --- | --- | --- | --- |
| 1. PHY-Hardware | Ein echter 100BASE-TX-Ethernet-PHY am Board, angebunden ueber MII oder RMII. Fuer Linie/Ring sogar ZWEI PHYs (IN/OUT). | Hardware, extern | HARTER BLOCKER: Das Tang Nano 20K hat keinen solchen PHY. Der WIZnet ist keiner (er ist ein TCP/IP-Chip, kein MII/RMII-PHY). Ohne diese Hardware geht gar nichts. |
| 2. Ethernet-MAC | MAC-RX und MAC-TX in FPGA-Logik: Frames empfangen, Praeambel/CRC pruefen bzw. erzeugen, Bytes zur weiteren Logik takten. | hoch | Taktung und Timing zum PHY (RMII typ. 50 MHz) muessen exakt stimmen. |
| 3. Frame-/Datagramm-Parser | EtherCAT-Datagramme im Durchlauf erkennen: Kommando, Adressierung (ADP/ADO), Laenge; den eigenen Bereich lesen/schreiben; den Working Counter (WKC) inkrementieren; Frame mit minimaler Latenz weiterreichen. | sehr hoch | Das ist der eigentliche "on the fly"-Kern. Latenz muss im ns-Bereich bleiben. |
| 4. Prozessdaten-RAM | Lokaler Speicher, in dem die Prozessdaten liegen und auf den sowohl der Frame-Parser als auch die lokale Anwendung (der RISC-V-Kern) zugreifen. | mittel | Dual-Port- oder sauber arbitrierter Zugriff noetig. |
| 5. FMMU | Logische Prozessdaten-Adressen des Masters auf das lokale RAM abbilden (auch bitweise). | hoch | Kernstueck fuer die Einbindung ins logische Prozessabbild. |
| 6. SyncManager | Mindestens 2 bis 3 SyncManager: fuer zyklische Prozessdaten und fuer die Mailbox; mit Pufferung und Konsistenzschutz. | hoch | Verhindert, dass halbfertige Daten gelesen werden. |
| 7. ESM-Register | AL-Control / AL-Status implementieren und die Zustandsmaschine INIT -> PRE-OP -> SAFE-OP -> OP fahren. | mittel | Vom Master gesteuert; Fehlercodes sauber zuruckmelden. |
| 8. Distributed Clocks | DC-Einheit fuer die ns-genaue Netzzeit und synchrone Ausgaenge. | sehr hoch | Nur noetig, wenn echte netzweite Synchronitaet gefragt ist; aufwaendig und timing-kritisch. |
| 9. Mailbox + CoE | Mailbox-Kanal und CoE (Objektverzeichnis, SDO) fuer Parameter. | mittel bis hoch | Baut konzeptionell auf dem CANopen-Objektverzeichnis (Kapitel CANH) auf. |
| 10. ESI/XML | Eine ESI-Datei (EtherCAT Slave Information, XML) schreiben, damit ein Master den Slave kennt und konfigurieren kann. | mittel | Keine FPGA-Logik, aber zwingend fuer den Betrieb am Master. |

### 6.2 Ehrliche Einordnung des Aufwands

- Der **GW2AR-18 hat logisch vermutlich genug Platz** für eine schlanke
  ESC-Logik (ohne allen Komfort). Die Logik ist nicht das erste Problem.
- Das **erste und größte Problem ist Schritt 1**: Ohne einen echten
  100BASE-TX-PHY (am besten zwei, für Linie/Ring) am Board kann man EtherCAT
  physikalisch nicht einmal anfassen. Der WIZnet liefert diese PHY-Ebene **nicht
  in nutzbarer Form** – er ist eine Stufe zu hoch angesiedelt.
- **Distributed Clocks** (Schritt 8) sind der zweite dicke Brocken. Ein erster,
  einfacher Slave kann zunächst **ohne DC** gebaut werden (viele reale Slaves
  laufen so); volle netzweite ns-Synchronität kommt später.
- Realistisch ist das ein **mehrwöchiges Projekt** mit externer Hardware,
  gründlicher Timing-Arbeit und viel Testen gegen einen echten Master.

---

## 7. Fazit – was realistisch als Nächstes geht

Zusammengefasst, ohne Schönfärberei:

- **EtherCAT mit dem WIZnet-Modul ist nicht möglich.** Der W5500 ist ein
  TCP/IP-Offload-Chip; EtherCAT braucht rohe Frame-Verarbeitung im Durchlauf auf
  der MAC-/PHY-Ebene mit ns-Latenz und Distributed Clocks. Das sind
  unvereinbare Architekturen.
- **Was der WIZnet dagegen hervorragend kann:** Standard-Ethernet und TCP/IP –
  also der naheliegende nächste Schritt, wenn das Gerät "ins Netzwerk" soll
  (Webserver, Sockets, einfache Protokolle). Dafür gibt es das separate
  WIZnet-Kapitel.
- **Ein echter EtherCAT-Slave** auf dieser Plattform ist denkbar, aber nur als
  **ESC-IP in FPGA-Logik** und nur **mit zusätzlicher PHY-Hardware**. Die
  FPGA-Fabric des GW2AR-18 böte logisch Platz; der Blocker ist die fehlende
  100BASE-TX-PHY-Hardware (idealerweise zwei Ports), nicht das FPGA selbst.
- **Verwandtschaft nutzen:** Wer CANopen (Kapitel CANH) verstanden hat, hat mit
  dem Objektverzeichnis bereits das Herz von CoE verstanden. Das ist der
  sanfteste Einstieg in die EtherCAT-Welt – zunächst auf dem Papier, später,
  falls die PHY-Hardware kommt, in der Fabric.

Kurz: Für "ins Netzwerk" heute den WIZnet nehmen. Für "echtes EtherCAT" zuerst
die PHY-Hardware klären – danach lohnt sich der Blick auf die Roadmap in
Kapitel 6.
