# E6 – SSH und Sicherheit: was dazugehört und wie der Weg dahin aussieht

In den letzten beiden Kapiteln hat unser RISC-V sprechen gelernt: E4 zeigte, *wie*
Daten durchs Netz reisen, E5 das Programmiermodell dahinter (Sockets). Am Ende stand
ein kleiner Webserver, den man vom Browser aus erreicht. Ein naheliegender Wunsch
lautet nun: „Kann ich mich nicht per **SSH** auf das Board einloggen – eine echte,
verschlüsselte Fernkonsole, wie bei jedem Server?"

Die ehrliche Antwort ist: **noch nicht.** Und dieses Kapitel erklärt genau, *warum*
das so ist, *was* zu einem funktionierenden SSH wirklich gehört und *welche*
realistischen Wege in diesem Projekt dorthin führen. Es ist bewusst ein **Konzept-
und Einordnungs-Kapitel** – kein Code-Kapitel. Es gibt in diesem Projekt (Stand
heute) **keinen** fertigen SSH-Server und keine eigene Kryptografie. Was es gibt, ist
ein solides Fundament (TCP über das W5500) und ein klares Bild davon, was oben darauf
noch fehlt.

> **Roter Faden:** SSH ist kein einzelnes Feature, das man „einschaltet", sondern ein
> Turm aus vier Bausteinen – Transport, Schlüsselaustausch, Verschlüsselung,
> Authentifizierung. Den untersten Baustein (Transport) haben wir. Die drei darüber
> sind der eigentliche, große Schritt. Wer versteht, *warum* sie schwierig sind,
> trifft eine ehrliche Entscheidung statt eines Wunschdenkens.

## E6.1 Was ist SSH – und wogegen grenzt es sich ab?

**SSH** (Secure Shell) ist ein Protokoll für die **sichere Fernsteuerung** eines
Rechners über ein unsicheres Netz. „Sicher" bedeutet dabei drei konkrete Dinge, die
man sauber auseinanderhalten muss:

| Schutzziel | Frage, die es beantwortet | Ohne diesen Schutz … |
|---|---|---|
| **Vertraulichkeit** | Kann ein Lauscher mitlesen? | … liest jeder im Netz Passwort und Befehle mit |
| **Integrität** | Wurde unterwegs etwas verändert? | … kann ein Angreifer Befehle einschmuggeln/verfälschen |
| **Authentizität** | Rede ich wirklich mit dem richtigen Gerät/Nutzer? | … kann sich jemand als „der Server" oder „der Nutzer" ausgeben |

SSH läuft über **TCP** und lauscht per Konvention auf **Port 22**. Von der
Transportseite her ist es damit demselben Modell verpflichtet wie unser Webserver:
ein Server lauscht, ein Client verbindet sich (vgl. [E5](E5-socket-programmierung.md),
Socket-Zustandsmaschine). Der Unterschied liegt vollständig **oberhalb** von TCP – in
dem, was über die Verbindung gesprochen wird.

### Abgrenzung: Telnet

Der historische Vorläufer **Telnet** (Port 23) bietet ebenfalls eine Fernkonsole –
aber **ohne jeden Schutz**. Telnet überträgt alles im **Klartext**, Passwort
inklusive. Wer im selben Netz mitschneidet, sieht die Login-Daten unverschlüsselt:

```mermaid
flowchart LR
    subgraph TEL["Telnet (Port 23) – Klartext"]
        TC["Client"] -- "login: root / pass: geheim (lesbar!)" --> TS["Server"]
        EVE1(("Lauscher")) -. "liest alles mit" .-> TS
    end
    subgraph SSH["SSH (Port 22) – verschlüsselt"]
        SC["Client"] == "8f3a…c1 (unlesbarer Chiffretext)" ==> SS["Server"]
        EVE2(("Lauscher")) -. "sieht nur Rauschen" .-> SS
    end
```

Genau wegen dieses Unterschieds hat SSH Telnet praktisch vollständig verdrängt.
Merke diese Abgrenzung gut – sie wird in E6.5 wichtig, wenn wir den realistischen
Bare-Metal-Weg bewerten.

## E6.2 Die vier Bausteine von SSH

