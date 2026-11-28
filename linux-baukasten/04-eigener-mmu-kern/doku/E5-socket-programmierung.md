# E5 – Socket-Programmierung und Kommunikation

Im vorigen Kapitel haben wir gesehen, *wie* Daten durchs Netz reisen. Jetzt geht es
um das **Programmiermodell**: Wie schreibt man Software, die über das Netz
kommuniziert? Die Antwort heißt seit über 40 Jahren **Socket**. Dieses Kapitel
erklärt das Socket-Konzept gründlich – erst allgemein (BSD-Sockets, wie unter
Linux), dann konkret auf unserem W5500-RISC-V – und zeigt Server, Client, TCP und
UDP an lauffähigen Beispielen.

## E5.1 Was ist ein Socket?

Ein **Socket** ist ein Kommunikationsendpunkt – das „Ende einer Leitung" aus Sicht
eines Programms. Man kann ihn sich wie eine **Datei** vorstellen, in die man
schreibt (senden) und aus der man liest (empfangen), nur dass am anderen Ende kein
Datenträger, sondern ein anderer Rechner hängt.

Ein Socket wird eindeutig bestimmt durch **Protokoll + IP + Port**. Eine aktive
Verbindung ist das bereits erwähnte **Vier-Tupel**:

```
 (Protokoll, Quell-IP, Quell-Port, Ziel-IP, Ziel-Port)
  z. B. (TCP, 192.168.1.10, 51000, 192.168.1.50, 80)
```

Deshalb können tausende Browser-Tabs gleichzeitig mit demselben Server auf Port 80
reden: Sie unterscheiden sich im Quell-Port.

```mermaid
flowchart LR
    subgraph Client
        P1["Prozess"] --- S1["Socket<br/>192.168.1.10:51000"]
    end
    subgraph Server
        S2["Socket<br/>192.168.1.50:80"] --- P2["Prozess"]
    end
    S1 <== "TCP-Verbindung (Byte-Strom)" ==> S2
```

## E5.2 Zwei Kommunikationsmuster

| | **TCP (Stream)** | **UDP (Datagramm)** |
|---|---|---|
| Verbindung | ja (Handschlag) | nein |
| Zuverlässig | ja (ACK, Resend) | nein |
| Reihenfolge | garantiert | nicht garantiert |
| Grenzen | Byte-Strom (keine Paketgrenzen) | Nachrichtengrenzen bleiben |
| Typisch für | Web, SSH, Dateiübertragung | DNS, NTP, Streaming, Telemetrie |

Ein häufiger Anfängerfehler bei TCP: anzunehmen, ein `send()` entspreche einem
`recv()`. Falsch – TCP ist ein **Byte-Strom**. Eine Nachricht kann in mehreren
`recv()` ankommen, oder mehrere Nachrichten in einem. Man braucht ein
**Rahmungsschema** (feste Länge, Längenpräfix oder Trenner wie `\r\n` bei HTTP).

## E5.3 Das BSD-Socket-API (wie unter Linux)

Die „Muttersprache" der Netzwerkprogrammierung stammt aus Berkeley-Unix und lebt
unverändert in Linux. Die zentralen Aufrufe:

| Aufruf | Bedeutung |
|---|---|
| `socket()` | neuen Endpunkt anlegen (TCP/UDP wählen) |
| `bind()` | Socket an IP+Port binden |
| `listen()` | Server: in Lauschmodus gehen |
| `accept()` | Server: nächste eingehende Verbindung annehmen |
| `connect()` | Client: Verbindung aufbauen |
| `send()`/`recv()` | Daten senden/empfangen |
| `close()` | Socket schließen |

### Server- und Client-Ablauf

```mermaid
sequenceDiagram
    participant Srv as Server
    participant Cli as Client
    Srv->>Srv: socket()
    Srv->>Srv: bind(:80)
    Srv->>Srv: listen()
    Srv->>Srv: accept()  (blockiert)
    Cli->>Cli: socket()
    Cli->>Srv: connect(192.168.1.50:80)
    Note over Srv,Cli: TCP-Handschlag; accept() liefert neuen Socket
    Cli->>Srv: send("GET / ...")
    Srv->>Cli: send("HTTP/1.1 200 ...")
    Cli->>Cli: recv() ... close()
    Srv->>Srv: close()
```

### Ein minimaler Linux-TCP-Server in C

Dieses Beispiel läuft 1:1 auf dem **eigenen RISC-V unter Linux** (sobald der Kernel
bootet) ebenso wie auf dem Host – es ist dieselbe API:

```c
#include <sys/socket.h>
#include <netinet/in.h>
#include <string.h>
#include <unistd.h>

int main(void) {
    int s = socket(AF_INET, SOCK_STREAM, 0);      // TCP
    int one = 1; setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    struct sockaddr_in a = { .sin_family = AF_INET,
                             .sin_port = htons(80),
                             .sin_addr.s_addr = INADDR_ANY };
    bind(s, (struct sockaddr*)&a, sizeof a);
    listen(s, 4);
    for (;;) {
        int c = accept(s, 0, 0);                   // wartet auf Verbindung
        char buf[512];
        recv(c, buf, sizeof buf, 0);               // Anfrage lesen
        const char *resp =
            "HTTP/1.1 200 OK\r\nContent-Length: 12\r\n"
            "Connection: close\r\n\r\nHallo Welt!\n";
        send(c, resp, strlen(resp), 0);
        close(c);
    }
}
```

