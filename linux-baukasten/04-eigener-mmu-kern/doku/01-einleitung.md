# Kapitel 1 – Einleitung & Projektüberblick

## 1.1 Worum geht es?

Stell dir vor, du hältst ein Stück Hardware in der Hand, auf dem **nichts**
vorgegeben ist – kein Prozessor, kein Speicher-Controller, kein BIOS. Nur ein
Feld aus Logikzellen, die du beliebig verschalten kannst. Deine Aufgabe: Aus
diesem leeren Feld einen **vollständigen Computer** zu formen, der am Ende ein
echtes Linux bootet.

Genau das ist dieses Projekt. Das „leere Feld" ist ein **FPGA** (Field
Programmable Gate Array) auf dem **Sipeed Tang Nano 20K** – ein Board für rund
20 Euro. Darauf entsteht Schicht für Schicht:

1. ein **eigener RISC-V-Prozessor** (die CPU, die Befehle ausführt),
2. die **Peripherie** drumherum (Timer, Interrupt-Controller, serielle Konsole),
3. ein **Speicher-Controller** für die 8 MB SDRAM des Boards,
4. die **Firmware** (eine schlanke „SBI", das Gegenstück zum BIOS/UEFI),
5. und schließlich der Versuch, **Linux** als Betriebssystem darauf zu starten.

Das Besondere: **Jeder einzelne Baustein ist selbst entworfen.** Es wird kein
fertiger Prozessor-Kern eingekauft, keine fertige IP-Bibliothek eingebunden. Der
Prozessor, der Speicher-Controller, die Firmware – alles entsteht von Hand, Zeile
für Zeile, und wird einzeln getestet.

## 1.2 Warum sollte man so etwas tun?

Es gibt fertige, erprobte Lösungen (z. B. den VexRiscv-Kern oder gekaufte
Mikrocontroller). Warum also alles selbst bauen? Drei Gründe:

- **Verstehen.** Wer einen Prozessor selbst baut, versteht danach, was *wirklich*
  passiert, wenn eine CPU einen Befehl ausführt, wie virtueller Speicher
  funktioniert, wie ein Betriebssystem bootet. Dieses Wissen bekommt man nicht,
  indem man fertige Bausteine zusammensteckt.
- **Kontrolle.** Jedes Verhalten ist nachvollziehbar und veränderbar. Es gibt
  keine „Black Box".
- **Es geht.** Die offene RISC-V-Architektur und offene FPGA-Werkzeuge machen es
  heute möglich, so etwas als Einzelperson zu stemmen. Vor zehn Jahren wäre das
  undenkbar gewesen.

💡 **Hintergrund – die Tragweite.** Einen Computer, der Linux bootet, von der
Logikzelle an selbst zu bauen, berührt praktisch jede Ebene der Informatik:
Digitaltechnik, Rechnerarchitektur, Betriebssysteme, Compiler, Firmware. Es ist
ein „Mikrokosmos" der gesamten Computertechnik.

## 1.3 Die Hardware: Tang Nano 20K

Das Board trägt einen FPGA-Chip von **Gowin**, Typ **GW2AR-LV18QN88C8/I7** (kurz
GW2AR-18C). Für uns zählen diese Eigenschaften:

| Ressource | Menge | Wofür wir sie nutzen |
|-----------|-------|----------------------|
| Logikzellen (LUT4) | ~20.736 | die gesamte Logik (CPU, Controller …) |
| Flipflops (DFF) | ~15.552 | alle Register/Zustände |
| Block-RAM (BSRAM) | 46 Blöcke | das Boot-RAM, interne Puffer |
| DSP-Blöcke | 48 | der Hardware-Multiplizierer |
| PLL | 2 | Takterzeugung |
| **Eingebettetes SDRAM** | **8 MB** (64 Mbit) | Hauptspeicher für Linux |

Dazu Pins für einen **27-MHz-Takt**, eine **serielle Schnittstelle** (UART, über
USB am PC als `/dev/ttyUSB1`), **LEDs**, HDMI, SD-Karte u. v. m.

📐 **Diagramm – die physische Sicht:**

```
        USB ───► FTDI ───► JTAG  (ttyUSB0, zum Flashen)
                       └──► UART  (ttyUSB1, serielle Konsole)

        ┌─────────────────────────────┐
        │  Gehäuse des GW2AR-18C       │
        │   ┌─────────┐  ┌──────────┐  │
        │   │  FPGA   │◄─┤ 8 MB     │  │  ← beide im selben Chip-Gehäuse!
        │   │  (Logik)│─►│ SDRAM-Die│  │
        │   └─────────┘  └──────────┘  │
        └─────────────────────────────┘
           27 MHz Takt ──►
           LEDs ◄──
```

⚠️ **Wichtig von Anfang an:** Die 8 MB SDRAM sind für modernes Linux **sehr**
wenig (üblich sind ≥ 16 MB). Diese Grenze zieht sich durch das ganze Projekt und
ist der härteste Gegner beim Linux-Boot. Mehr dazu in [Kapitel 18](18-linux-anforderungen.md).

## 1.4 Der rote Faden: Meilensteine M1 bis M9

Ein Prozessor ist zu komplex, um ihn „in einem Rutsch" zu bauen. Darum wird er in
**Meilensteine** zerlegt. Jeder Meilenstein ist für sich lauffähig und **einzeln
getestet**, bevor der nächste beginnt. Das ist die wichtigste Arbeitsregel des
Projekts: *Niemals auf ungetestetem Fundament weiterbauen.*

```mermaid
graph LR
  M1[M1 RV32I<br/>Basiskern] --> M2[M2 +M<br/>Mul/Div]
  M2 --> M3[M3 +A<br/>Atomics]
  M3 --> M4[M4 +Zicsr<br/>Traps/Privileg]
  M4 --> M5[M5 +Sv32<br/>MMU]
  M5 --> M6[M6<br/>CLINT/PLIC]
  M6 --> M7[M7<br/>SDRAM-Ctrl]
  M7 --> M8[M8<br/>Mini-SBI]
  M8 --> M9[M9<br/>SoC+Linux]
```

| M | Inhalt | Ergebnis |
|---|--------|----------|
| **M1** | RV32I-Basiskern | führt einen Mini-Kernel aus, identisch zum Referenzprozessor |
| **M2** | + Multiplikation/Division | 8 Befehle × 8 Operanden korrekt |
| **M3** | + Atomics | 10/10 Atomic-Tests |
| **M4** | + CSRs, Traps, Privileg-Ebenen | 13/13 |
| **M5** | + Sv32-MMU (virtueller Speicher) | 5/5 |
| **M6** | + CLINT/PLIC (Timer, Interrupts) | 3/3 |
| **M7** | SDRAM-Controller | 26/26 |
| **M8** | Mini-SBI (Firmware) | M→S-Übergang + Timer |
| **M9** | SoC zusammenbauen, aufs Board, Linux | siehe unten |

Jede Zahl wie „10/10" bedeutet: ein **selbstprüfendes Testprogramm** lief in der
Simulation und bestätigte alle erwarteten Ergebnisse. Wie diese Tests
funktionieren, zeigt [Kapitel 4](04-toolchain.md) und die jeweiligen Baustein-
Kapitel.

## 1.5 Was am Ende wirklich lief

Ehrlichkeit ist Teil der Dokumentation. Der Stand (siehe [Kapitel 21](21-debugging-ausblick.md)):

- ✅ **Der eigene Prozessor läuft auf echter Hardware** – als Bitstream auf dem
  Board, Konsole über UART, LED-Lauflicht.
- ✅ **Die 8 MB SDRAM funktionieren** – der selbst gebaute Controller wurde am
  Board geprüft: „SDRAM OK, alle Muster korrekt zurückgelesen".
- ✅ **Die Firmware (SBI) ist Linux-tauglich** – in Simulation voll verifiziert:
  Konsole, Timer, der Sprung von M- nach S-Mode, virtueller Speicher.
- ✅ **Der Linux-Kernel wurde gebaut** – ein echtes Linux 6.6, passend für unseren
  Kern konfiguriert (rv32ima ohne Compressed), 5,1 MB groß.
- ✅ **Die Boot-Chain funktioniert** – die Firmware lädt den 5-MB-Kernel über die
  serielle Leitung ins SDRAM und springt in den Kernel.
- 🔧 **Offen:** Der Kernel läuft nach der Übergabe (noch) stumm – er faultet sehr
  früh. Das Debugging dieser „letzten Meile" ist Thema von [Kapitel 21](21-debugging-ausblick.md).

Mit anderen Worten: Der komplette **selbst gebaute Hardware- und Firmware-Stack
funktioniert bis zur Kernel-Übergabe.** Das ist – für ein Einzelprojekt auf 8 MB
RAM – ein beachtliches Ergebnis.

## 1.6 Die Struktur dieses Buches

- **Teil I (Kapitel 2–6)** legt das Fundament: Wie funktioniert ein FPGA? Wie
  beschreibt man Logik in Verilog? Wie arbeitet die Toolchain? Wie funktioniert
  überhaupt ein Prozessor, und was ist RISC-V? Wer das schon kann, überspringt.
- **Teil II (Kapitel 7–14)** baut den Prozessor und seine Peripherie – Meilenstein
  für Meilenstein, mit jedem Zustandsautomaten und jeder Design-Entscheidung.
- **Teil III (Kapitel 15–17)** wechselt zur Software: Wie programmiert man den
  nackten Kern? Was ist die SBI? Wie bootet das System?
- **Teil IV (Kapitel 18–21)** widmet sich Linux: Anforderungen, Kernel-Bau,
  Boot-Internas, Debugging.
- **Anhänge** liefern Referenzen zum Nachschlagen.

## 1.7 Eine Bemerkung zur Arbeitsweise

Dieses Projekt entstand **testgetrieben**. Der Leitsatz: Lieber einen kleinen
Baustein bauen und *beweisen*, dass er stimmt, als einen großen bauen und *hoffen*.
Jeder Meilenstein wurde in einem **Simulator** (Software, die die Verilog-Hardware
Takt für Takt nachrechnet) gegen ein selbst geschriebenes Testprogramm geprüft,
bevor er auf echte Hardware kam. Dieser Ansatz hat unzählige Stunden Fehlersuche
erspart – denn einen Fehler in der Simulation zu finden dauert Minuten, auf dem
Board Stunden.

Diese Disziplin ist vielleicht die wichtigste Lektion des ganzen Projekts, und sie
zieht sich durch jedes Kapitel.

---

*Weiter mit [Kapitel 2 – Wie ein FPGA funktioniert](02-fpga-grundlagen.md).*
