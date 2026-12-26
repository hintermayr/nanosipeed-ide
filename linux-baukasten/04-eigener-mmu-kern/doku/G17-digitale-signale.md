# G17 – Digitale Signale in der Praxis: Pegel, Flanken, Metastabilität, Entprellen

Bisher haben wir digitale Logik so behandelt, als gäbe es nur **0** und **1** –
saubere, ideale Bits. In [G3](G3-boolesche-logik.md) rechneten Gatter mit diesen
beiden Werten, in [G4](G4-flipflops-fsm.md) speicherten Flipflops sie. Das ist
die richtige Denkweise, solange ein Signal *innerhalb* des Chips von Register zu
Register läuft.

An den **Rändern** des Chips sieht die Welt anders aus. Dort ist ein Bit keine
mathematische 0, sondern eine **Spannung** auf einem Draht – 0,2 Volt, oder 3,1
Volt, oder, für einen kurzen Moment, irgendetwas dazwischen. Dort kommen Signale
an, die **nichts vom Takt des Chips wissen**: ein Taster, den ein Mensch drückt,
die Empfangsleitung einer seriellen Schnittstelle, ein Sensor an einem Bus.
Dieses Kapitel handelt von genau dieser Grenzschicht – davon, wie aus einer
realen Spannung ein verlässliches Bit wird, und was schiefgeht, wenn man das
ignoriert.

> **Merksatz:** Im Inneren des Chips ist ein Bit eine Zahl. Am Rand des Chips ist
> es eine Spannung mit Laufzeit, Rauschen und Prellen. Robuste Digitaltechnik ist
> die Kunst, das eine zuverlässig in das andere zu verwandeln.

G4 hat die *Spielregeln* (Setup/Hold) und das *Werkzeug* (den Synchronisierer)
schon benannt. G17 holt das jetzt in die Praxis: Es erklärt, **warum** es diese
Regeln gibt, **was** physikalisch passiert, wenn man sie verletzt, und **wie** die
konkreten Bausteine dieses Projekts – UART-Empfänger, I2C-Bus, die Tasten des
Tang Nano – damit umgehen.

## G17.1 Logikpegel sind Spannungen: VIL, VIH, VOL, VOH