SSH besteht konzeptionell aus vier Schichten, die aufeinander aufbauen. Jede löst
genau *ein* der obigen Schutzziele (oder legt dafür das Fundament). Das folgende Bild
zeigt den Turm – und markiert ehrlich, was wir in diesem Projekt schon haben und was
nicht:

```mermaid
flowchart TB
    subgraph TURM["Der SSH-Turm (von unten nach oben)"]
        L5["5 · Sitzung: Shell, Kommandos, Datei-Transfer (scp/sftp)"]
        L4["4 · Authentifizierung: Passwort ODER Public-Key"]
        L3["3 · Sicherer Kanal: AES/ChaCha20 (Vertraulichkeit) + HMAC (Integrität)"]
        L2["2 · Schlüsselaustausch (KEX): Diffie-Hellman + Host-Key-Prüfung"]
        L1["1 · TCP-Transport (Port 22) — HABEN WIR (W5500, siehe E4/E5)"]
    end
    L1 --> L2 --> L3 --> L4 --> L5
    style L1 fill:#2d5a2d,color:#fff
    style L2 fill:#5a2d2d,color:#fff
    style L3 fill:#5a2d2d,color:#fff
    style L4 fill:#5a2d2d,color:#fff
    style L5 fill:#5a2d2d,color:#fff
```

- **1 · TCP-Transport.** Ein zuverlässiger Byte-Strom zwischen zwei Endpunkten. Genau
  das liefert das W5500 (TCP in Hardware, E4.9) bzw. später der Linux-Kernel. ✅ **Das
  Fundament steht** – und es ist, wie wir sehen werden, der einzige Baustein, den wir
  wirklich besitzen.
- **2 · Schlüsselaustausch (KEX).** Zwei Parteien, die sich nie zuvor „gesehen" haben
  und über ein abhörbares Netz reden, müssen sich auf einen **gemeinsamen geheimen
  Schlüssel** einigen – *ohne* dass der Lauscher ihn mitbekommt. Das klingt
  paradox und ist eine der schönsten Ideen der Kryptografie: der
  **Diffie-Hellman-Schlüsselaustausch** (siehe E6.3). Hier wird außerdem der
  **Host-Key** des Servers geprüft.
- **3 · Sicherer Kanal.** Mit dem gemeinsamen Schlüssel wird ab jetzt alles
  **symmetrisch verschlüsselt** (schnelle Verfahren wie **AES** oder **ChaCha20**),
  und jede Nachricht bekommt einen **MAC/HMAC** (einen kryptografischen Prüfwert), der
  Manipulation erkennbar macht. Das ist die Schicht, die Vertraulichkeit *und*
  Integrität herstellt.
- **4 · Authentifizierung.** Jetzt erst meldet sich der **Nutzer** an – per
  **Passwort** oder, sicherer, per **Public-Key** (das Gegenstück zum `id_ed25519`-
  bzw. `id_rsa`-Schlüsselpaar auf dem Client). Die Server-Identität wurde bereits in
  Schritt 2 über den Host-Key geprüft.
- **5 · Sitzung.** Erst ganz oben läuft das, was der Nutzer sieht: eine **Shell**,
  einzelne Kommandos, Datei-Transfer (`scp`/`sftp`), Port-Weiterleitungen. All das
  fließt gemultiplext durch den einen verschlüsselten Kanal.

📐 **Wichtig zum Mitnehmen:** Nur die unterste Schicht entspricht dem, was unser
Webserver schon kann. Die Schichten 2–4 sind **reine Kryptografie und
Protokolllogik** – und genau dort steckt der ganze Aufwand.

## E6.3 Der Handschlag im Detail

Der SSH-Verbindungsaufbau ist ein mehrstufiger Handschlag, der nach dem
TCP-Handschlag (SYN/SYN-ACK/ACK, siehe E4.7) stattfindet. Das folgende
Sequenzdiagramm zeigt den Ablauf vereinfacht, aber in der richtigen Reihenfolge:

