# KT35 – Verifikationsstrategie und Testabdeckung

Der ganze Band steht auf einer Behauptung: „bit-genau wie TensorFlow Lite". Dieser Anhang macht
explizit, *wie* man so etwas glaubwürdig absichert – die Teststrategie als Methode, nicht nur als
Ergebnis.

## KT35.1 – Warum „es läuft" nicht reicht

Ein Netz, das die richtige Ziffer erkennt, kann trotzdem falsch rechnen – zufällig richtig, oder
nur auf diesem einen Bild. Für Hardware, die man nicht im Nachhinein patchen kann, braucht es
Gewissheit auf der Ebene **einzelner Bits**, über **viele** Fälle. Verifikation ist die Disziplin,
die aus „sieht gut aus" ein belastbares „ist korrekt" macht.

## KT35.2 – Die Testpyramide des Projekts

```mermaid
flowchart TB
  U["Unit-Tests (viele, schnell)<br/>je Modul eine Bench"]
  I["Integrationstest (mittel)<br/>End-zu-End-Co-Sim, ein Netz"]
  S["System-/Stress-Test (wenige, langsam)<br/>Fuzzing, hunderte Zufallsnetze"]
  U --> I --> S
```

- **Unit** (`tb_npu_mac/requant/mmio/soc`): prüft *ein* Modul isoliert, in Sekunden. Findet
  Logikfehler früh und genau.
- **Integration** (Co-Sim, [KT13](KT13-cosim-testbench-innen.md)): echter Kern + echter Treiber +
  echte NPU, ein konkretes Netz. Findet Nahtstellen-Fehler.
- **System** (Fuzzing): hunderte zufällige Netze gegen numpy. Findet seltene Randfälle.

Je höher in der Pyramide, desto realistischer, aber langsamer und schwerer zu lokalisieren. Darum
viele schnelle unten, wenige breite oben.

## KT35.3 – Das Orakel: woher weiß man die „richtige" Antwort?

Ein Test braucht eine **unabhängige Wahrheit** (ein „Orakel"). Hier ist es die **numpy/TFLite-
Referenz** aus `gen_cnn.py` ([KT12](KT12-referenzgenerator.md)): Sie rechnet dasselbe Netz mit
derselben Mathematik, aber in einer *anderen* Implementierung (Python statt Verilog). Stimmen
beide bit-genau überein, ist ein gemeinsamer Fehler unwahrscheinlich. Drei unabhängige
Implementierungen (TFLite-Idee, Python, Verilog, [KT15.6](KT15-tflite-referenz-kernel.md)) machen
das noch robuster.

## KT35.4 – Was Fuzzing abdeckt

Ein festes Netz testet einen Punkt; Fuzzing testet den Raum. Jeder Seed würfelt neue:

- Gewichte (positiv, negativ, Extremwerte nahe ±127),
- Eingaben (volle INT8-Spanne),
- Quant-Parameter (`M0`, `shift` – auch große Shifts, Grenzfälle).

So geraten Randfälle in den Test, an die man von Hand nie dächte: Überlauf im `srdhm`, Sättigung
am Ausgang, `shift=0`, negative Akkumulatoren. „8/8 grün" bei zufälligen CNNs
([T5.4](T5-npu-treiber-cosim.md)) heißt: nicht nur das Demo-Netz, sondern die *Maschinerie*
stimmt.

## KT35.5 – Prüfsumme über alle Schichten

Die FNV-Prüfsumme ([KT12.5](KT12-referenzgenerator.md)) über **jede** Zwischenausgabe ist der
Trick, der Abdeckung billig macht: Ein 1-Bit-Fehler in *irgendeiner* Schicht kippt den Hash. Man
muss nicht jede der tausenden Zwischenzahlen einzeln vergleichen – ein Wort genügt, und es ist
trotzdem scharf.

## KT35.6 – Grenzen der Verifikation (ehrlich)

Was die Tests **nicht** abdecken:

- **Echtes `.tflite`:** Die Zahlen kommen aus `gen_cnn.py` (synthetisch), nicht aus einem
  trainierten TF-Modell (TensorFlow nicht installiert). Der Code-Pfad ist identisch, aber die
  Quelle der Zahlen ungetestet.
- **Physische Hardware:** Simulation ist nicht Silizium. Timing, Takt, reale UART – all das prüft
  erst der Board-Lauf (`npu!`, [T6.8](T6-modell-aufs-board.md)).
- **Analoge/Metastabilitäts-Effekte:** CDC-Brücken, reale Taktjitter – in Simulation idealisiert.

Diese Grenzen stehen offen in den Status-Tabellen ([T6.9](T6-modell-aufs-board.md)). „Bit-genau
in Simulation bewiesen" ist eine präzise, keine beschönigte Aussage.

## KT35.7 – Die Regel beim Ändern

Jede Code-Änderung (Hardware *oder* Treiber) durchläuft: Unit-Benches → Co-Sim → Fuzzing. Erst
wenn alle grün sind, gilt sie als sicher. Das kostet Minuten, spart aber Stunden Fehlersuche –
und verhindert, dass eine „kleine" Änderung unbemerkt die Bit-Genauigkeit bricht. Verifikation
ist kein einmaliger Akt, sondern ein Netz, das jede Änderung auffängt.

> 🦣 **Die Lehre dieses Anhangs.** Glaubwürdigkeit entsteht durch Methode: eine Testpyramide
> (Unit → Integration → Fuzzing), ein unabhängiges Orakel (numpy/TFLite), eine scharfe Prüfsumme
> über alle Schichten – und die ehrliche Benennung dessen, was noch *nicht* geprüft ist. „Bit-genau"
> ist dann keine Hoffnung, sondern ein Testergebnis.
