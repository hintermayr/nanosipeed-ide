# V9 – Takterzeugung mit der rPLL (und die SDRAM-Phase)

[Kapitel 13](13-sdram.md) hat am Ende (13.9) kurz erwähnt, dass eine **PLL** aus den
27 MHz des Quarzes zwei Takte macht: den Systemtakt und einen phasenverschobenen
SDRAM-Takt. Hier schauen wir uns das **am echten Code** an – Zeile für Zeile durch die
`rPLL`-Instanz im Board-Top `soc_sdram_board.v`. Wir klären, *warum* ein FPGA-Design
überhaupt eine PLL braucht, *wie* die Gowin-rPLL-Parameter den Takt festlegen, und wir
sezieren zwei reale Fallen, die beim Bau tatsächlich zugeschnappt sind: die
**VCO-Fenster-Falle** (gowin_pack-Abbruch) und die **180°-Phase** für das sichere
Abtasten der SDRAM-Lesedaten.

## V9.1 Warum überhaupt eine PLL?

Das Tang Nano 20K hat genau **einen** externen Takt: einen 27-MHz-Quarz, der am Pin
`clk27` ankommt. Alles andere muss das FPGA intern daraus erzeugen. Für unseren SoC
brauchen wir zwei Dinge, die ein nackter Quarz nicht liefert:

1. **Einen sauberen Systemtakt für die Logik.** Der Quarz selbst ist zwar stabil,
   aber eine PLL „regeneriert" ihn: Sie erzeugt eine neue, flankensaubere Taktschwingung
   mit geringem Jitter – und, wenn gewünscht, mit **vervielfachter oder geteilter
   Frequenz**. Bräuchten wir später 54 MHz oder 108 MHz, käme das aus derselben PLL,
   ohne einen zweiten Quarz.

2. **Einen phasenverschobenen Takt für das SDRAM.** Das eingebettete SDRAM des GW2AR
   muss mit einem Takt betrieben werden, dessen Flanke *zeitlich versetzt* zum
   Systemtakt liegt – sonst tastet der Controller die Lesedaten im falschen Moment ab
   (dazu V9.5). Diese Phasenverschiebung kann **nur** eine PLL liefern; mit einem
   Flipflop-Teiler ließe sie sich nicht sauber definieren.

Die Gowin-FPGAs haben dafür fest verdrahtete **rPLL**-Blöcke (Hard-Macros) – reale
analoge Schaltungen auf dem Die, die man in Verilog als Primitive instanziiert. Genau
das tut der Board-Top.

## V9.2 Das PLL-Grundprinzip in einem Absatz

Eine **PLL** (Phase-Locked Loop, phasengekoppelte Schleife) ist ein Regelkreis, der
einen internen Oszillator so nachführt, dass sein Ausgang in fester Phasen- und
Frequenzbeziehung zum Eingang steht. Drei Bausteine:

- **Phasen-/Frequenzdetektor:** vergleicht die Flanken des Referenztakts (nach einem
  Eingangsteiler) mit den Flanken des rückgekoppelten Takts und erzeugt ein
  Fehlersignal.
- **VCO** (Voltage-Controlled Oscillator): ein spannungsgesteuerter Oszillator, dessen
  Frequenz das Fehlersignal nachregelt. Er schwingt **sehr hoch** (hunderte MHz).
- **Teiler:** im Rückkopplungszweig (FBDIV) und am Ausgang (ODIV). Durch geschickte
  Teilung „sieht" der Detektor eine vervielfachte Frequenz und rastet darauf ein.

📐 **Diagramm – Blockbild der rPLL:**