```mermaid
sequenceDiagram
    participant C as Client (PC)
    participant S as Server (unser RISC-V)
    Note over C,S: TCP steht bereits (Port 22) – Handschlag aus E4.7
    C->>S: Versionskennung "SSH-2.0-..."
    S->>C: Versionskennung "SSH-2.0-..."
    Note over C,S: 1) Algorithmen aushandeln (welches KEX, AES/ChaCha, MAC?)
    C->>S: KEXINIT (Liste unterstützter Verfahren)
    S->>C: KEXINIT (Liste unterstützter Verfahren)
    Note over C,S: 2) Diffie-Hellman: gemeinsames Geheimnis bilden
    C->>S: DH-Anteil des Clients
    S->>C: DH-Anteil des Servers + Host-Key + Signatur
    Note over C,S: Client prüft Host-Key (known_hosts!) und leitet Sitzungsschlüssel ab
    C->>S: NEWKEYS  (ab jetzt verschlüsselt)
    S->>C: NEWKEYS
    Note over C,S: 3) ===== ab hier ist der Kanal verschlüsselt + integritätsgesichert =====
    C->>S: Auth-Anfrage (Passwort oder Public-Key)
    S->>C: Auth OK
    Note over C,S: 4) Sitzung: "shell"-Kanal öffnen
    C->>S: Kommandos / Tastatureingaben (verschlüsselt)
    S->>C: Ausgabe der Shell (verschlüsselt)
```

Zwei Details lohnen den genauen Blick, weil sie den Kern der Sicherheit ausmachen:

💡 **Diffie-Hellman – gemeinsames Geheimnis über ein offenes Netz.** Beide Seiten
wählen je eine geheime Zufallszahl, senden sich daraus berechnete *öffentliche*
Anteile zu und kombinieren den empfangenen Anteil mit der *eigenen* geheimen Zahl.
Durch die mathematischen Eigenschaften der verwendeten Operation (modulare
Potenzierung bzw. Punkte auf einer elliptischen Kurve) erhalten **beide dasselbe
Ergebnis** – ein Lauscher, der nur die öffentlichen Anteile sieht, kann es
**praktisch nicht** zurückrechnen. Dieses gemeinsame Geheimnis wird zum
Sitzungsschlüssel für Schicht 3.

⚠️ **Der Host-Key und das „Vertrauen beim ersten Mal".** Die berühmte Frage
`The authenticity of host '…' can't be established. Are you sure you want to
continue (yes/no)?` ist genau dieser Moment: Der Server weist sich mit seinem
**Host-Key** aus, der Client merkt ihn sich in `known_hosts`. Ohne diese Prüfung wäre
die ganze Verschlüsselung wertlos – man könnte verschlüsselt, aber mit dem **falschen**
Gegenüber reden (ein **Man-in-the-Middle**). Authentizität ist kein Zusatz, sondern
Voraussetzung dafür, dass Vertraulichkeit überhaupt etwas nützt.

## E6.4 Warum das aufwändig ist – ehrlich betrachtet

Es ist verlockend zu denken: „TCP haben wir, der Rest ist doch nur noch etwas Code."
Das stimmt nicht. Die Schichten 2–4 sind aus guten Gründen das Schwierigste am ganzen
Netzwerk-Thema. Vier Problemfelder:

| Problemfeld | Worum es geht | Warum es heikel ist |
|---|---|---|
| **Große-Zahl-Arithmetik** | DH/RSA rechnen mit Zahlen von 2048+ Bit | 32-Bit-CPU ohne solche Register → vielfach-genaue Arithmetik in Software, langsam |
| **Sichere Zufallszahlen** | Schlüssel müssen *unvorhersehbar* sein | Ein schwacher „Zufall" macht die stärkste Mathematik wertlos |
| **Korrekte Protokolllogik** | Paketformate, Zustände, Fehlerfälle exakt nach RFC | Ein Fehler = entweder inkompatibel oder unsicher |
| **Angriffsflächen** | Timing-Lecks, Padding-Fehler, Pufferüberläufe | Kryptografie kann *mathematisch* korrekt und *in der Umsetzung* trotzdem knackbar sein |

💡 **Zufall ist auf nackter Hardware ein eigenes Problem.** Ein PC hat dafür
Rauschquellen und einen Entropie-Pool im Kernel. Unser Bare-Metal-RISC-V hat beim
Einschalten *keinen* guten Zufall – und vorhersehbare Schlüssel sind **keine**
Schlüssel. Schon diese eine Zutat wäre ein eigenes kleines Teilprojekt (echter
Rauschgenerator in der FPGA-Logik, Sammeln von Timing-Jitter o. Ä.).