Ein digitaler Ausgang treibt keinen „idealen" Wert, sondern eine Spannung gegen
Masse. Ein Eingang misst diese Spannung und muss entscheiden: Ist das eine 0 oder
eine 1? Damit das zwischen verschiedenen Bausteinen klappt, legt jeder
**Logikstandard** vier Schwellen fest. Unser Tang Nano betreibt seine normalen
GPIOs im Standard **LVCMOS33** – CMOS-Logik mit 3,3 V Versorgung (siehe die
Pin-Tabelle in [Kapitel 1b](01b-board-detail.md), Spalte „LVCMOS33").

| Schwelle | Name | Bedeutung | typ. Wert bei 3,3 V |
|----------|------|-----------|---------------------|
| **VOH** | Output High | Mindest­spannung, die ein **Ausgang** für eine 1 liefert | ≥ 2,4 V |
| **VOL** | Output Low | Höchst­spannung, die ein **Ausgang** für eine 0 liefert | ≤ 0,4 V |
| **VIH** | Input High | ab dieser Spannung erkennt ein **Eingang** sicher eine 1 | ≥ 2,0 V |
| **VIL** | Input Low | bis zu dieser Spannung erkennt ein **Eingang** sicher eine 0 | ≤ 0,8 V |

Zwei Dinge fallen auf. Erstens sind **Ausgang und Eingang unterschiedlich**: Der
Ausgang muss „deutlicher" sprechen (hoch über 2,4 V, tief unter 0,4 V), als der
Eingang zum Verstehen braucht (ab 2,0 V bzw. bis 0,8 V). Zweitens klafft zwischen
0,8 V und 2,0 V eine **verbotene Zone** – misst der Eingang dort, ist das Ergebnis
undefiniert.

📐 **Diagramm – die Spannungszonen eines 3,3-V-Eingangs:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 560 220" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="20" y="20" fill="#10233f">Spannungszonen eines 3,3-V-Eingangs (LVCMOS33)</text>
  <line x1="120" y1="30" x2="120" y2="200" stroke="#1a3a6b" stroke-width="1.5"/>
  <rect x="120" y="30" width="180" height="67" fill="#2e7d32" opacity="0.15"/>
  <rect x="120" y="97" width="180" height="62" fill="#b23b3b" opacity="0.18"/>
  <rect x="120" y="159" width="180" height="41" fill="#2e7d32" opacity="0.15"/>
  <line x1="120" y1="76" x2="300" y2="76" stroke="#3a5a8c" stroke-width="1.2" stroke-dasharray="5 3"/>
  <line x1="120" y1="97" x2="300" y2="97" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="120" y1="159" x2="300" y2="159" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="120" y1="179" x2="300" y2="179" stroke="#3a5a8c" stroke-width="1.2" stroke-dasharray="5 3"/>
  <g fill="#10233f" text-anchor="end" font-size="11">
    <text x="114" y="34">3,3 V</text>
    <text x="114" y="80">2,4 V</text>
    <text x="114" y="101">2,0 V</text>
    <text x="114" y="163">0,8 V</text>
    <text x="114" y="183">0,4 V</text>
    <text x="114" y="203">0,0 V</text>
  </g>
  <text x="210" y="66" text-anchor="middle" fill="#2e7d32">sicher HIGH (1)</text>
  <text x="210" y="132" text-anchor="middle" fill="#b23b3b">VERBOTENE ZONE</text>
  <text x="210" y="184" text-anchor="middle" fill="#2e7d32">sicher LOW (0)</text>
  <g fill="#10233f" font-size="11">
    <text x="310" y="80">VOH &#8211; Ausgang liefert mind. so viel</text>
    <text x="310" y="101">VIH &#8211; ab hier liest Eingang 1</text>
    <text x="310" y="163">VIL &#8211; bis hier liest Eingang 0</text>
    <text x="310" y="183">VOL &#8211; Ausgang bleibt darunter</text>
  </g>
</svg>

## G17.2 Rauschabstand: warum die Lücke Absicht ist

Dass der Ausgang strenger ist als der Eingang, ist kein Zufall, sondern der
eigentliche Trick der Digitaltechnik. Die Differenz heißt **Rauschabstand** (noise
margin) und ist die eingebaute Störfestigkeit:

- **NMH** (High-Seite) = VOH − VIH = 2,4 V − 2,0 V = **0,4 V**
- **NML** (Low-Seite) = VIL − VOL = 0,8 V − 0,4 V = **0,4 V**

Sendet ein Ausgang eine 1 mit mindestens 2,4 V, darf die Leitung unterwegs bis zu
0,4 V an Störspannung einfangen (eingekoppeltes Rauschen, Spannungsabfall), bevor
das Signal unter die 2,0-V-Schwelle des Empfängers rutscht und falsch gelesen
wird. Genau dieser Puffer macht digitale Signale so robust: Ein analoges Signal
würde bei 0,4 V Störung einfach 0,4 V falsch sein; ein digitales wird **gar nicht**
falsch, solange die Störung im Rauschabstand bleibt.

💡 **Hintergrund – warum Digitaltechnik überhaupt funktioniert.** Jedes Mal, wenn
ein Gatter ein Signal weitergibt, „frischt" es die Pegel wieder auf: Eine
leicht verrauschte 2,9-V-Eins am Eingang wird als saubere 3,3-V-Eins am Ausgang
weitergereicht. Die verbotene Zone wird dabei jedes Mal neu „weggedrückt". Deshalb
kann ein Signal durch tausende Gatter laufen, ohne sich zu zersetzen – anders als
ein analoges, das mit jeder Stufe schlechter wird. Der Rauschabstand ist der
Grund, warum man aus unperfekten Transistoren ([G1](G1-transistor-gatter.md))
perfekte Logik bauen kann.

⚠️ **Spannungen mischen.** LVCMOS33 erwartet 3,3-V-Pegel. Hängt man einen
5-V-Baustein direkt an einen 3,3-V-Eingang des FPGA, überschreitet dessen
High-Pegel die erlaubte Eingangsspannung und kann den Pin beschädigen. Umgekehrt
erkennt ein 3,3-V-Ausgang (2,4 V+) ein 5-V-Eingang meist noch als 1 – aber
verlassen sollte man sich darauf nicht. Pegelwandler oder Spannungsteiler gehören
an jede solche Grenze.

## G17.3 Flanken: der Übergang ist das Ereignis

Ein Signal ist nicht nur „0" oder „1", sondern wechselt zwischen beiden. Diesen
Wechsel nennt man **Flanke** (edge):

- **Steigende Flanke** (rising edge): Übergang 0 → 1.
- **Fallende Flanke** (falling edge): Übergang 1 → 0.

In [G4](G4-flipflops-fsm.md) haben wir den fundamentalen Unterschied zwischen
**pegelgesteuert** (das D-Latch reagiert, *solange* ein Pegel anliegt) und
**flankengesteuert** (das D-Flipflop übernimmt `D` nur im *Moment* der steigenden
Taktflanke) kennengelernt. Dieser Unterschied ist für die Praxis entscheidend:
Nahezu alle Signale in unserem SoC werden an der **steigenden Flanke des
27-MHz-Takts** verarbeitet – das ist das synchrone Design aus G4.7.

Flanken treten aber nicht nur beim Takt auf. Sie sind oft selbst das
**Informationsereignis**:

| Signal | relevante Flanke | Bedeutung |
|--------|------------------|-----------|
| UART-RX (Ruhe = high) | **fallende** Flanke | Startbit: ein Byte beginnt ([K11](K11-code-uart.md)) |
| I2C-START | **fallende** Flanke von SDA bei SCL=1 | Transaktionsbeginn ([K7](K7-code-periph.md)) |
| Taster | **fallende** Flanke (bei Pull-up) | Knopf wurde gedrückt |
| Interrupt-Leitung | Flanke oder Pegel | Ereignis meldet sich ([G11](G11-interrupts-konzept.md)) |

💡 **Hintergrund – warum man eine „saubere" Flanke braucht.** Eine ideale Flanke
ist senkrecht: in null Zeit von 0 auf 1. Real steigt die Spannung über eine kurze,
aber endliche Zeit – die **Anstiegszeit** (rise time). Während dieser Zeit
durchquert das Signal die verbotene Zone aus G17.1. Ein Eingang, der genau dann
misst, kann sich „verschlucken". Zwei Dinge helfen: Erstens schnelle, steile
Flanken (kurze Zeit in der Grauzone). Zweitens – und das ist der Hebel, den wir
in der Hand haben – **nicht ständig messen**, sondern zu einem Zeitpunkt, an dem
das Signal längst stabil ist. Genau das tut die Taktflanke: Sie tastet das Signal
einmal pro Periode ab, und der kritische Pfad (G4.6) garantiert, dass bis dahin
alles ausgeschwungen ist.

## G17.4 Metastabilität und der Zwei-Flipflop-Synchronisierer

G4.6 hat es präzise gemacht: Ein Flipflop übernimmt `D` nur verlässlich, wenn `D`
ein kleines Fenster um die Flanke herum stabil ist – die **Setup-** und
**Hold-Zeit**. Innerhalb des synchronen Designs ist das garantiert. Ein
**asynchrones** Eingangssignal weiß davon aber nichts: Ein Taster oder die
UART-Leitung kann exakt in diesem kritischen Fenster umschalten, weil sie den Takt
des Chips nicht kennt.

Passiert das, gerät das Flipflop in **Metastabilität**: Sein Ausgang bleibt für
eine Weile in der verbotenen Zone zwischen 0 und 1 hängen, statt sich sofort zu
entscheiden. Nach kurzer, aber **nicht vorhersagbarer** Zeit kippt er auf einen
gültigen Wert – auf welchen, ist Zufall.

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 470 244" font-family="DejaVu Sans, Arial" font-size="11">
  <line x1="250" y1="24" x2="250" y2="214" stroke="#dbe3f0" stroke-width="1"/>
  <text x="250" y="18" text-anchor="middle" fill="#b23b3b">Setup/Hold verletzt</text>
  <text x="20" y="54" fill="#10233f">D</text>
  <polyline points="60,35 240,35 260,65 420,65" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="150" y="30" fill="#10233f" font-size="10">aendert sich an der Flanke</text>
  <text x="20" y="124" fill="#10233f">clk</text>
  <polyline points="60,135 250,135 250,105 420,105" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="256" y="100" fill="#10233f" font-size="10">steigende Flanke</text>
  <text x="20" y="194" fill="#10233f">Q</text>
  <polyline points="60,205 250,205" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <rect x="250" y="173" width="60" height="34" fill="none" stroke="#b23b3b" stroke-width="1.5" stroke-dasharray="4 3"/>
  <text x="280" y="195" text-anchor="middle" fill="#b23b3b">????</text>
  <polyline points="310,175 420,175" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="20" y="232" fill="#10233f" font-size="10">metastabil: Q schwebt, dann kippt es (0 oder 1? Dauer unbestimmt)</text>
</svg>

⚠️ **Warum das gefährlich ist.** Das Problem ist nicht, dass Q kurz schwebt – das
Problem ist, dass ein metastabiler Wert an **mehrere** Folge-Flipflops gleichzeitig
geht und diese ihn **unterschiedlich** interpretieren können: Das eine liest 0,
das andere 1. Damit zerfällt die Logik in einen widersprüchlichen Zustand, aus dem
sie sich nicht erholt. Eine FSM könnte in einen Zustand springen, den die
Übergangstabelle gar nicht vorsieht.

Die Lösung ist der **Zwei-Flipflop-Synchronisierer**: Man schaltet dem
asynchronen Signal zwei Flipflops hintereinander, bevor es die eigentliche Logik
erreicht. Das erste Flipflop (`ff1`) darf ruhig metastabil werden – aber es hat
eine **volle Taktperiode** Zeit, sich zu beruhigen, bevor das zweite Flipflop
(`ff2`) seinen Wert übernimmt. Erst `ff2` speist die Logik, und dessen Ausgang ist
mit extrem hoher Wahrscheinlichkeit sauber.

📐 **Diagramm – der Zwei-Flipflop-Synchronisierer:**

```mermaid
graph LR
   ASYNC["asynchrones<br/>Signal<br/>(z.B. rx)"] --> FF1
   FF1["FF 1<br/>(darf kurz<br/>metastabil sein)"] -->|ein Takt Beruhigungszeit| FF2
   FF2["FF 2<br/>(sauber)"] --> LOGIK["Logik / FSM<br/>sieht nur FF2"]
   CLK["clk (27 MHz)"] -.Flanke.-> FF1
   CLK -.Flanke.-> FF2
```

🔧 **In unserem Projekt** ist genau das im UART-Empfänger verbaut. In
[K11](K11-code-uart.md) liest die FSM die Empfangsleitung `rx` nie direkt, sondern
über zwei Register `rx1` und `rx2`:

```verilog
reg rx1 = 1'b1, rx2 = 1'b1;   // Synchronisierer
always @(posedge clk) begin
    rx1 <= rx; rx2 <= rx1;    // zwei Flipflops gegen Metastabilität
    ...
end
```

`rx` ist asynchron zum 27-MHz-Takt – würde man es direkt verwenden, könnte das
erste Register zwischen 0 und 1 „zittern". Die FSM arbeitet deshalb
**ausschließlich** mit dem stabilen `rx2`; das Startbit wird an `rx2==0` erkannt,
nicht an `rx`. Dieselben zwei Register tun doppelten Dienst: Sie
synchronisieren *und* filtern, denn ein winziger Störimpuls auf `rx` ist spätestens
nach `rx2` verschwunden.

💡 **Hintergrund – „gelöst" heißt nicht „unmöglich".** Der Synchronisierer macht
Metastabilität nicht unmöglich, nur **unwahrscheinlich genug**. Die Restwahr­
scheinlichkeit, dass auch `ff2` noch schwebt, drückt man mit der Kennzahl **MTBF**
(mittlere Zeit zwischen zwei Fehlern) aus. Jedes zusätzliche Flipflop gibt eine
weitere Taktperiode Beruhigungszeit und multipliziert die MTBF um ein Vielfaches –
aus Sekunden werden so leicht Jahrtausende. Für unsere Pegel und Taktraten reichen
zwei Flipflops mit riesigem Sicherheitsabstand; bei sehr hohen Frequenzen nimmt
man drei.

## G17.5 Takt-Domänen-Übergänge (CDC)

Der Synchronisierer schützt nicht nur gegen *asynchrone Außenwelt*. Genau dasselbe
Problem entsteht chip-intern, wenn ein Signal von **einer Taktdomäne in eine
andere** wechselt – ein **Clock Domain Crossing (CDC)**. Zwei Domänen mit
unterschiedlichen (oder auch nur unabhängigen) Takten sind füreinander genauso
„asynchron" wie ein Taster.

In unserem SoC läuft fast alles an **einem** 27-MHz-Takt (G4.7) – deshalb haben
wir das CDC-Problem bewusst weitgehend vermieden. Der eine reale Sonderfall ist
das **SDRAM** ([Kapitel 13](13-sdram.md)): Es arbeitet mit einer eigenen,
phasenverschobenen Taktdomäne, und der Übergang dorthin muss sauber behandelt
werden.

⚠️ **Die Falle beim CDC: ein Mehr-Bit-Wort.** Ein einzelnes Bit sichert man mit
dem Zwei-Flipflop-Synchronisierer. Bei einem **mehrere Bit breiten** Wort reicht
das **nicht**: Die Bits kommen über getrennte Leitungen, und wenn mehrere
gleichzeitig wechseln, können sie an der Domänengrenze um einen Takt
auseinanderlaufen. Dann synchronisiert man kurzzeitig einen **Mischwert**, den es
nie gab – aus `0111 → 1000` wird vielleicht für einen Takt `1111` oder `0000`.

| Was wechselt die Domäne? | richtige Technik |
|--------------------------|------------------|
| einzelnes Steuerbit / Flag | Zwei-Flipflop-Synchronisierer |
| mehrere Bit, die zusammengehören | Gray-Code (nur 1 Bit wechselt je Schritt) oder Handshake |
| ganze Datenblöcke | FIFO mit getrennten Lese-/Schreibtakten |

Die saubere Trennung in Domänen ist der Grund, warum wir in diesem Projekt so
wenige CDC-Stellen haben: **ein Takt für fast alles** ist nicht nur bequem (G4.7),
sondern erspart uns die schwierigste Fehlerklasse der Digitaltechnik.

## G17.6 Tasterentprellen: wenn ein Druck viele Drücke ist

Ein Taster sieht im Schaltplan aus wie ein idealer Schalter: offen oder
geschlossen. Mechanisch ist er das nicht. Wenn die Kontakte zusammenschlagen,
**prellen** sie – sie springen für einige Millisekunden mehrfach auf und zu, bis
sie zur Ruhe kommen. Für das Auge ist das ein einziger sauberer Druck; für einen
mit 27 MHz laufenden Eingang sind das **Dutzende** schnell aufeinanderfolgende
Flanken.

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 470 130" font-family="DejaVu Sans, Arial" font-size="11">
  <text x="20" y="22" fill="#10233f">Ein Tastendruck &#8211; mechanisches Prellen</text>
  <text x="20" y="58" fill="#10233f">Taster</text>
  <polyline points="60,80 180,80 180,45 210,45 210,80 235,80 235,45 255,45 255,80 280,80 280,45 420,45" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="180" y1="100" x2="280" y2="100" stroke="#b23b3b" stroke-width="1.2"/>
  <text x="230" y="118" text-anchor="middle" fill="#b23b3b">prellt ~1..10 ms</text>
  <text x="350" y="38" text-anchor="middle" fill="#2e7d32">ab hier stabil gedrueckt</text>
</svg>

Der Tang Nano hat **zwei Tasten** (Reset und User-Button, siehe
[Kapitel 1b](01b-board-detail.md)). In diesem Projekt setzen wir für den Reset
bewusst einen **internen Power-On-Reset** ein und sind so dem Prellen für den
kritischsten Fall aus dem Weg gegangen. Will man einen Taster aber als Eingang
nutzen, muss man **entprellen** (debounce).

Das Prinzip ist immer dasselbe: Man akzeptiert einen Pegelwechsel erst, wenn das
Signal **lange genug stabil** war. Die typische Zählerlösung:

1. Den Tastereingang zuerst durch einen Zwei-Flipflop-Synchronisierer schicken
   (G17.4) – er ist asynchron.
2. Einen Zähler laufen lassen, der bei jeder Änderung des synchronisierten Pegels
   **neu startet**.
3. Bleibt der Pegel für ein festes **Zeitfenster** (z. B. 10 ms ≈ 270 000 Takte
   bei 27 MHz) unverändert, gilt er als **stabil** und wird erst dann als neuer
   Tasterzustand übernommen.

📐 **Diagramm – Timing eines entprellten Tastereingangs:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 470 190" font-family="DejaVu Sans, Arial" font-size="11">
  <text x="20" y="20" fill="#10233f">Entprellen: Ausgang schaltet erst nach stabilem Zeitfenster</text>
  <text x="20" y="54" fill="#10233f">roh</text>
  <text x="20" y="67" fill="#10233f" font-size="10">(sync)</text>
  <polyline points="60,65 140,65 140,35 158,35 158,65 176,65 176,35 320,35 320,65 338,65 338,35 356,35 356,65 420,65" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="150" y="96" text-anchor="middle" fill="#b23b3b" font-size="10">prellt</text>
  <text x="248" y="30" text-anchor="middle" fill="#2e7d32" font-size="10">stabil gedrueckt</text>
  <text x="347" y="96" text-anchor="middle" fill="#b23b3b" font-size="10">prellt</text>
  <text x="20" y="139" fill="#10233f">entprellt</text>
  <g stroke="#dbe3f0" stroke-width="1">
    <line x1="210" y1="110" x2="210" y2="162"/>
    <line x1="390" y1="110" x2="390" y2="162"/>
  </g>
  <polyline points="60,150 210,150 210,120 390,120 390,150 420,150" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="235" y="182" text-anchor="middle" fill="#10233f" font-size="10">Zaehler reset bei jeder Flanke &#183; laeuft er voll, schaltet der Ausgang</text>
</svg>

Der entprellte Ausgang macht pro echtem Tastendruck **genau eine** saubere Flanke
– egal wie wild die Kontakte geprellt haben. Erst dieses Signal ist würdig, eine
FSM oder einen Interrupt auszulösen.

💡 **Hardware statt Software.** Entprellen geht auch rein mechanisch/analog (ein
RC-Glied plus Schmitt-Trigger-Eingang glättet das Prellen). In einem FPGA ist die
Zähler-Variante aber natürlicher: Sie kostet ein Register und einen Komparator,
ist exakt einstellbar und braucht kein zusätzliches Bauteil. Es ist dasselbe
„erst stabil, dann glauben"-Prinzip wie die Mitten-Abtastung des UART in
[K11](K11-code-uart.md), nur über ein viel längeres Zeitfenster.

## G17.7 Glitches in kombinatorischer Logik

Metastabilität und Prellen kommen von **außen**. Es gibt aber auch eine hausge­
machte Quelle kurzer Falschwerte: den **Glitch** (auch *Hazard*) in rein
kombinatorischer Logik. [G3](G3-boolesche-logik.md), Abschnitt G3.9, hat ihn im
Detail gezeigt; hier der Zusammenhang mit den Flanken dieses Kapitels.

Ein Glitch entsteht, weil die Signale durch unterschiedlich lange Gatter- und
Leitungspfade laufen. Ändern sich zwei Eingänge „gleichzeitig", kommt die Änderung
über den kurzen Pfad früher an als über den langen – und für diese winzige
Zeitspanne berechnet die Logik einen **falschen Zwischenwert**, bevor sie sich auf
das richtige Ergebnis beruhigt.

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 470 140" font-family="DejaVu Sans, Arial" font-size="11">
  <line x1="40" y1="45" x2="90" y2="45" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="40" y1="85" x2="90" y2="85" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="34" y="49" text-anchor="end" fill="#10233f">A</text>
  <text x="34" y="89" text-anchor="end" fill="#10233f">B</text>
  <rect x="90" y="35" width="90" height="60" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="135" y="69" text-anchor="middle" fill="#10233f">Logik</text>
  <line x1="180" y1="65" x2="230" y2="65" stroke="#3a5a8c" stroke-width="1.8"/>
  <path d="M230,61 L241,65 L230,69 Z" fill="#3a5a8c"/>
  <text x="250" y="69" fill="#10233f">Y</text>
  <text x="355" y="42" text-anchor="middle" fill="#10233f" font-size="10">erwartet: konstant 1</text>
  <polyline points="270,55 330,55 330,85 350,85 350,55 440,55" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="340" y="108" text-anchor="middle" fill="#b23b3b" font-size="10">kurzer Einbruch = GLITCH</text>
  <text x="340" y="122" text-anchor="middle" fill="#10233f" font-size="10">Pfade verschieden lang</text>
</svg>

Die gute Nachricht steht schon in G3.9: Im **synchronen Design sind Glitches
meist harmlos**. Der Ausgang der kombinatorischen Logik wird erst an der nächsten
Taktflanke in ein Register übernommen – und bis dahin (dafür ist der kritische
Pfad da, G4.6) hat sich alles beruhigt. Das Register sieht nur den stabilen
Endwert, nie das Zucken dazwischen.

⚠️ **Wann ein Glitch doch beißt.** Gefährlich wird er nur, wenn ein
kombinatorisches Signal **nicht** von einer Taktflanke „eingefangen" wird, sondern
direkt etwas Taktendes oder Asynchrones steuert: Führt man z. B. einen
kombinatorischen Ausdruck als Takt oder als asynchrones Reset eines Flipflops,
löst jeder Glitch eine echte, ungewollte Flanke aus. Deshalb die eiserne Regel des
synchronen Designs: **Takte und asynchrone Resets kommen aus einer sauberen
Quelle, nie aus kombinatorischer Logik.** Mealy-Ausgänge (G4.10), die glitchen
können, führt man vor einem kritischen Verbraucher über ein Register.

## G17.8 Pull-up, Pull-down und Open-Drain

Ein letztes praktisches Thema an der Chip-Grenze: Was liegt eigentlich an einem
Eingang an, wenn ihn **niemand** treibt? Die Antwort: ein **undefinierter**,
schwebender Pegel (floating). Die Leitung wirkt wie eine kleine Antenne, fängt
Rauschen ein und pendelt durch die verbotene Zone aus G17.1 – der Eingang liest
mal 0, mal 1. Das muss man verhindern.

Dafür gibt es **Widerstände**, die eine undefinierte Leitung sanft auf einen
definierten Ruhepegel ziehen:

- **Pull-up:** ein Widerstand nach 3,3 V. Treibt niemand aktiv, liegt die Leitung
  auf **1**. Ein Schalter gegen Masse zieht sie bei Betätigung auf 0.
- **Pull-down:** ein Widerstand nach Masse. Ruhezustand **0**; ein Schalter gegen
  3,3 V zieht auf 1.

Diese Widerstände sind so hochohmig, dass ein *aktiver* Treiber sie mühelos
„überstimmt" – sie wirken nur, wenn sonst niemand treibt. Das FPGA des Tang Nano
hat solche Widerstände **eingebaut und zuschaltbar**: In der Pin-Tabelle in
[Kapitel 1b](01b-board-detail.md) tragen `uart_rx_pin` (Pin 70) und die
PS/2-Leitungen den Vermerk **„(Pullup)"** – ihr Ruhepegel ist high, genau wie es
UART (Ruhe = 1) und PS/2 erwarten.

📐 **Diagramm – Pull-up gegen schwebenden Eingang:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 440 240" font-family="DejaVu Sans, Arial" font-size="11">
  <line x1="120" y1="20" x2="220" y2="20" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="170" y="15" text-anchor="middle" fill="#10233f">3,3 V</text>
  <line x1="170" y1="20" x2="170" y2="45" stroke="#3a5a8c" stroke-width="1.8"/>
  <polyline points="170,45 160,52 180,59 160,66 180,73 160,80 170,87" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="195" y="70" fill="#10233f">Pull-up (hochohmig)</text>
  <line x1="170" y1="87" x2="170" y2="130" stroke="#3a5a8c" stroke-width="1.8"/>
  <circle cx="170" cy="110" r="3" fill="#1a3a6b"/>
  <line x1="170" y1="110" x2="300" y2="110" stroke="#3a5a8c" stroke-width="1.8"/>
  <path d="M300,106 L311,110 L300,114 Z" fill="#3a5a8c"/>
  <text x="315" y="114" fill="#10233f">zum Eingang</text>
  <text x="315" y="128" fill="#2e7d32" font-size="10">Ruhe: wird auf 1 gehalten</text>
  <text x="178" y="148" fill="#10233f" font-size="10">Taster / Open-Drain</text>
  <line x1="170" y1="130" x2="170" y2="160" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="170" y1="160" x2="192" y2="147" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="170" y1="175" x2="170" y2="195" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="200" y="179" fill="#b23b3b" font-size="10">zieht bei Betaetigung auf 0</text>
  <line x1="150" y1="195" x2="190" y2="195" stroke="#1a3a6b" stroke-width="1.5"/>
  <line x1="157" y1="201" x2="183" y2="201" stroke="#1a3a6b" stroke-width="1.5"/>
  <line x1="164" y1="207" x2="176" y2="207" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="170" y="225" text-anchor="middle" fill="#10233f">Masse</text>
</svg>

### Open-Drain: viele dürfen auf eine Leitung

Daraus folgt ein mächtiges Verdrahtungsprinzip. Ein normaler Ausgang treibt
**aktiv** sowohl 1 als auch 0 (push-pull). Treiben zwei solche Ausgänge dieselbe
Leitung gegensätzlich – einer 1, einer 0 –, gibt es einen **Kurzschluss**. Deshalb
darf an einem Push-Pull-Netz immer nur **einer** sprechen.

Bei **Open-Drain** (bzw. Open-Collector) kann ein Ausgang nur eines: die Leitung
**aktiv auf 0 ziehen** oder sie **loslassen** (hochohmig, Tristate). Eine 1 treibt
niemand aktiv – dafür sorgt ein gemeinsamer **Pull-up**. Jetzt dürfen **beliebig
viele** Teilnehmer dieselbe Leitung teilen: Solange alle loslassen, hält der
Pull-up sie auf 1; zieht auch nur einer auf 0, wird sie 0. Das ist eine
verdrahtete UND-Verknüpfung (*wired-AND*) und kann keinen Kurzschluss erzeugen.

🔧 **In unserem Projekt** nutzt der **I2C-Bus** genau das. I2C hat nur zwei
Leitungen – SCL (Takt) und SDA (Daten) –, die sich Master und mehrere Slaves
teilen; beide sind Open-Drain (siehe [G14](G14-serielle-busse.md) und den
Code-Durchgang [K7](K7-code-periph.md)). Unser `i2c_master.v` treibt SDA deshalb
nie aktiv auf 1, sondern zieht nur auf 0 oder gibt frei:

```verilog
reg sda_oe = 1'b0;                  // 1 => SDA aktiv auf 0 ziehen
assign sda = sda_oe ? 1'b0 : 1'bz;  // sonst hochohmig (Tristate)
```

`1'bz` ist der hochohmige Zustand: Der Treiber ist „weg", und der externe Pull-up
übernimmt. Genau so verlangt es Open-Drain. Dasselbe Signalmuster liegt dem
**START** von I2C zugrunde (G17.3): SDA fällt bei hohem SCL von 1 auf 0 – eine
fallende Flanke, erzeugt dadurch, dass der Master SDA aktiv *herunterzieht*, statt
es loszulassen.

💡 **Open-Drain und Flanken.** Ein Open-Drain-Netz hat eine Eigenheit: Die **fallende**
Flanke (jemand zieht auf 0) ist schön steil, denn ein Transistor zieht kräftig.
Die **steigende** Flanke (alle lassen los) ist langsamer, weil nur der hochohmige
Pull-up die Leitung hochzieht – er muss die Leitungskapazität erst „aufladen". Das
ist der Grund, warum I2C-Busse eine Obergrenze für ihre Taktrate haben: Bei zu
großer Buskapazität schafft die steigende Flanke es nicht rechtzeitig über VIH.

## G17.9 Zusammenfassung

- Am Rand des Chips ist ein Bit eine **Spannung**, kein idealer Wert. Vier
  Schwellen regeln die Umwandlung: **VOH/VOL** (was ein Ausgang liefert),
  **VIH/VIL** (was ein Eingang als 1/0 erkennt). Unser Tang Nano arbeitet in
  **LVCMOS33** (3,3 V).
- Zwischen VIL und VIH liegt eine **verbotene Zone**. Der **Rauschabstand**
  (VOH−VIH und VIL−VOL) ist der eingebaute Störpuffer – der Grund, warum digitale
  Signale robust sind und durch viele Gatter laufen können.
- **Flanken** (steigend/fallend) sind oft selbst das Ereignis: UART-Startbit und
  I2C-START sind fallende Flanken. **Flankengesteuert vs. pegelgesteuert** wurde in
  [G4](G4-flipflops-fsm.md) geklärt; eine „saubere" Flanke zählt, weil man zum
  stabilen Zeitpunkt abtastet.
- Ein **asynchrones** Signal kann Setup/Hold (G4.6) verletzen und ein Flipflop in
  **Metastabilität** treiben – ein schwebender, unentschiedener Ausgang. Der
  **Zwei-Flipflop-Synchronisierer** gibt ihm eine Taktperiode Beruhigungszeit; so
  macht es unser UART-Empfänger mit `rx1`/`rx2` ([K11](K11-code-uart.md)).
- **Takt-Domänen-Übergänge (CDC)** sind dasselbe Problem chip-intern.
  Mehr-Bit-Worte brauchen Gray-Code, Handshake oder FIFO. Unser „ein Takt für
  fast alles" (G4.7) vermeidet das weitgehend; Sonderfall ist das SDRAM.
- Mechanische **Taster prellen**: ein Druck erzeugt viele Flanken. **Entprellen**
  akzeptiert einen Pegel erst nach einem stabilen **Zeitfenster** (Zählerlösung).
  Der Tang Nano hat zwei Tasten; wir nutzen für Reset den internen Power-On-Reset.
- **Glitches** in kombinatorischer Logik ([G3](G3-boolesche-logik.md), G3.9) sind
  im synchronen Design meist harmlos – die Taktflanke fängt nur den stabilen
  Endwert ein. Gefährlich nur, wenn ein kombinatorisches Signal direkt Takt oder
  asynchrones Reset steuert.
- **Pull-up/Pull-down** geben einer sonst schwebenden Leitung einen definierten
  Ruhepegel (FPGA-intern zuschaltbar, z. B. am UART-RX-Pin). **Open-Drain** lässt
  einen Ausgang nur auf 0 ziehen oder loslassen; ein gemeinsamer Pull-up macht die
  1. So teilen sich beim **I2C** Master und Slaves zwei Leitungen ohne
  Kurzschluss ([K7](K7-code-periph.md)).

> **Merksatz:** Die Logik im Inneren ist mathematisch perfekt. Alle Mühe dieses
> Kapitels gilt dem schmalen Grenzstreifen, in dem die perfekte Logik auf die
> unperfekte physikalische Welt trifft – und sie durch Pegel, Synchronisierer,
> Entprellen und Pull-ups wieder in perfekte Bits zurückverwandelt.

Damit schließt sich der Kreis zu [G3](G3-boolesche-logik.md) und
[G4](G4-flipflops-fsm.md): Dort bauten wir die ideale Logik und ihr Gedächtnis,
hier haben wir gelernt, sie an der realen Welt zu betreiben, ohne dass sie
zusammenbricht.

---

*Weiter mit dem nächsten Grundlagen-Kapitel.*
