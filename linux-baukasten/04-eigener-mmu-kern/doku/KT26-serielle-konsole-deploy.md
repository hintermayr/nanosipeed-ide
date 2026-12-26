# KT26 – Die serielle Konsole und das Deploy-Protokoll

Zwischen PC und Board fließt fast alles über **eine serielle Leitung** (UART): die
Debug-Konsole, die `npu?`/`npu!`-Kommandos und das Aufspielen von Firmware/Kernel/DTB. Dieser
Anhang erklärt, wie das funktioniert – vom Byte bis zum Datei-Upload.

## KT26.1 – Was eine UART tut

UART (Universal Asynchronous Receiver/Transmitter) überträgt Bytes seriell, Bit für Bit, ohne
eigene Taktleitung. Beide Seiten müssen dieselbe **Baudrate** (Bits/s) eingestellt haben. Ein
Byte reist als Start-Bit, 8 Datenbits, Stopp-Bit:

```
Ruhe  Start  b0 b1 b2 b3 b4 b5 b6 b7  Stopp  Ruhe
 1  →   0  →  <--- 8 Datenbits --->  →  1  →  1
```

Im SoC sind das zwei kleine Module: `uart_tx.v` (senden) und `uart_rx.v` (empfangen), mit einem
Teiler, der aus dem Systemtakt die Baudrate macht.

## KT26.2 – Die Register

Aus Sicht der Firmware ist die UART ein paar MMIO-Register (hier die des Monitor-Boards,
[KT7](KT7-vollstaendige-listings.md)):

```c
#define UART_DATA (*(volatile unsigned*)0x02000008u)  // schreiben = senden
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)  // bit0=tx_busy, bit1=rx_valid
#define UART_RX   (*(volatile unsigned*)0x02000014u)  // lesen = empfangenes Byte
```

Senden: warten bis `tx_busy=0`, dann Byte in `UART_DATA`. Empfangen: warten bis `rx_valid=1`,
dann Byte aus `UART_RX`. Genau das machen `pc()`/`UART_RX` in `npu_mon.c`.

## KT26.3 – Baudrate = Systemtakt / Teiler

Die Baudrate ist fest an den Systemtakt gekoppelt:

```
Baud = Systemtakt / UART_DIV
Monitor-Board: 27 MHz / 234 ≈ 115200 Baud
großes Board:  sysclk / 27  (z.B. 33,75 MHz/27 = 1,25 MBaud)
```

**Falle:** Stimmt die Baudrate am PC nicht mit der des Boards überein, kommt nur Kauderwelsch.
Beim Monitor-Board also **115200**, beim großen SoC die entsprechend höhere Rate. Das ist der
häufigste „Konsole stumm/wirr"-Fehler ([T6.11](T6-modell-aufs-board.md)).

## KT26.4 – Das `npu?`/`npu!`-Protokoll

Der Monitor ist ein **zeilenweiser** Interpreter: Der PC schickt Text + `\n`, das Board
antwortet mit `[NPU]`-präfixierten Zeilen. Das Präfix ist kein Zufall – die IDisplay
([T7](T7-npu-studio-ide.md)) filtert per Regex genau darauf und spiegelt die Antworten in den
NPU-Info-Tab:

```
PC →  "npu?\n"
Board → "[NPU] STATUS=0x0 NCHUNK=0x1 CFG=0x0 NBATCH=0x1"
Board → "[NPU] ACC=0xa RESULT=0xa ..."
```

Ein textbasiertes, menschenlesbares Protokoll ist bewusst gewählt: Man kann es mit jedem
Terminal bedienen, ohne Spezial-Tool, und es ist trotzdem maschinell parsebar.

## KT26.5 – Dateien aufspielen: Seriell → SD

Für Dinge, die zu groß fürs BRAM sind (Kernel, Rootfs, große Modelle), läuft board-seitig ein
kleiner SD-Schreibdienst (`sdwrite.fs`); PC-seitig schiebt `sdput.py` Dateien hinüber:

```mermaid
flowchart LR
  PC["sdput.py (PC)<br/>Datei in Blöcke"] -->|UART, hohe Baudrate| B["sdwrite (Board)<br/>Block → SD-Sektor"]
  B --> SD["SD-Karte<br/>IMAGE / BOARD.DTB"]
```

So aktualisiert man den Kernel **im laufenden Board**, ohne die Karte herauszunehmen. Wegen der
Datenmengen fährt man die UART dabei auf hohe Raten (z. B. 1,25 MBaud) – und braucht dafür
`pyserial`, das solche nicht-Standard-Raten kann, wo einfache Terminals aufgeben.

## KT26.6 – Warum seriell (und nicht USB/Ethernet)?

UART ist winzig in Hardware (zwei kleine Module, kein Stack), robust und überall vorhanden –
der BL616-Debug-Chip des Tang Nano 20K stellt sie als USB-seriell am PC bereit. Ethernet oder
USB-Device wären um Größenordnungen mehr Logik und Protokoll. Für Konsole, Debugging und
gelegentliches Datei-Aufspielen ist seriell genau richtig – klein, verständlich, selbst
baubar. Dieselbe Philosophie wie bei der NPU: das Einfachste, das die Aufgabe erfüllt.

> 🦣 **Die Lehre dieses Anhangs.** Eine serielle Leitung genügt für erstaunlich viel: Konsole,
> ein textbasiertes NPU-Debug-Protokoll und sogar Datei-Uploads auf die SD-Karte. Zwei kleine
> UART-Module, eine passende Baudrate (Systemtakt/Teiler) und ein menschenlesbares Protokoll –
> mehr braucht die Kommunikation zwischen PC und selbstgebautem Rechner nicht.