```
                       ┌────────────┐
   clk27  ──► /IDIV ──►│   Phasen-  │
   (27 MHz)   (÷1)     │  Detektor  │──► Ladungspumpe/Filter ──┐
                   ┌──►│            │                          │
                   │   └────────────┘                         ▼
                   │                                    ┌───────────┐
                   │                                    │    VCO    │  864 MHz
                   │                                    │ (500–1250 │
                   │                                    │   MHz!)   │
                   │                                    └─────┬─────┘
                   │                                          │
                   │   ┌──────────┐                           │
                   └───┤ /FBDIV   │◄──────────────────────────┤
                       │  (÷1)    │   Rückkopplung             │
                       └──────────┘                           │
                                               ┌──────────────┴───────────┐
                                               ▼                          ▼
                                         /ODIV (÷32)                 Phasenschieber
                                               │                     (PSDA_SEL)
                                               ▼                          ▼
                                      CLKOUT = 27 MHz           CLKOUTP = 27 MHz, 180°
                                      (sysclk, Logik)           (sdramclk → O_sdram_clk)
                                               │
                                               ▼
                                            LOCK ──► Power-On-Reset
```

Entscheidend: Der **VCO läuft intern viel schneller** als die Ausgänge (hier 864 MHz),
und der **Ausgangsteiler ODIV** bringt ihn auf die Zielfrequenz herunter. Genau an
diesem internen VCO hängt die erste reale Falle.

## V9.3 Die rPLL-Instanz im echten Code

So steht die PLL im Board-Top `soc_sdram_board.v` (Milestone M9b.3):

```verilog
    // ---- rPLL: 27 MHz -> 27 MHz (CLKOUT, Logik) + 180°-Phase (CLKOUTP, SDRAM) ----
    // Bewusst 27 MHz: der mehrzyklige Kern erreicht ~38,6 MHz fmax, 27 MHz ist
    // sicher erfüllt. Der phasenverschobene CLKOUTP taktet den SDRAM-Die, damit
    // die Lesedaten in der Mitte des gültigen Fensters abgetastet werden.
    wire sysclk, sdramclk, pll_lock;
    rPLL #(
        .FCLKIN("27"),
        .IDIV_SEL(0),       // /1
        .FBDIV_SEL(0),      // x1  -> CLKOUT = 27 MHz
        .ODIV_SEL(32),      // VCO = 27*32 = 864 MHz (gültig: 500-1250 MHz)
        .PSDA_SEL("1000"),  // CLKOUTP um 180° verschoben (SDRAM-Abtasttakt)
        .DYN_SDIV_SEL(2),
        .DEVICE("GW1N-9C")
    ) pll (
        .CLKIN(clk27), .CLKFB(1'b0),
        .RESET(1'b0), .RESET_P(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .DUTYDA(4'd0), .PSDA(4'd0), .FDLY(4'd0),
        .CLKOUT(sysclk), .CLKOUTP(sdramclk),
        .CLKOUTD(), .CLKOUTD3(), .LOCK(pll_lock));

    assign O_sdram_clk = sdramclk;
```

Lesen wir die Ports und Parameter der Reihe nach:

- **`FCLKIN("27")`** – die Eingangsfrequenz in MHz, als *String*. Das ist nur
  Information für die Tools (Timing-Rechnung), kein Teiler. Die physische Quelle ist
  `CLKIN(clk27)`, der Quarzpin.
- **`IDIV_SEL(0)`** – der **Eingangsteiler** teilt durch `IDIV_SEL + 1`, hier also `/1`.
  Der Referenztakt am Detektor bleibt 27 MHz.
- **`FBDIV_SEL(0)`** – der **Rückkopplungsteiler** teilt durch `FBDIV_SEL + 1`, hier
  `/1`, also Vervielfachung **×1**. Damit ist `CLKOUT = FCLKIN × (FBDIV+1) / (IDIV+1)
  = 27 × 1 / 1 = 27 MHz`.
- **`ODIV_SEL(32)`** – der **Ausgangsteiler** und zugleich der VCO-Faktor. Er bestimmt
  **nicht** die Ausgangsfrequenz (die steht schon über FBDIV/IDIV fest), sondern **wie
  hoch der VCO intern schwingt**: `VCO = CLKOUT × ODIV = 27 × 32 = 864 MHz`. Hier wohnt
  die VCO-Falle (V9.4).