`htons()` dreht die Portnummer in **Netzwerk-Byte-Reihenfolge** (Big-Endian) – ein
klassischer Stolperstein, weil RISC-V/x86 Little-Endian sind.

## E5.4 Das W5500 als „Hardware-Socket-API"

Das Schöne am W5500: Sein Registermodell ist **fast eins zu eins** das Socket-API –
nur dass die Funktionen keine Bibliotheksaufrufe, sondern Registerschreibzugriffe
sind. Die Gegenüberstellung macht das greifbar:

| BSD-Socket | W5500-Äquivalent |
|---|---|
| `socket(SOCK_STREAM)` | `Sn_MR = 0x01` (TCP) |
| `bind(port)` | `Sn_PORT = port` |
| `socket`/aktivieren | `Sn_CR = OPEN` → `Sn_SR == INIT` |
| `listen()` | `Sn_CR = LISTEN` → `Sn_SR == LISTEN` |
| `accept()` erfolgt | `Sn_SR == ESTABLISHED` |
| `recv()` | `Sn_RX_RSR`/`Sn_RX_RD` lesen, dann `Sn_CR = RECV` |
| `send()` | TX-Puffer füllen, `Sn_TX_WR` erhöhen, `Sn_CR = SEND` |
| `close()` | `Sn_CR = DISCON`/`CLOSE` |

Unser `web_demo.c` ist also, von oben betrachtet, exakt der Server aus E5.3 – nur
dass `accept` ein Pollen von `Sn_SR` ist und `send`/`recv` die Puffer-Register
bedienen. Wer das Socket-API verstanden hat, versteht auch den W5500-Treiber, und
umgekehrt.

### Die Socket-Zustandsmaschine des W5500

```mermaid
stateDiagram-v2
    [*] --> CLOSED
    CLOSED --> INIT: OPEN (TCP)
    INIT --> LISTEN: LISTEN (Server)
    INIT --> SYNSENT: CONNECT (Client)
    LISTEN --> ESTABLISHED: eingehender SYN
    SYNSENT --> ESTABLISHED: SYN-ACK
    ESTABLISHED --> CLOSE_WAIT: Gegenseite FIN
    ESTABLISHED --> CLOSED: DISCON/CLOSE
    CLOSE_WAIT --> CLOSED: DISCON
```

Dieselbe Zustandsmaschine steckt in **jeder** TCP-Implementierung – ob im
Linux-Kernel, im W5500 oder im Lehrbuch. Das Register `Sn_SR` ist sozusagen ein
Fenster in den TCP-Automaten.

## E5.5 Als Client: aktiv verbinden

Server lauschen, Clients verbinden sich. Für einen W5500-Client ändert sich nur
wenig: statt `LISTEN` setzt man die Ziel-Adresse und `CONNECT`.

```c
/* Ziel 192.168.1.10 : 1234 */
unsigned char dip[4] = {192,168,1,10};
wr (BSB_S0_REG, Sn_DIPR, dip, 4);     /* Ziel-IP   (0x000C..0F) */
wr16(BSB_S0_REG, Sn_DPORT, 1234);     /* Ziel-Port (0x0010..11) */
wr8 (BSB_S0_REG, Sn_MR, 0x01);        /* TCP */
wr8 (BSB_S0_REG, Sn_CR, CR_OPEN);     while (rd8(..,Sn_SR)!=SR_INIT){}
wr8 (BSB_S0_REG, Sn_CR, 0x04 /*CONNECT*/);
while (rd8(BSB_S0_REG, Sn_SR) != SR_ESTAB){}   /* verbunden */
/* ab hier send()/recv() wie beim Server */
```

Der Handschlag läuft identisch ab, nur stößt ihn jetzt **unsere** Seite an (SYN
raus, SYN-ACK rein, ACK raus).

## E5.6 UDP: Nachrichten statt Strom

Für UDP öffnet man den Socket mit `Sn_MR = 0x02`. Es gibt keinen Verbindungsaufbau;
jedes gesendete/empfangene Datagramm trägt Absender/Empfänger mit sich. Im RX-Puffer
stellt das W5500 jedem Datagramm einen **8-Byte-Kopf** voran (Absender-IP, -Port,
Länge), den der Treiber auswertet. Typischer Einsatz auf unserem Board: ein kleiner
**Telemetrie-Sender**, der periodisch Messwerte als UDP-Paket verschickt – ohne den
Aufwand einer Verbindung.

```mermaid
flowchart LR
    RV["RISC-V (UDP-Socket)"] -- "Datagramm: Temp=23.4" --> COL["Sammler-PC :5005"]
    RV -- "Datagramm: Temp=23.5" --> COL
    Note["kein Handschlag, kein ACK – schnell, aber ungesichert"]
```

