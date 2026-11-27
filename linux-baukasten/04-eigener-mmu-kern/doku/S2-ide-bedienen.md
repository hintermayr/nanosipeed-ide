# S2 – Die NanoSipeed IDE bedienen

Jetzt arbeiten wir konkret mit der IDE. Ziel: ein fertiges System auswählen, es
simulieren, bauen und aufs Board flashen – alles per Mausklick, und verstehen, was
dabei passiert.

## S2.1 Die Oberfläche

Die IDE gliedert sich in **Tabs** (oben) und eine Werkzeugleiste mit den vier
wichtigen Knöpfen:

```
   [ ▶ Simulieren ]  [ Build ]  [ ⚡ Flash (SRAM) ]  [ ⬇ In Flash ]

   Tabs:  Editor | Blöcke | SoC | Board/Pinout | Simulator/Debugger | ...
```

- **▶ Simulieren** – startet die Logik-Simulation (iverilog) und zeigt Wellenformen.
- **Build** – synthetisiert den Bitstream (yosys → nextpnr → gowin_pack).
- **⚡ Flash (SRAM)** – lädt den Bitstream flüchtig ins FPGA (schnell, zum Testen).
- **⬇ In Flash** – schreibt ihn dauerhaft ins SPI-Flash.

## S2.2 Ein System auswählen (SoC-Baukasten)

Im **SoC**-Tab wählst du eine fertige Variante. Mitgeliefert sind u. a.:

| Variante | Was sie tut |
|----------|-------------|
| **Mini-Kernel** | eigener RISC-V mit kooperativem Multitasking (3 Tasks) |
| **HDMI-Terminal** | UART-Eingaben erscheinen als Text auf dem Bildschirm |
| **ZX80 / C64 / CPC / Apple II** | Retro-Rechner-Emulatoren mit HDMI-Grafik + Tastatur |
| **PS/2-Maus/Tastatur → HDMI** | Grafik mit Mauszeiger |

Dazu kommt der **eigene RISC-V-SoC** (RV32IMA + Peripherie), den dieses Buch baut.
Du wählst eine Variante, dazu die **Firmware** (das Programm, das die CPU ausführt).

## S2.3 Firmware schreiben

Im **Editor**-Tab schreibst du die Firmware in C (oder Assembler). Die IDE kennt
die Speicherkarte (UART, LEDs, Timer …) und bietet Vorlagen. Für Einsteiger gibt es
den **Block-Editor**: Programmlogik per grafischen Blöcken zusammenstecken, die IDE
erzeugt daraus den Code (`codegen.js`). Beispiel-Firmware (C):
```c
#define LED (*(volatile unsigned*)0x02000000)
void main(void){ for(;;){ LED = LED + 1; for(volatile int d=0;d<1000000;d++); } }
```

## S2.4 Simulieren (bevor es Hardware wird)

Ein Klick auf **▶ Simulieren** baut Firmware + SoC und lässt beides in der
Simulation laufen. Im **Simulator/Debugger**-Tab siehst du:
- die **UART-Ausgabe** (was dein Programm „sagt"),
- **Wellenformen** der Signale (Takt, Bus, Register) – wie ein Logikanalysator.

💡 **Warum zuerst simulieren?** Ein Fehler in der Simulation ist in Sekunden
gefunden (du siehst jedes Signal), auf dem Board dauert dasselbe Stunden. Das ist
die wichtigste Arbeitsregel ([Kapitel 1](01-einleitung.md)).

## S2.5 Bauen (Bitstream)

**Build** fährt den kompletten FPGA-Flow ([Kapitel 4](04-toolchain.md)):
```
   Firmware → firmware.hex  (ins Boot-RAM)
   Verilog  → yosys (Synthese) → nextpnr (Place&Route) → gowin_pack → .fs
```
Die IDE zeigt dabei die **Auslastung** (LUT4, BSRAM …) und die **maximale
Taktfrequenz (fmax)** – wichtig, um zu sehen, ob das Design passt und schnell genug
ist.

## S2.6 Flashen und testen

- **⚡ Flash (SRAM):** lädt den Bitstream sofort ins FPGA. Nach dem Ausschalten weg
  – ideal zum Ausprobieren.
- **⬇ In Flash:** schreibt ihn ins SPI-Flash. Der Chip „ist" dann dieses Design,
  auch nach dem Neustart.

Danach die **serielle Konsole** öffnen (ttyUSB1, 115200), um mit deinem Programm zu
reden – die IDE hat dafür ein eingebautes Terminal, alternativ `picocom -b 115200
/dev/ttyUSB1`.

## S2.7 Der Board-/Pinout-Tab

Hier siehst du, welcher Verilog-Port auf welchem physischen Pin liegt (die `.cst`,
[Kapitel 4](04-toolchain.md)). Für eigene Peripherie (CAN, SPI …) ordnest du hier
freie Header-Pins zu.

## S2.8 Der typische Arbeitszyklus

```mermaid
graph LR
  A[Firmware/SoC wählen] --> B[▶ Simulieren]
  B -->|ok| C[Build]
  B -->|Fehler| A
  C --> D[⚡ Flash SRAM]
  D --> E[Konsole testen]
  E -->|passt| F[⬇ In Flash dauerhaft]
  E -->|nicht| A
```

Dieser Zyklus – **wählen → simulieren → bauen → flashen → testen** – ist der Kern
jeder FPGA-Arbeit und zieht sich durch alle folgenden Kapitel.

## S2.9 Zusammenfassung

- Vier Knöpfe: **▶ Simulieren**, **Build**, **⚡ Flash (SRAM)**, **⬇ In Flash**.
- Im **SoC**-Tab eine Variante wählen (inkl. eigener RISC-V), im **Editor** die
  Firmware schreiben (auch per **Blöcke**).
- **Immer zuerst simulieren** (UART-Ausgabe + Wellenformen), dann bauen, dann
  flashen.
- Der **Board/Pinout**-Tab zeigt/ändert die Pin-Zuordnung.
- Arbeitszyklus: **wählen → simulieren → bauen → flashen → testen**.

---

*Weiter mit [S3 – Den eigenen Kern simulieren](S3-kern-simulieren.md).*