- **`PSDA_SEL("1000")`** – die statische **Phasenverschiebung** für den Ausgang
  `CLKOUTP`. Der Code von `"1000"` entspricht **180°** (dazu V9.5).
- **`CLKOUT(sysclk)`** – der Logik-Systemtakt. Er treibt die gesamte CPU, den
  SDRAM-Controller, UART, CLINT, PLIC – kurz: alles im `soc_linux_top32`.
- **`CLKOUTP(sdramclk)`** – der phasenverschobene Takt. Er geht über
  `assign O_sdram_clk = sdramclk;` direkt an den **Taktpin des SDRAM-Die**.
- **`LOCK(pll_lock)`** – das **Einrast-Signal**. Erst wenn es high ist, ist der Takt
  stabil; vorher darf nichts rechnen. Darum hängt der Power-On-Reset daran (V9.6).

> **Hinweis zum `DEVICE("GW1N-9C")`.** Das Tang Nano 20K trägt einen GW2AR-18C. Der
> rPLL-Hard-Macro ist über die Gowin-Familien kompatibel parametriert; das
> `DEVICE`-Attribut wählt das passende Timing-Modell im Primitive und ist hier bewusst
> auf den von der Toolchain erwarteten Wert gesetzt. Am Die validiert wurde die
> Konfiguration trotzdem (V9.7) – der erzeugte Takt stimmt.

> **Hinweis zum veralteten Kommentar.** Der Dateikopf (Zeile 5) spricht noch von
> „27 MHz → 60 MHz Systemtakt". Das ist eine *frühere Absicht*; die ausgelieferten
> Parameter (`FBDIV_SEL(0)`, also ×1) ergeben **27 MHz**, wie der unmittelbar an der
> Instanz stehende Kommentar korrekt sagt. Maßgeblich ist der Code, nicht der alte
> Kopftext – warum 27 statt 60, klärt V9.4.

## V9.4 Die VCO-Falle: ODIV_SEL 16 → 32

Die lehrreichste Zahl im ganzen Block ist `ODIV_SEL(32)`. Warum nicht 16?

Jede PLL hat einen **gültigen VCO-Bereich**. Der VCO ist ein analoger Oszillator; außer­
halb seines Fensters schwingt er nicht zuverlässig oder gar nicht. Für die Gowin-rPLL
liegt dieses Fenster bei **500 – 1250 MHz**. Die Toolchain (konkret `gowin_pack` im
Himbächel-Flow) prüft das und **bricht ab**, wenn die geforderte Kombination den VCO
außerhalb dieses Fensters landen lässt.

Die naheliegende erste Wahl für einen 27-MHz-Ausgang war `ODIV_SEL(16)`:

```
   ODIV_SEL = 16  →  VCO = 27 MHz × 16 = 432 MHz   ❌  (< 500 MHz → ungültig)
                                                        gowin_pack bricht ab
```

432 MHz liegt **knapp unter** der 500-MHz-Untergrenze. Der Bitstream-Packer verweigert
den Dienst – ein harter Fehler, kein Warnhinweis. Die Lösung ist, den VCO-Faktor zu
**verdoppeln**, ohne die Ausgangsfrequenz zu ändern:

```
   ODIV_SEL = 32  →  VCO = 27 MHz × 32 = 864 MHz   ✅  (500–1250 MHz → gültig)
                     CLKOUT bleibt 27 MHz (FBDIV/IDIV unverändert)
```

Der Trick: `ODIV_SEL` bestimmt nur, **wie hoch der VCO schwingt** und wird am Ausgang
wieder herausgeteilt. Verdoppelt man ihn, verdoppelt sich nur die interne
VCO-Frequenz (432 → 864 MHz), die am Pin erscheinende Frequenz bleibt **unverändert
27 MHz**. 864 MHz liegt bequem in der Fenstermitte.

