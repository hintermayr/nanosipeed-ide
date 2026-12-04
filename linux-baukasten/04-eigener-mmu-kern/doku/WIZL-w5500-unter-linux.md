# WIZL – Netzwerk unter Linux: den W5500 aus der Shell steuern

In [Kapitel E4](#chap-E4-ethernet-tcpip) und [WIZ](#chap-WIZ-ethernet-wiznet) haben
wir das WIZnet W5500 kennengelernt: ein Chip, der den **kompletten TCP/IP-Stack in
Hardware** erledigt und nur über SPI angesprochen wird. Dort lief der Webserver
*bare-metal* ([`web_demo.c`](../web_demo.c)). Dieses Kapitel bringt denselben Chip
**unter das laufende Linux** – als zwei Shell-Befehle `netup` und `httpd`, ohne einen
einzigen Kernel-Netzwerktreiber. Das ist der pragmatische Weg zu „Netz" auf 8 MB RAM.

## WIZL.1 Warum kein Linux-Netzwerkstack?

Der naheliegende Weg wäre ein **netdev-Treiber**: Man schreibt einen Kernel-Treiber,
der den W5500 im MACRAW-Modus (rohe Ethernet-Rahmen) betreibt, und lässt Linux seinen
eigenen TCP/IP-Stack darüberlegen. Das ist mächtig – `ping`, `ssh`, jedes Programm
spräche dann über Sockets. Aber es kostet: Linux' Netzstack (`CONFIG_INET`, ARP,
Routing, Socket-Schicht) belegt Code und RAM, und auf 8 MB ist jedes Kilobyte spürbar.

Die Einsicht: **Der W5500 macht TCP/IP schon selbst.** Wir brauchen Linux' Stack gar
nicht, um eine Verbindung aufzubauen. Es genügt, dem Chip von der Shell aus seine
IP-Adresse zu geben und seine Socket-Register zu bedienen. Das ist kleiner, schneller
umgesetzt und zeigt sofort ein Ergebnis. (Der volle netdev-Treiber bleibt als
späterer, größerer Schritt möglich.)

## WIZL.2 Der Zugriffsweg: `/dev/mem` statt direktem MMIO

Bare-metal schreibt `web_demo.c` einfach auf die Adresse des `eth_mac`:

```c
#define ETH_DATA (*(volatile unsigned*)0x02005000u)   /* geht nur ohne MMU/OS */
```

