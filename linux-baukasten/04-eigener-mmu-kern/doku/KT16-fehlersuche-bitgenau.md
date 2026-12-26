# KT16 – Fehlersuche: wie man eine Bit-Abweichung findet

„Die Co-Sim ist rot – die Prüfsumme stimmt nicht." Was nun? Dieser Anhang ist die
Werkzeugkiste für genau diesen Moment: wie man eine bit-genaue Abweichung systematisch
einkreist, und welche Fehlerklassen am häufigsten dahinterstecken.

## KT16.1 – Das Grundprinzip: halbieren

Die FNV-Prüfsumme ([KT12](KT12-referenzgenerator.md)) sagt „irgendwo stimmt etwas nicht", aber
nicht *wo*. Die Lösung ist **binäre Suche über die Schichten**: Man vergleicht nicht nur das
Endergebnis, sondern lässt Referenz und Hardware **pro Schicht** eine Prüfsumme ausgeben.

```mermaid
flowchart TB
  A["Gesamt-Prüfsumme falsch"] --> B{"Conv1-Ausgabe == Ref?"}
  B -->|ja| C{"Pool-Ausgabe == Ref?"}
  B -->|nein| X1["Fehler in Conv1<br/>(MAC/Requant/im2col)"]
  C -->|ja| D{"Conv2-Ausgabe == Ref?"}
  C -->|nein| X2["Fehler im Pooling (CPU)"]
  D -->|nein| X3["Fehler in Conv2"]
  D -->|ja| X4["Fehler in FC/Argmax"]
```

Ist die erste abweichende Schicht gefunden, schaut man sich **den ersten abweichenden Wert**
darin an – meist verrät schon *wie* er abweicht die Ursache (KT16.3).

## KT16.2 – Drei Ebenen gegeneinander halten

Weil dieselbe Mathematik dreifach existiert (TFLite-Idee, Python-`gen`, Verilog-HW), kann man
Fehler **lokalisieren**, indem man Ebenen paart:

| Vergleich | wenn ungleich → Fehler in … |
|---|---|
| `quantize.py` vs. TFLite-Interpreter | der Parameter-Extraktion (M0/shift/bias) |
| `gen_cnn.py`-numpy vs. `quantize.py` | einer der Python-Nachbauten |
| Verilog-Unit-Bench vs. numpy | der Hardware (`npu_mac`/`npu_requant`) |
| Co-Sim vs. numpy | dem Treiber/der Orchestrierung (im2col, Packen, Offsets) |

Das grenzt den Suchraum drastisch ein: Stimmt die Requant-Unit-Bench, aber die Co-Sim nicht,
liegt es **nicht** an der Requantisierung, sondern an der Software drumherum.

## KT16.3 – Die üblichen Verdächtigen

Bit-Abweichungen haben meist eine von wenigen Ursachen:

1. **Nicht gesetzter `gp`** → `const`-Arrays lesen Müll ([KT14](KT14-crt0-linker-baremetal.md)).
   Symptom: *völliger* Unsinn, schon in Schicht 1.
2. **Byte-Reihenfolge beim Packen** → `npu_pack4` muss Lane 0 in Bits [7:0] legen; vertauscht
   man die Lanes, ist jedes Punktprodukt falsch, aber „plausibel groß".
3. **Vorzeichenerweiterung** → INT8 als `unsigned` gelesen (`0xFB` = 251 statt −5). Symptom:
   negative Werte explodieren.
4. **Off-by-one im `im2col`** → ein Patch um eine Zeile/Spalte verschoben. Symptom: Ergebnis
   fast richtig, an Rändern falsch.
5. **Falsche Requant-Konvention** → `shift`-Vorzeichen oder `frexp`-Interpretation vertauscht
   ([T2](T2-tflite-int8-quantisierung.md), [KT8](KT8-rechenuebungen.md) Aufg. 11).
6. **Rundung statt Sättigung am Ausgang** → Werte „laufen um" (`127+1=−128`) statt zu klemmen.
7. **Race beim `done`-Bit** → Ergebnis gelesen, bevor `STATUS.done` steht. Symptom:
   sporadisch, nicht reproduzierbar.

## KT16.4 – Werkzeuge

- **`$display` in Verilog** an der verdächtigen Stelle (z. B. `acc`, `rq_q` je Zelle) – die
  billigste und oft schnellste Methode.
- **Zwischen-Prüfsummen** in `cnn_test.c` je Schicht ausgeben und mit `gen_cnn.py` abgleichen.
- **Ein einziges, kleines Netz** (festes `gen_cnn.py` ohne SEED) – Zufallsnetze erst, wenn das
  feste grün ist.
- **Dieselben Eingaben** durch `quantize.py` und den Verilog-Bench jagen und Byte für Byte
  vergleichen.
- **Der `npu!`-Monitor** ([T6](T6-modell-aufs-board.md)) für den allerersten Hardware-Schritt:
  rechnet der MMIO-Pfad überhaupt (`acc=10`)?

## KT16.5 – Eine echte Fehlergeschichte

Der `gp`-Bug aus [KT14](KT14-crt0-linker-baremetal.md) äußerte sich so: Die Requant-Unit-Bench
war grün, die numpy-Referenz stimmte, aber die **Co-Sim** lieferte Unsinn ab Schicht 1. Nach
KT16.2 war klar: Der Fehler liegt **zwischen** korrekter Hardware und korrekter Mathematik –
also in der Software/Anbindung. Ein `$display` der ersten gelesenen Gewichte zeigte lauter
`0x00000013` (NOP-Opcode) statt der Gewichte → die Zugriffe landeten im Code → `gp` war 0. Eine
Zeile in `crt0.S` behob alles. **Methode schlägt Raten:** Ohne das schichtweise Einkreisen
hätte man tagelang in `npu_mac.v` gesucht, wo gar kein Fehler war.

> 🦣 **Die Lehre dieses Anhangs.** Bit-genaue Fehlersuche ist Halbieren plus Paaren: Wo weicht
> es zuerst ab (welche Schicht), und zwischen welchen zwei korrekten Ebenen sitzt der Fehler?
> Weil dieselbe Rechnung dreifach existiert, ist fast jeder Fehler in wenigen Schritten
> eingekreist – und die üblichen Verdächtigen (gp, Byte-Order, Vorzeichen, Off-by-one) hat man
> dann schnell im Blick.