⚠️ **Falle (real, gowin_pack-Abbruch).** Das ist eine klassische „Zahl liegt knapp
außerhalb"-Falle: Die Logik ist korrekt, der Ausgangstakt wäre richtig – aber der
*interne* VCO fällt unter die Fenstergrenze, und der Build scheitert erst spät beim
Packen, nicht schon bei der Synthese. Merkregel: **Erst den VCO rechnen
(`Ausgang × ODIV`), dann prüfen, ob er ins 500–1250-MHz-Fenster passt** – und notfalls
ODIV so wählen, dass er es tut, denn der Ausgangsteiler kostet nichts außer einer
höheren internen VCO-Frequenz.

## V9.5 Die 180°-Phase: warum der SDRAM-Takt versetzt sein muss

Jetzt zum zweiten Ausgang, `CLKOUTP`, und seinem Parameter `PSDA_SEL("1000")` = 180°.

Das Problem ist ein **Timing-Rennen auf dem Rückweg**. Der Controller (im SoC) läuft
auf `sysclk` (`CLKOUT`). Das SDRAM-Die läuft auf `O_sdram_clk` (`CLKOUTP`). Beim Lesen:

1. Der Controller legt mit der `sysclk`-Flanke die Spaltenadresse / das READ-Kommando an.
2. Das SDRAM treibt `CL` Takte später die Lesedaten auf die `IO_sdram_dq`-Leitungen.
3. Der Controller muss diese Daten mit einer `sysclk`-Flanke **abtasten (sampeln)**.

Würden SDRAM und Controller mit **derselben Taktflanke** arbeiten, fiele das Abtasten
genau mit dem Moment zusammen, in dem das SDRAM seine Daten gerade **umschaltet** – die
Leitungen sind dann instabil (Setup-/Hold-Verletzung), man liest Müll. Der Ausweg:
Man taktet das SDRAM mit einem **um 180° versetzten** Takt. Dann liegt seine
Daten-Umschaltflanke genau **zwischen** zwei Abtastflanken des Controllers – die Daten
werden in der **Mitte ihres gültigen Fensters** abgegriffen, wo sie am stabilsten sind.

📐 **Diagramm – Takt-/Phasendiagramm beim SDRAM-Abgriff (180°-Versatz):**

```
            │◄── ein sysclk-Takt (≈37 ns bei 27 MHz) ──►│

   sysclk     ┌──────────┐          ┌──────────┐          ┌────────
   (CLKOUT)  ─┘          └──────────┘          └──────────┘
              ▲                      ▲                      ▲
              │ Controller tastet    │ ...und hier          │
              │ hier ab (Flanke)     │                      │

   O_sdram_clk           ┌──────────┐          ┌──────────┐
   (CLKOUTP, 180°)  ─────┘          └──────────┘          └───────
                         ▲                      ▲
                         │ SDRAM schaltet Daten │ um (Flanke)

   IO_sdram_dq   ════╳═════⟨  gültige Daten  ⟩═══╳═════⟨  Daten  ⟩
                     │     └──────┬───────┘
                     │            │
                 Umschalten   stabiles Fenster — und GENAU in dessen
                              Mitte liegt die sysclk-Abtastflanke ↑↑
```

Man sieht: Die steigende `sysclk`-Flanke (Abtasten) fällt in die **Mitte** des stabilen
Datenfensters, weil `O_sdram_clk` um einen halben Takt (180°) versetzt ist. Das ist der
ganze Zweck von `CLKOUTP` und `PSDA_SEL("1000")`.

**`CLKOUT` vs. `CLKOUTP` – die Rollenverteilung:**