Unter Linux im User-Mode geht das **nicht** – der Prozess sieht nur virtuellen
Speicher, physische MMIO-Adressen sind unsichtbar. Der Umweg ist das Gerät
`/dev/mem`: Es bildet physischen Speicher als Datei ab. Man positioniert den
Dateizeiger per `lseek` auf die physische Adresse und liest/schreibt dort 32-Bit-Worte
– genau das, was die Shell-Befehle `peek`/`poke` aus [Kapitel 23](#chap-23-interaktive-shell)
schon tun. Daraus wird unsere SPI-Byte-Übertragung:

```c
#define ETH_BASE 0x02005000u
static void     eth_w(long fd, unsigned off, unsigned v){ mem_seek(fd, ETH_BASE+off); SC3(SYS_write, fd, &v, 4); }
static unsigned eth_r(long fd, unsigned off){ unsigned v=0; mem_seek(fd, ETH_BASE+off); SC3(SYS_read, fd, &v, 4); return v; }

static unsigned espi(long fd, unsigned b){     /* ein SPI-Byte senden/empfangen */
    eth_w(fd, 0x00, b);                         /* DATA schreiben startet Transfer   */
    while(eth_r(fd, 0x08) & 1u){}               /* STAT Bit0 = busy -> warten         */
    return eth_r(fd, 0x00) & 0xFFu;             /* zuletzt empfangenes Byte           */
}
```

Jedes SPI-Byte kostet so ein paar Syscalls – messbar langsamer als direkter MMIO, aber
für ein paar hundert Register-Zugriffe pro HTTP-Anfrage völlig ausreichend (wenige
Millisekunden). Darüber liegt dieselbe W5500-Rahmung wie bare-metal: zwei Adressbytes,
ein Kontrollbyte `(BSB<<3)|(RW<<2)`, dann die Daten – gekapselt in `w5wr`/`w5rd` und
den 8/16-Bit-Varianten.

## WIZL.3 `netup`: IP setzen, Ping geht

Der erste sichtbare Schritt ist überraschend klein. Sobald der W5500 seine
Netzwerk-Identität kennt, **beantwortet er ICMP-Ping völlig selbstständig** – die
Hardware macht ARP und Echo-Reply, ohne dass ein einziges Byte durch Linux läuft.

```c
static void cmd_netup(const char *iparg){
    long fd = eth_open();                                   /* /dev/mem */
    if(w5r8(fd, BSB_COM, 0x0039) != 0x04){ /* VERSIONR muss 0x04 sein */ return; }
    unsigned char mac[6] = {0x00,0x08,0xDC,0x01,0x02,0x03};
    w5wr(fd, BSB_COM, 0x0009, mac, 6);                      /* SHAR = MAC          */
    unsigned char gw[4] = {192,168,1,1};  w5wr(fd, BSB_COM, 0x0001, gw, 4);  /* GAR  */
    unsigned char sn[4] = {255,255,255,0};w5wr(fd, BSB_COM, 0x0005, sn, 4);  /* SUBR */
    unsigned char ip[4] = {192,168,1,50}; w5wr(fd, BSB_COM, 0x000F, ip, 4);  /* SIPR */
}
```

Danach am PC:

```
$ ping 192.168.1.50
64 bytes from 192.168.1.50: icmp_seq=1 ttl=128 time=0.4 ms
```

Das ist der Moment, in dem der eigene Prozessor zum ersten Mal „im Netz ist" – und es
war nur das Beschreiben von vier Registern.

## WIZL.4 `httpd`: eine Seite ausliefern

Der zweite Schritt nutzt **Socket 0** des W5500 als TCP-Server. Die Zustandsmaschine
ist dieselbe wie bare-metal, nur dass jedes Register jetzt über `/dev/mem` läuft:

```mermaid
flowchart TD
  A["Sn_MR = TCP"] --> B["Sn_CR = OPEN"]
  B --> C{"Sn_SR = INIT?"}
  C --> D["Sn_CR = LISTEN"]
  D --> E{"Sn_SR = LISTEN"}
  E --> F{"Sn_SR = ESTABLISHED?"}
  F --> G["RX lesen: Sn_RX_RSR / Sn_RX_RD / RECV"]
  G --> H["Antwort in TX: Sn_TX_WR / SEND"]
  H --> I["Sn_CR = DISCON"]
```

Zwei praktische Details, die den Unterschied zwischen „Demo" und „benutzbar" machen:

- **Abbrechbar.** Die Warteschleife auf eine Verbindung (`while Sn_SR != ESTABLISHED`)
  würde sonst die Shell einfrieren. `httpd` schaltet `stdin` kurz in den rohen,
  nicht-blockierenden Modus (termios `VMIN=0, VTIME=0`) und prüft bei jedem Durchlauf
  mit einem `read`, ob eine Taste kam – dann bricht es sauber ab und stellt das
  Terminal wieder her. Zusätzlich hat jede Warteschleife einen Zähler als Notbremse.
- **Content-Length korrekt.** Der Server misst die Länge der HTML-Seite und schreibt
  sie in den HTTP-Kopf, sonst wartet der Browser ewig auf mehr Daten.

Im Browser erscheint dann:

> **Hallo vom eigenen RISC-V!**
> Dieser Webserver läuft unter Linux auf einem selbst gebauten RV32IMA-Prozessor im
> Tang Nano 20K, angebunden über ein WIZnet W5500.

## WIZL.5 Verdrahtung und Einordnung

Der `eth_mac`-Core liegt im SoC bei `0x0200_5000`; die SPI-Leitungen sind auf freie
Header-Pins geführt (siehe [Pin-Übersicht](#chap-PINS-pin-uebersicht)):

| W5500 | Tang-Nano-Pin |
|-------|---------------|
| SCLK  | 76 |
| MOSI  | 77 |
| MISO  | 48 (Pull-Up) |
| SCS   | 49 |
| 3V3 / GND | Versorgung |

Bewusst **nicht** auf Pin 85/86 – die liegen im microSD-Bereich und teilen sich sonst
mit dem Kartensockel.

Ehrliche Grenzen: Dies ist ein **Hardware-Socket**-Ansatz, kein Linux-Netzwerkstack.
`ping` und ein TCP-Server funktionieren, aber `ssh`, `wget` oder beliebige Netzprogramme
bräuchten entweder den W5500 im MACRAW-Modus mit einem echten netdev-Treiber **oder**
einen eigenen Dienst pro Anwendung. Für den nächsten großen Schritt – verschlüsselter
Zugang (SSH) – ist damit zumindest die Transportschicht vorhanden; der Krypto-Teil
bleibt ein eigenes Projekt.
