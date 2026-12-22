# KT34 – Wie ein FPGA funktioniert

[T3.5](T3-prozessor-architektur.md) nennt LUT4, DFF, BSRAM und DSP. Dieser Anhang erklärt
gründlicher, *was* ein FPGA ist und *wie* aus Verilog echte, konfigurierbare Logik wird – das
Fundament, auf dem die ganze Hardware dieses Bandes steht.

## KT34.1 – Die Grundidee: programmierbare Verdrahtung

Ein normaler Chip (ASIC) hat feste Gatter, einmal verdrahtet beim Fertigen. Ein **FPGA**
(Field-Programmable Gate Array) hat stattdessen ein Meer aus **konfigurierbaren** Bausteinen und
**programmierbaren Verbindungen**. Ein Bitstream stellt beide ein – damit „wird" der FPGA jede
beliebige Digitalschaltung, immer wieder neu.

## KT34.2 – Die LUT: ein Universal-Gatter

Das Herz ist die **Look-Up-Table (LUT)**. Eine LUT4 hat 4 Eingänge und speichert eine
16-Einträge-Wahrheitstabelle – sie kann damit **jede** logische Funktion von 4 Bits sein:

```
Eingänge a b c d  →  Adresse in eine 16-Bit-Tabelle  →  1 Ausgang
Beispiel "a UND b": Tabelle = 1 nur dort, wo a=b=1, sonst 0
Beispiel "a XOR b XOR c": andere 16-Bit-Tabelle
```

Komplexere Funktionen (ein 32-Bit-Addierer, ein Multiplexer) entstehen, indem die Synthese viele
LUTs verkettet. „LUT4-Auslastung 48 %" ([T4.6](T4-npu-hardware.md)) heißt: knapp die Hälfte der
~20.700 LUTs des GW2AR ist belegt.

## KT34.3 – Flipflops: der Takt macht Zustand

Eine LUT allein ist zustandslos (kombinatorisch). Für Register, Zähler, Zustandsmaschinen
braucht es **Flipflops (DFF)** – 1-Bit-Speicher, die bei jeder Taktflanke ihren Eingang
übernehmen. Ein Verilog `reg [31:0] acc;` in einem `always @(posedge clk)` wird zu 32 DFFs.
LUT + DFF zusammen in einer „Logikzelle" sind der universelle Baustein: beliebige Logik, bei
Bedarf getaktet gespeichert.

## KT34.4 – Spezialblöcke: BSRAM und DSP

Manches wäre aus LUTs zu teuer, darum gibt es fest verdrahtete Blöcke:

- **BSRAM** – kleine schnelle Speicher (unser BRAM, Caches, die NPU-Scratchpads). Ein
  Verilog-Array wie `reg [31:0] amem[0:63]` wird zu BSRAM, nicht zu Hunderten DFFs.
- **DSP** – schnelle Multiplizierer/Addierer (tragen das NPU-MAC,
  [KT6](KT6-dsp-bloecke-gw2ar.md)). `a*b` wird zu einem DSP, nicht zu einem LUT-Berg.

Die Synthese wählt automatisch die passende Ressource – das nennt man **Inferenz** (nicht zu
verwechseln mit ML-Inferenz!).

## KT34.5 – Das Routing: programmierbare Drähte

Zwischen allen Blöcken liegt ein Netz aus Leitungen mit **programmierbaren Schaltpunkten**. Das
Place&Route-Werkzeug ([T3.5](T3-prozessor-architektur.md)) entscheidet, *welche* Blöcke benutzt
werden (Place) und *wie* sie verdrahtet werden (Route). Routing ist oft der eigentliche Engpass:
Wenn der Chip voll ist (LUT4 93 % bei NPU+Forwarding, [T4.6](T4-npu-hardware.md)), findet das
Routing keinen Weg mehr – die Platzierung scheitert.

## KT34.6 – Wie der Takt die Geschwindigkeit bestimmt

Zwischen zwei Taktflanken muss ein Signal von einem DFF durch alle LUTs bis zum nächsten DFF
reisen. Der **längste solche Pfad** (kritischer Pfad) bestimmt den maximalen Takt:

```
Fmax = 1 / (Verzögerung des kritischen Pfads)
Beispiel: kritischer Pfad 28 ns → Fmax ≈ 35,7 MHz  (unser Monitor-Board)
```

Mehr LUTs in Reihe = längerer Pfad = niedrigerer Fmax. Darum senkt **Pipelining** (DFFs
einfügen, den Pfad zerschneiden) den kritischen Pfad – auf Kosten einer zusätzlichen
Takt-Latenz. Genau der Tausch aus Band 3 (Forwarding: weniger Takte, aber niedrigerer Fmax).

## KT34.7 – Vom Verilog zum konfigurierten Chip

```mermaid
flowchart LR
  V["Verilog"] -->|yosys: Synthese| N["Netzliste<br/>LUT/DFF/BSRAM/DSP"]
  N -->|nextpnr: Place & Route| P["platzierte, verdrahtete Zellen<br/>+ Timing (Fmax)"]
  P -->|gowin_pack| B["Bitstream .fs"]
  B -->|openFPGALoader| F["FPGA konfiguriert → läuft"]
```

Der Bitstream ist am Ende nichts als eine riesige Sammlung von Konfigurationsbits: *was* steht in
jeder LUT-Tabelle, *welche* DFFs sind aktiv, *welche* Schaltpunkte im Routing sind zu. Lädt man
ihn, „wird" der FPGA unsere Schaltung. Beim nächsten Bitstream wird er etwas anderes.

## KT34.8 – Warum ein FPGA für dieses Projekt?

Einen RISC-V-Kern mit NPU als ASIC zu fertigen kostet Hunderttausende und Monate. Auf einem
FPGA (ein ~30-€-Board) lädt man eine neue Version in Sekunden. Für Lernen, Experimentieren und
kleine Serien ist das ideal – man hält echte, selbst gebaute Hardware in der Hand, ohne eine
Chip-Fabrik. Genau das macht dieses Buchprojekt überhaupt möglich.

> 🦣 **Die Lehre dieses Anhangs.** Ein FPGA ist ein Meer aus LUTs (Universal-Gatter), DFFs
> (getakteter Zustand), BSRAM und DSP, verbunden durch programmierbares Routing. Die Toolchain
> bildet Verilog darauf ab, der Bitstream stellt alles ein, und der kritische Pfad bestimmt den
> Takt. Deshalb kann man einen ganzen Linux-Prozessor samt NPU auf einem winzigen Board selbst
> bauen – und ihn beliebig oft neu erfinden.