| Ausgang | Phase | treibt | Signalname | Zweck |
|---------|-------|--------|------------|-------|
| `CLKOUT` | 0° | gesamte SoC-Logik | `sysclk` | CPU, Controller, Peripherie rechnen hier |
| `CLKOUTP` | 180° | SDRAM-Die-Takt | `sdramclk` → `O_sdram_clk` | stabiles Abtasten der Lesedaten |

Beide Takte haben **dieselbe Frequenz** (27 MHz) und sind phasenstarr gekoppelt – sie
kommen aus derselben PLL, driften also nie auseinander. Nur ihre **Phase** unterscheidet
sich um einen halben Takt. Genau diese starre Kopplung macht die PLL-Lösung sauber:
Zwei unabhängige Oszillatoren würden gegeneinander laufen.

## V9.6 Erst LOCK, dann Reset – die PLL muss eingerastet sein

Eine PLL braucht nach dem Einschalten einige Mikrosekunden, bis ihr Regelkreis
**eingerastet** ist (Lock). Vorher ist der Ausgangstakt unbrauchbar – falsche Frequenz,
zappelnde Phase. Deshalb darf die Logik erst **nach** dem Einrasten starten. Der
Board-Top koppelt den Power-On-Reset direkt an `pll_lock`:

```verilog
    // ---- Power-On-Reset (erst wenn die PLL eingerastet ist) ----
    reg [7:0] por = 8'd0;
    reg       resetn = 1'b0;
    always @(posedge sysclk) begin
        if (!pll_lock) begin por <= 8'd0; resetn <= 1'b0; end
        else if (por != 8'hFF) begin por <= por + 8'd1; resetn <= 1'b0; end
        else resetn <= 1'b1;
    end
```

Die Logik Zeile für Zeile:

- Solange `pll_lock == 0`, wird der Zähler `por` auf 0 gehalten und `resetn` bleibt
  **aktiv** (Reset gedrückt, aktiv-low). Nichts rechnet.
- Sobald die PLL einrastet (`pll_lock == 1`), zählt `por` von 0 bis `0xFF` hoch – 255
  weitere Takte als Sicherheitspuffer, in denen der Reset noch gehalten wird.
- Ist `por == 0xFF`, geht `resetn` auf 1 frei: Ab jetzt läuft der SoC mit sauberem,
  stabilem Takt.

Das `pll_lock` wird außerdem auf die Status-LED gelegt, als sichtbares Lebenszeichen:

```verilog
    assign led = ~{5'b0, pll_lock};   // LED0 an, sobald die PLL läuft (aktiv-low)
```

Leuchtet LED0, ist die PLL eingerastet – ein erster, sofort sichtbarer Beweis am echten
Board, dass die Takterzeugung funktioniert.

## V9.7 Warum 27 MHz – und nicht 60 oder mehr?

Technisch könnte die PLL mühelos höhere Takte liefern (einfach `FBDIV_SEL` erhöhen).
Warum bleibt der SoC bei bescheidenen 27 MHz?

⚠️ **Fakt (real, Timing).** Der Begrenzer ist **nicht** die PLL, sondern der **kritische
Pfad im CPU-Kern**. Der mehrzyklige RISC-V-Kern erreicht laut Timing-Analyse nur
**≈38,6 MHz fmax** (siehe [Grundlagen G5](G5-pipelining-timing.md) zur fmax-Herleitung). Ein
mehrzykliger Kern erledigt jede Instruktion in mehreren Takten über eine lange
kombinatorische Kette (Dekoder → ALU → Speicherzugriff → Rückschreiben); diese Kette
ist der kritische Pfad und deckelt den Takt.

Bei 38,6 MFmax wäre 27 MHz mit **komfortabler Reserve** (rund 30 %) sicher erfüllt – 60
MHz dagegen läge **weit über** fmax und würde sporadische, schwer zu findende
Timing-Fehler produzieren. Deshalb die bewusste, konservative Wahl: **27 MHz mit
Reserve** statt Takt-Angeberei. Der an der Instanz stehende Kommentar hält genau das
fest:

```
    // Bewusst 27 MHz: der mehrzyklige Kern erreicht ~38,6 MHz fmax, 27 MHz ist
    // sicher erfüllt. [...] (Höherer Takt später möglich, wenn der kritische Pfad
    // des Kerns gepipelined ist; die rPLL-Teiler dann anpassen.)
```

Der Weg zu mehr Takt führt also nicht über die PLL, sondern über **Pipelining** des
Kerns (den kritischen Pfad in kürzere Stufen zerlegen). Erst *dann* lohnt es sich,
`FBDIV_SEL` hochzudrehen. Die PLL ist bereit – der Kern noch nicht.

## V9.8 Am echten Die bestätigt

Das eingebettete SDRAM lässt sich **nicht simulieren** (es gibt kein Die-Modell in der
Testbench). Taktphase und CAS-Latenz sind damit *genau* die Parameter, die man nur auf
echter Hardware beweisen kann. Der Beweis kam am GW2AR-Silizium:

- Die PLL rastete ein (LED0 leuchtete, `pll_lock = 1`).
- Mit `CL = 2` und der **180°-Phase** (`PSDA_SEL("1000")`) stimmte das Abtasten der
  Lesedaten **auf Anhieb** – kein Nachjustieren der Phase nötig.
- Der SDRAM-Selbsttest schrieb Muster über verschiedene Bänke/Zeilen und las sie
  korrekt zurück; die UART meldete „SDRAM OK".

Das bestätigt die Rechnung der ganzen Kette: 27 MHz Quarz → VCO 864 MHz → 27 MHz
`CLKOUT` für die Logik, 27 MHz `CLKOUTP` mit 180° für das SDRAM – und beide Phasen
passen am realen Baustein zusammen.

## V9.9 Zusammenfassung

- Aus **einem** 27-MHz-Quarz erzeugt die **rPLL** zwei phasenstarr gekoppelte Takte:
  `CLKOUT` (Systemtakt, Logik) und `CLKOUTP` (SDRAM, 180° versetzt).
- Eine PLL besteht aus **Phasendetektor, VCO und Teilern**; die Ausgangsfrequenz legen
  **IDIV/FBDIV** fest (`27 × 1 / 1 = 27 MHz`), der **VCO-Faktor** ist **ODIV**.
- ⚠️ **VCO-Falle:** `ODIV_SEL=16` → VCO 432 MHz → **ungültig** (< 500 MHz),
  gowin_pack bricht ab. `ODIV_SEL=32` → VCO 864 MHz → **gültig**, Ausgang bleibt 27 MHz.
- Die **180°-Phase** (`PSDA_SEL("1000")`) sorgt dafür, dass die `sysclk`-Abtastflanke
  in die **Mitte** des gültigen SDRAM-Datenfensters fällt – stabiles Lesen.
- **`CLKOUT` (0°)** treibt die Logik, **`CLKOUTP` (180°)** das SDRAM-Die; gleiche
  Frequenz, halber Takt Versatz.
- Der **Power-On-Reset** wartet auf `pll_lock` – erst bei eingerasteter PLL läuft der
  SoC an.
- ⚠️ **27 statt 60 MHz:** nicht die PLL, sondern der **mehrzyklige Kern** (~38,6 MHz
  fmax, [G5](G5-pipelining-timing.md)) ist der Begrenzer; 27 MHz lässt bewusst Reserve.
- **Am echten GW2AR-Die validiert:** PLL-Lock, `CL=2` und 180°-Phase stimmten auf
  Anhieb.

---

*Quellen: die `rPLL`-Instanz in [`soc_sdram_board.v`](../soc_sdram_board.v). Siehe auch
[Kapitel 13 – SDRAM](13-sdram.md) (13.9 PLL mit Phasenverschiebung) und
[Vertiefung V3 – SDRAM-Timing im Detail](V3-sdram-timing.md) (CAS-Latenz und
Abtastfenster).*