⚠️ **Eigenbau-Kryptografie ist heikel.** Es gibt eine eiserne Faustregel in der
Sicherheitswelt: **„Don't roll your own crypto."** Nicht, weil die Mathematik geheim
wäre – die Algorithmen sind öffentlich – sondern weil die **Umsetzung** unzählige
subtile Fallen hat (Seitenkanäle wie messbare Laufzeitunterschiede, falsch behandeltes
Padding, wiederverwendete Zufallswerte). Reife Bibliotheken sind über Jahre von vielen
Augen geprüft worden. Für ein **Lernprojekt** ist es völlig legitim und sehr lehrreich,
Teile selbst nachzubauen – aber man muss ehrlich sagen: Das Ergebnis ist zum **Lernen**
gedacht, **nicht** zum Absichern von irgendetwas Echtem.

Diese Ehrlichkeit ist dieselbe wie in [Kapitel 21](21-debugging-ausblick.md): Grenzen
werden benannt, nicht verschwiegen.

## E6.5 Realistische Wege in diesem Projekt

Es gibt zwei grundsätzlich verschiedene Richtungen, SSH (oder zumindest eine
Fernkonsole) auf dieses Board zu bekommen. Beide werden hier ehrlich bewertet – mit
ihren Voraussetzungen und ihren Haken.

```mermaid
flowchart TB
    START["Wunsch: Fernkonsole auf dem eigenen RISC-V"] --> Q{"Läuft schon<br/>Linux auf dem Board?"}
    Q -->|"ja (siehe Teil IV)"| WEGA["Weg A: fertigen SSH-Server<br/>unter Linux nutzen (Dropbear)"]
    Q -->|"nein, bare-metal"| WEGB["Weg B: eigener kleiner Dienst<br/>auf dem W5500-TCP"]
    WEGA --> A1["braucht: Netzwerk-Treiber im Kernel (W5500, S7)"]
    WEGA --> A2["braucht: genug RAM + Rechenleistung"]
    WEGB --> B1["realistisch zuerst: Telnet-artig, unverschlüsselt"]
    WEGB --> B2["echtes SSH bare-metal = sehr großes Krypto-Projekt"]
```

### Weg A – unter Linux: einen schlanken SSH-Server nutzen

Sobald der eigene RISC-V **Linux bootet** (das ist das Ziel von Teil IV; der aktuelle
Stand ist die „letzte Meile", siehe [Kapitel 21](21-debugging-ausblick.md)), ändert
sich die Lage grundlegend: Dann muss man SSH **nicht selbst schreiben**. Unter Linux
gibt es erprobte, schlanke Server – allen voran **Dropbear**, das genau für kleine
eingebettete Systeme gemacht ist und einen Bruchteil der Größe von OpenSSH hat. Es
bringt eigene, kompakte Krypto-Routinen mit und nutzt das Standard-Socket-API
(`socket/bind/listen/accept`, siehe [E5](E5-socket-programmierung.md)).

Das verschiebt das Problem von „Kryptografie selbst bauen" auf **zwei andere
Voraussetzungen**:

- 🔧 **Ein Netzwerk-Treiber im Kernel.** Dropbear redet über das BSD-Socket-API; der
  Kernel wiederum braucht darunter einen echten **Treiber für unsere Hardware**. Unser
  Bare-Metal-Code spricht das W5500 direkt über SPI an (`eth_mac.v` + `web_demo.c`,
  E4.10/E4.11) – im Linux-Fall müsste stattdessen ein **W5500-Kernel-Treiber** das Gerät
  bedienen (als Thema in Kapitel S7 umrissen). Linux bringt tatsächlich einen Treiber
  für die WIZnet-Familie mit; er müsste aber im Device-Tree korrekt an unseren
  SPI-Controller gebunden werden, und unser SPI-Master müsste dazu passen.
- ⚠️ **Genug RAM und Rechenleistung.** Hier wird es grenzwertig. Das Board läuft mit
  wenigen zehn MHz (der Kern schafft laut Kapitel 21 ~38 MHz), und der freie RAM ist mit
  **wenigen MB** extrem knapp (Kapitel 21.6 nennt ~2,9 MB frei). Ein SSH-Handschlag mit
  Diffie-Hellman und einer Schlüsselgenerierung ist für so eine CPU eine **spürbare
  Rechenlast** – der Verbindungsaufbau würde eher Sekunden als Millisekunden dauern, und
  ob Dropbear plus Shell plus Kernel gemeinsam in den Speicher passen, ist offen. Es wäre
  ein Erfolg „am Limit", kein bequemer Komfort.

💡 **Einordnung von Weg A:** Technisch ist das der **sauberste** Weg zu *echtem* SSH –
und er vermeidet die Eigenbau-Krypto komplett. Er hängt aber vollständig an Teil IV:
**ohne bootendes Linux kein Dropbear.** Er ist also kein kurzfristiger Schritt, sondern
die natürliche Fortsetzung, *nachdem* die „letzte Meile" aus Kapitel 21 geschafft ist.

### Weg B – bare-metal: ein winziger, eingeschränkter Dienst

Will man **ohne Linux** eine Fernbedienung, baut man einen eigenen kleinen Dienst
direkt auf dem W5500-TCP auf – so, wie `web_demo.c` ein eigener kleiner Webserver ist.
Hier muss man zwei Ausbaustufen klar trennen:

1. **Telnet-artig / unverschlüsselt (realistisch, naheliegend).** Ein winziger Dienst,
   der auf einem TCP-Port lauscht, empfangene Bytes als Kommandos interpretiert und
   Antworten zurückschickt, ist mit dem vorhandenen Werkzeug **gut machbar** – es ist
   im Grunde `web_demo.c` mit einem anderen „Protokoll" obendrauf (nur TCP, siehe
   [E5](E5-socket-programmierung.md)). Damit hätte man eine echte **Fernkonsole** ins
   Board. Aber: Sie wäre **unverschlüsselt**, genau wie Telnet aus E6.1 – alles ginge
   im Klartext übers Kabel.