## E5.7 Blockierend vs. nicht blockierend, Polling vs. Interrupt

Unser Treiber **pollt** die Statusregister in Warteschleifen (`while(Sn_SR!=…)`).
Das ist einfach, blockiert aber die CPU. Zwei Alternativen:

- **Nicht blockierend:** In jeder Hauptschleifen-Runde einmal `Sn_SR`/`Sn_IR`
  prüfen und sofort weiterarbeiten, wenn nichts anliegt. So kann ein Programm
  Netzwerk *und* andere Aufgaben (z. B. Sensorik, Display) bedienen.
- **Interrupt:** Das W5500 hat einen `INT`-Ausgang, den man mit dem **PLIC** (Kapitel
  12) verbinden kann. Dann meldet die Hardware „Daten da" / „Verbindung zu", statt
  dass die CPU ständig fragt. Das `Sn_IR`-Register sagt, *welches* Ereignis eintrat
  (CON, RECV, DISCON, SEND_OK, TIMEOUT).

Unter Linux übernimmt das der Kernel: `recv()` schläft den Prozess ein, bis Daten da
sind; `select()`/`poll()`/`epoll()` warten auf viele Sockets gleichzeitig.

## E5.8 Rahmung: wo hört eine Nachricht auf?

Weil TCP ein Byte-Strom ist, muss die Anwendung Grenzen selbst setzen. Drei gängige
Verfahren:

```
 1) Trenner:        ...Nachricht\n...Nachricht\n      (Zeilenprotokolle, HTTP-Header)
 2) Längenpräfix:   [Länge=5]Hallo[Länge=3]Hi         (Binärprotokolle)
 3) Feste Größe:    immer genau N Bytes pro Nachricht
```

HTTP kombiniert 1 (Leerzeile beendet den Kopf) und 2 (`Content-Length` gibt die
Rumpflänge). Deshalb prüft unser Server beim Lesen nicht „ein recv = eine Anfrage",
sondern verlässt sich auf die HTTP-Struktur.

## E5.9 Fehler und Robustheit

Netzwerkcode muss mit Fehlern rechnen – anders als lokaler Code:

- **Timeouts:** Gegenseite antwortet nicht → das W5500 setzt `Sn_IR.TIMEOUT`.
  Warteschleifen immer mit Abbruchzähler versehen (keine Endlosschleife!).
- **Verbindungsabbruch:** `Sn_SR` springt auf `CLOSE_WAIT`/`CLOSED` → sauber
  aufräumen und Socket neu öffnen.
- **Teilweises Senden:** `Sn_TX_FSR` (freier TX-Platz) kann kleiner als die
  Nachricht sein → in Häppchen senden und auf `SEND_OK` warten.
- **Byte-Reihenfolge:** Portnummern und IPs im Protokoll sind Big-Endian;
  beim Zusammenbauen der Register darauf achten (`wr16` schreibt High-Byte zuerst).

## E5.10 Vom Mikrocontroller zum Linux-Socket – derselbe Weg

Der didaktische Clou dieses Kapitels: Wir haben dieselbe Kommunikation **zweimal**:

```mermaid
flowchart TB
    subgraph BM["Bare-Metal (W5500)"]
        B1["eth_mac + web_demo.c"] --> B2["Register = Socket-API<br/>Polling, TCP in Hardware"]
    end
    subgraph LX["Linux (eigener RISC-V)"]
        L1["socket()/bind()/listen()/accept()"] --> L2["Kernel-TCP-Stack<br/>Scheduler weckt recv()"]
    end
    B2 -. "gleiches Modell" .-> L2
```

Unten (Bare-Metal) sieht man jedes Register und jeden Zustand; oben (Linux) nimmt
der Kernel einem die Arbeit ab, aber die Begriffe bleiben: Socket, Port, LISTEN,
ESTABLISHED, send/recv, close. Wer beide Seiten gebaut hat, versteht
Netzwerkprogrammierung nicht als Rezept, sondern von Grund auf.

## E5.11 Zusammenfassung

- Ein **Socket** ist ein Kommunikationsendpunkt (Protokoll + IP + Port); eine
  Verbindung ist ein Vier-Tupel.
- Das **BSD-Socket-API** (`socket/bind/listen/accept/connect/send/recv/close`) ist
  der Standard – unter Linux und als Vorbild überall.
- Das **W5500** bildet dieses API in **Register** ab; unser Treiber ist damit ein
  echter, nur hardwarenaher Socket-Server bzw. -Client.
- **TCP** ist ein Byte-Strom (Rahmung nötig), **UDP** erhält Nachrichtengrenzen.
- Robuster Netzwerkcode braucht **Timeouts, Fehlerbehandlung und korrekte
  Byte-Reihenfolge**.

Damit ist die Netzwerk-Trilogie komplett: E4 (wie Daten reisen), dieses Kapitel
(wie man dafür programmiert) und die Begleitdateien `eth_mac.v`, `w5500_model.v`,
`web_demo.c`, `tb_web.v`, `sim_web.sh`.
