# KT39 – KI am Rand: Energie, Latenz und warum INT8 auf dem FPGA

Warum überhaupt ein Netz auf einem winzigen FPGA laufen lassen, wenn es in der Cloud riesige
GPUs gibt? Dieser Anhang erklärt die Gründe für **Edge-Inferenz** – und warum INT8 auf
selbstgebauter Hardware dafür genau richtig ist.

## KT39.1 – Cloud vs. Edge

```mermaid
flowchart LR
  subgraph Cloud
    S["Sensor"] -->|Netz, Latenz, Datenschutz?| C["GPU im Rechenzentrum"]
    C -->|Antwort zurück| A1["Aktor"]
  end
  subgraph Edge
    S2["Sensor"] --> E["Mammut-NPU am Gerät"] --> A2["Aktor"]
  end
```

**Cloud:** große Modelle, aber jede Inferenz muss übers Netz – das kostet Latenz, Bandbreite,
und die Daten verlassen das Gerät. **Edge:** das Modell läuft *am* Gerät – sofort, offline,
privat. Für viele reale Aufgaben (Sensor reagiert auf Muster) ist Edge die bessere oder einzige
Option.

## KT39.2 – Die vier Edge-Argumente

| Grund | Erklärung |
|---|---|
| **Latenz** | keine Netz-Rundreise; Antwort in Millisekunden, deterministisch |
| **Datenschutz** | Rohdaten (Mikrofon, Kamera) verlassen das Gerät nie |
| **Verfügbarkeit** | funktioniert offline, ohne Server, ohne Vertrag |
| **Energie/Kosten** | kein Dauer-Funk, kein Rechenzentrum pro Inferenz |

Keyword-Spotting ([KT25](KT25-zweites-modell-keyword.md)), Gestenerkennung, Anomalie-Erkennung
an Maschinen – all das will man lokal, in Echtzeit, ohne Cloud.

## KT39.3 – Warum INT8 so energieeffizient ist

Energie steckt vor allem in **Datenbewegung** und **Multiplikation**:

- Ein INT8-Wert ist **4× kleiner** als float32 → 4× weniger Speicher-Energie je Gewicht.
- Ein INT8-Multiplizierer ist **vielfach kleiner** (und sparsamer) als ein float32-FPU-Pfad.
- Mehr Gewichte passen in schnellen On-Chip-Speicher → weniger teure Zugriffe auf externes RAM.

Grob gilt: Eine INT8-MAC-Operation kostet eine Größenordnung weniger Energie als eine
float32-Operation. Für batteriebetriebene oder passiv gekühlte Geräte ist das entscheidend –
und der Grund, warum die ganze Edge-Welt auf INT8 setzt ([T0.6](T0-einfuehrung-tensorflow.md)).

## KT39.4 – FPGA vs. Mikrocontroller vs. ASIC

| Plattform | Stärke | Schwäche |
|---|---|---|
| **Mikrocontroller** (TFLite-Micro) | billig, einfach, überall | rechnet INT8 seriell in SW, langsam |
| **FPGA** (unser Weg) | echte parallele MAC-HW, flexibel | teurer als MCU, Lernkurve |
| **ASIC/NPU-IP** (Handy) | maximal effizient | nur in Großserie bezahlbar |

Der FPGA ist der Mittelweg: **echte Hardware-Beschleunigung** (DSP-MACs, parallel) ohne die
Kosten eines eigenen Chips. Man kann die NPU verändern, vergrößern, neu laden – ideal zum Lernen
und für kleine Serien. Genau diese Nische besetzt die Mammut-NPU.

## KT39.5 – Die Latenz-Rechnung

Für unser Mini-CNN ([KT19.7](KT19-rechenuebungen-teil2.md)): ~154.560 Takte bei ~35,7 MHz ≈
**4,3 ms** je Inferenz. Zum Vergleich:

```
Cloud-Rundreise (Funk + Server):  50–500 ms, schwankend, braucht Netz
Edge (Mammut-NPU):                 ~4 ms, konstant, offline
```

Für eine Reaktion „Sensor → Entscheidung → Aktor" ist der Unterschied zwischen 4 ms und 200 ms
oft der zwischen „brauchbar" und „unbrauchbar" – etwa bei einer Maschinensteuerung.

## KT39.6 – Die ehrliche Grenze

Edge-KI ist für **kleine, feste** Aufgaben gemacht: ein paar Klassen, kleine Eingaben, klare
Muster. Große Sprachmodelle, Bildgenerierung, offene Erkennung gehören in die Cloud – die passen
weder in den Speicher noch ins Energiebudget eines winzigen FPGA. Die Kunst ist, die Aufgabe so
zuzuschneiden, dass ein kleines INT8-Netz sie löst. Dann ist Edge nicht nur möglich, sondern
überlegen.

> 🦣 **Die Lehre dieses Anhangs.** KI am Rand gewinnt bei Latenz, Datenschutz, Verfügbarkeit und
> Energie – und INT8 ist dafür das richtige Format, weil es Speicher und Multiplizierer
> schrumpft. Der FPGA ist der Mittelweg zwischen langsamem Mikrocontroller und teurem ASIC:
> echte, flexible, selbstgebaute Beschleunigung für kleine, feste Aufgaben.