2. **Echtes SSH bare-metal (sehr groß, eigenes Projekt).** SSH ohne Betriebssystem
   selbst zu implementieren hieße, die komplette Schicht 2–4 aus E6.2 **von Hand** zu
   bauen: Große-Zahl-Arithmetik, Diffie-Hellman, AES/ChaCha20, HMAC, die
   Protokoll-Zustandsmaschine und eine Zufallsquelle (E6.4). Das ist **kein
   Kapitel-Beiwerk**, sondern ein **sehr großes, eigenständiges Krypto-Projekt** –
   anspruchsvoller als der ganze bisherige Netzwerkteil zusammen. Als Lernvorhaben
   faszinierend, als „schnell eingebaut" unrealistisch.

📐 **Einordnung von Weg B:** Die naheliegende, ehrliche Bare-Metal-Stufe ist **nicht**
SSH, sondern eine **unverschlüsselte** Konsole – und die gehört aus Sicherheitsgründen
nur ins Labornetz (nächster Abschnitt). Echtes Bare-Metal-SSH bleibt eine große,
separate Herausforderung.

## E6.6 Sicherheit: unverschlüsselt nur im Labornetz

Beide „schnellen" Varianten – der Lern-Webserver aus E4 und ein Telnet-artiger Dienst
aus Weg B – haben dieselbe wichtige Einschränkung, und sie wurde schon in E4.13
ausgesprochen:

⚠️ **Unverschlüsselte Dienste gehören ausschließlich ins isolierte Labornetz – niemals
ans offene Internet.** Wer einen Klartext-Dienst (Webserver ohne TLS, Telnet-artige
Konsole) über einen Router nach außen erreichbar macht, legt im Zweifel Steuerung und
Daten offen: Jeder auf dem Weg kann mitlesen und – schlimmer – bei einer Konsole sogar
**Befehle einschmuggeln**. Faustregeln:

- Board und Steuer-PC im **selben, abgeschotteten LAN**; keine Port-Weiterleitung nach
  außen.
- Keine Eingabeprüfung und keine Verschlüsselung → **vertraue dem Netz, nicht dem
  Dienst**. Die Sicherheit kommt aus der **Isolation**, nicht aus dem Programm.
- Sobald echter Schutz nötig wäre (Zugriff über ein nicht vertrauenswürdiges Netz),
  führt kein Weg an echter Kryptografie vorbei – also an Weg A (Dropbear unter Linux).

Das ist dieselbe Haltung wie im ganzen Projekt: lieber ein kleiner, ehrlich
abgegrenzter Dienst im Labor als die *Illusion* von Sicherheit.

## E6.7 Einordnung: wo stehen wir, was fehlt?

Fassen wir den SSH-Turm aus E6.2 noch einmal gegen den tatsächlichen Projektstand
zusammen – ehrlich, Baustein für Baustein:

| Baustein | Was er leistet | Stand im Projekt |
|---|---|---|
| **1 · TCP-Transport** | zuverlässiger Byte-Strom, Port 22 | ✅ **vorhanden** (W5500, E4/E5; in Simulation verifiziert) |
| **2 · Schlüsselaustausch** | DH + Host-Key | ❌ nicht vorhanden (kein DH, keine Zufallsquelle) |
| **3 · Sicherer Kanal** | AES/ChaCha + HMAC | ❌ nicht vorhanden (keine eigene Krypto) |
| **4 · Authentifizierung** | Passwort/Public-Key | ❌ nicht vorhanden |
| **5 · Sitzung** | Shell über den Kanal | 🔧 setzt 1–4 *und* ein OS voraus |

💡 **Die Kernaussage dieses Kapitels in einem Satz:** *Der Transport steht – die
Krypto- und Protokollschicht ist der offene, große Schritt.* Es gibt in diesem Projekt
keinen SSH-Code; es gibt ein Fundament und zwei klar benannte Wege nach oben.

Und das ist kein Mangel, sondern Teil der Methode: Genau wie Kapitel 21 die „letzte
Meile" zum Linux-Prompt klar umreißt, statt sie zu beschönigen, benennt dieses Kapitel
ehrlich, was zwischen „TCP funktioniert" und „ich logge mich per SSH ein" wirklich
liegt. Wer die vier Bausteine verstanden hat, weiß ab jetzt bei **jedem** SSH-Login auf
**jedem** Server, was in den Sekundenbruchteilen des Verbindungsaufbaus tatsächlich
passiert – und das ist der eigentliche Gewinn.

## E6.8 Zusammenfassung

- **SSH** ist sichere, über TCP (Port 22) laufende Fernsteuerung; es garantiert
  **Vertraulichkeit, Integrität und Authentizität**. Der ungeschützte Vorläufer
  **Telnet** überträgt alles im Klartext.
- SSH ist ein **Turm aus vier Bausteinen**: TCP-Transport → Diffie-Hellman-
  Schlüsselaustausch (+ Host-Key) → symmetrischer Kanal (AES/ChaCha20 + HMAC) →
  Authentifizierung, dann erst die Sitzung (Shell).
- Nur der **unterste** Baustein (TCP) ist in diesem Projekt vorhanden – über das
  **W5500** (siehe [E4](E4-ethernet-tcpip.md)/[E5](E5-socket-programmierung.md)). Die
  Schichten darüber sind **reine Kryptografie** und bislang **nicht** umgesetzt.
- **Aufwändig** ist SSH wegen Große-Zahl-Arithmetik, sicherer Zufallszahlen, exakter
  Protokolllogik und vieler Angriffsflächen – Eigenbau-Krypto ist heikel („don't roll
  your own crypto").
- **Weg A** (unter Linux, Teil IV): einen schlanken Server wie **Dropbear** nutzen –
  braucht einen W5500-Kernel-Treiber (Kapitel S7) und ist bei ~38 MHz / wenigen MB RAM
  grenzwertig, aber der sauberste Weg zu *echtem* SSH.
- **Weg B** (bare-metal): realistisch zuerst nur ein **unverschlüsselter**,
  Telnet-artiger Dienst auf dem W5500-TCP; echtes Bare-Metal-SSH wäre ein sehr großes
  eigenes Krypto-Projekt.
- ⚠️ Unverschlüsselte Dienste gehören **nur ins isolierte Labornetz** (vgl. E4.13).
- **Fazit:** Der Transport steht; die Krypto-/Protokollschicht ist der offene, große
  Schritt.

---

*Querverweise: [E4 – Ethernet & TCP/IP](E4-ethernet-tcpip.md) (das Fundament unter
Port 22) · [E5 – Socket-Programmierung](E5-socket-programmierung.md) (das
Server-/Client-Modell, das auch SSH nutzt) · [Kapitel 21 – Debugging, Grenzen und
Ausblick](21-debugging-ausblick.md) (der ehrliche Projektstand und die Grenze von
8 MB RAM, an der Weg A hängt).*
