# S14 – Die Taktgrenze ausreizen: SDRAM-Wand, Serial→SD-Update und ein L1-Cache

[Kapitel 24](24-tempo-tlb-takt.md) hat den Kern von 27 auf **36 MHz** gebracht und
dabei gezeigt, was alles am Takt hängt (SDRAM-Abtastphase, `INIT_WAIT`, die
`timebase-frequency` im Device Tree). Am Ende lief Linux bei 36 MHz sauber bis zum
Prompt. Sofort stellt sich die naheliegende Frage – und genau sie hat dieses
Kapitel ausgelöst:

> Der Timing-Report sagt, die Logik könnte viel schneller. Wenn der FPGA mehr
> hergibt, **kann man den Prozessor dann nicht einfach höher takten?**

Die kurze Antwort: *ein bisschen* ja (bis 36 MHz), dann steht man vor einer **Wand,
die nicht in der CPU-Logik liegt, sondern im SDRAM**. Dieses Kapitel reizt die
Grenze systematisch aus, erklärt, warum sie dort steht, und baut dann zwei
Werkzeuge, die direkt aus dem Experiment entstanden sind: ein **„Seriell → SD"-
Update** (DTB/Kernel aktualisieren, ohne die Karte umzustecken) und einen **L1-
Cache** (mehr Rechenleistung beim selben Takt). Zum Schluss (S14.6) **umgehen wir
die Wand sogar** – indem CPU und SDRAM getrennte Takte bekommen und eine CDC-Brücke
dazwischen vermittelt; die CPU läuft dann mit **48 MHz** (+33 %), während das SDRAM
bei bewährten 36 bleibt.

## S14.1 Drei Dinge, die „Maximaltakt" heißen

Die Verwirrung in der Eingangsfrage kommt daher, dass drei verschiedene Zahlen
denselben Namen tragen. Man muss sie auseinanderhalten:

| Begriff | Wert hier | Woher er kommt |
|---|---|---|
| **Generische Fabric-Fmax** | ~100–200 MHz | Datenblatt/allgemein – gilt für *irgendein* einfaches Logikdesign, **nicht** für unseres |
| **Fmax *dieses* Designs** | ~62 MHz (gerouteter `soc.clk`) | unser eigener nextpnr-Report für genau diesen SoC |
| **Was real mit SDRAM stabil läuft** | **36 MHz ok, 40,5 MHz kaputt** | am Board gemessen |

Die erste Zahl stammt aus dem GW2AR-Datenblatt und beschreibt, wie schnell ein
*sauberes, kurzes* Logikdesign getaktet werden könnte. Unser SoC ist weder kurz
noch einfach – deshalb zählt nur die **zweite** Zahl: der von nextpnr nach dem
Routing gemeldete `Max frequency for clock 'soc.clk'`. Er liegt für diesen Build
komfortabel über 36 MHz. Die Logik des Kerns hätte also Luft.

Und trotzdem ist bei ~36 MHz Schluss. Der Grund ist die **dritte** Zahl, und sie
steht in keinem statischen Timing-Report.

## S14.2 Das Experiment: 33,75 → 36 → 40,5 MHz

Höher takten heißt an diesem SoC immer **drei Stellen gleichzeitig** ändern (sonst
läuft etwas auseinander, siehe [Kapitel 24](24-tempo-tlb-takt.md#243-problem-3--der-kern-läuft-mit-27-mhz)):

1. die **rPLL-Teiler** im Board-Top (`soc_sdram_sd_board.v`),
2. die **`timebase-frequency`** in der DTB (`eigenkern.dts`) – der `mtime`-Zähler
   tickt mit dem Systemtakt; stimmt die Zahl nicht, läuft die ganze Linux-Uhr
   falsch und Timer-Deadlines eskalieren zum Hänger,
3. im Kopf die **Konsolen-Baudrate** (die UART teilt den Systemtakt durch
   `CON_DIV = 27`), damit man den Boot überhaupt mitlesen kann.

Die rPLL rechnet `CLKOUT = 27 MHz × (FBDIV+1)/(IDIV+1)`, und die VCO
`= CLKOUT × ODIV` muss im Fenster 500–1250 MHz bleiben. Daraus die getesteten
Stufen:

| Takt | IDIV / FBDIV / ODIV | VCO | Konsole = Takt/27 | Ergebnis |
|---|---|---|---|---|
| 27 MHz    | 0 / 0 / 32 | 864 MHz | 1 000 000 Bd | Original, stabil |
| 33,75 MHz | 3 / 4 / 16 | 540 MHz | 1 250 000 Bd | **stabil bis Login** ✅ |
| 36 MHz    | 2 / 3 / 16 | 576 MHz | 1 333 333 Bd | **stabil bis Login** ✅ |
| 40,5 MHz  | 1 / 2 / 16 | 648 MHz | 1 500 000 Bd | **Absturz** ❌ |

> 💡 **Konsolen-Baud-Falle:** `stty` kann krumme Raten wie 1 250 000 oder
> 1 333 333 nicht setzen (`invalid argument`). Zum Mitlesen des Boots bei diesen
> Takten braucht man ein Werkzeug, das beliebige Baudraten beherrscht (z. B.
> `pyserial` oder `picocom`). Und nie *gleichzeitig* über JTAG rekonfigurieren,
> während man an der UART lauscht – der FT2232H überspricht, und man liest Müll.

Bei **33,75 und 36 MHz** bootet Linux vollständig bis zum `nanosipeed login:`-
Prompt und reagiert stabil auf Eingaben. Bei **40,5 MHz** passiert reproduzierbar
das hier:

```text
 Lade BOARD.DTB
 IMAGE       5316444 B   0x80000000
 BOARD.DTB       956 B   0x807F0000
 Pruefsumme  sum=0x4CF65100          ← Kernel noch korrekt geladen!
 Starte Linux (S-Mode)...
[M-TRAP #1] mcause=0x00000002 mepc=0x7FF004D4 mtval=0x00000000
```

`mcause = 2` ist **Illegal Instruction**. Auffällig: Der Boot-Loader hat den
Kernel noch mit *korrekter* Prüfsumme ins SDRAM geladen – der Fehler kommt erst in
dem Moment, in dem die CPU anfängt, aus dem SDRAM **auszuführen**.

### Warum die Wand im SDRAM steht, nicht in der CPU

Der 62-MHz-Report misst *interne* FPGA-Pfade: Flipflop → Logik → Flipflop, alles
auf demselben Die, mit bekannten Laufzeiten. Das externe SDRAM ist ein **analoger**
Pfad: Nach dem Lesekommando braucht das Datum eine feste physikalische Zeit
(Chip-Zugriff + Leiterbahnen + Rücklauf), und es muss in einem **schmalen
Zeitfenster** abgetastet werden – hier über den um 90° phasenverschobenen
SDRAM-Takt der PLL. Je höher der Systemtakt, desto kürzer das Fenster. Ab einem
bestimmten Punkt trifft die Abtastung daneben und **einzelne Bytes kippen**.

Genau das sieht man bei 40,5 MHz: Die *Blocklesung* beim Laden lief noch (Prüfsumme
ok), aber im Dauerbetrieb der Programmausführung kippt irgendwann ein Byte im
Befehlsstrom → eine ungültige Instruktion → `mcause=2`. Dieser Pfad taucht im
`soc.clk`-Report **gar nicht auf**, weil er außerhalb des FPGA liegt. Die
Gatter sind also nicht die Grenze – die **SDRAM-Lesedatenabtastung** ist es.

Wer wirklich über 36 MHz hinaus will, müsste daher **das SDRAM angehen**, nicht den
Kern: die Abtastphase (`PSDA`) systematisch tunen, die CAS-Latenz erhöhen (mehr
Marge, weniger Bandbreite), oder CPU und SDRAM in **getrennte Taktdomänen** legen
(Kern schnell, SDRAM langsam-zuverlässig, dazwischen ein Cache mit CDC-FIFO). Das
ist deutlich mehr Aufwand – und führt direkt zum letzten Abschnitt dieses Kapitels.

## S14.3 Nebeneffekt des Experiments: die SD-Karte will nicht ständig umziehen

Jede Taktänderung zwingt uns, die **`BOARD.DTB` auf der microSD** neu zu schreiben
(neue `timebase-frequency`). Bisher hieß das: Karte raus, in den PC-Leser, Datei
kopieren, zurück ins Board. Beim dritten Mal nervt das – und es ist unnötig, denn
der SoC hat ja einen **SD-Controller** (`sd_mac.v`, [V11](V11-sd-blockread-detail.md)),
der auch **schreiben** kann (CMD24). Also bauen wir einen kleinen Bootloader, der
Dateien **über die serielle Konsole** entgegennimmt und auf die Karte im Board
schreibt.

**Die Idee (`boot_sdwrite.c`):** Statt zu booten, mountet die Firmware FAT32,
empfängt eine Datei über die UART und schreibt sie in die **bereits vorhandene
Cluster-Kette** der Zieldatei zurück (überschreiben an Ort und Stelle). So braucht
es **keine FAT-Allokation** – robust und klein (die Firmware passt in 2,6 KB BRAM).
Das Protokoll ist ein simples Stop-and-Wait:

```text
Host → Board:  0x7E  Name(11, FAT-8.3)  Größe(4 B, little-endian)
Board → Host:  0x06 (ok) | 0x15 (nicht gefunden / zu groß)
   für jeden 512-B-Block:  Host → 512 B,  Board → 0x06 (geschrieben)
Board → Host:  0x04 (EOT, fertig)
```

Das **Stop-and-Wait** (ein ACK pro Block) löst elegant das Flusskontrollproblem:
Während das Board den Block ins SDRAM… nein, auf die **SD** schreibt (langsam),
sendet der Host nicht – es kann also keine UART-Bytes überlaufen.

**Warum das kohärent ist (wichtig!):** Der Writer überschreibt *Datenblöcke*; die
Dateigröße im Verzeichniseintrag wird nur bei Bedarf nachgezogen. Das genügt für
`IMAGE` und `BOARD.DTB`, die ohnehin schon existieren. Ein neuer, *größerer* Kernel
als die bisherige Belegung wird abgelehnt (dann einmalig per Kartenleser größer
anlegen).

Host-seitig genügt ein kleines Python-Werkzeug (`sdput.py`):

```bash
# Writer-Bitstream flüchtig laden, dann Datei(en) schieben:
openFPGALoader -b tangnano20k sdwrite.fs
./sdput.py /dev/ttyUSB1 1000000 BOARD.DTB=linux/eigenkern.dtb
# danach wieder den Linux-Bitstream flashen:
openFPGALoader -b tangnano20k -f sd_linux.fs
```

Seitdem ist der Takt-Testzyklus eine Sache von Sekunden statt Kartengefummel: DTB
bauen → per Seriell schreiben → Linux-Bitstream laden → Boot mitlesen.

## S14.4 Ein L1-Cache: mehr Leistung, aber nicht mehr Takt

Zurück zur Eingangsfrage. Ein Cache klingt nach der Lösung für „der Kern stallt am
SDRAM". Aber man muss ehrlich trennen, **was ein Cache hier leistet und was nicht**:

* **Was er NICHT tut:** die 40,5-MHz-Wand verschieben. Bei einem Cache-*Miss* liest
  der Cache weiterhin aus dem SDRAM – mit dem Systemtakt. Bei 40,5 MHz kippen dann
  dieselben Bytes, nur landen sie jetzt im Cache. Gleicher Illegal-Instruction-
  Fehler. Ein Cache allein hebt die Taktgrenze **nicht** an.
* **Was er sehr wohl tut:** die *effektive* Rechenleistung beim selben Takt
  steigern. Der mehrzyklische Kern stallt bisher bei **jedem** SDRAM-Zugriff –
  jeder Fetch, jeder Load, jeder MMU-Walk (siehe [G9](G9-speicherhierarchie-cache.md)).
  Ein Cache bedient Treffer aus **On-Chip-BRAM** in wenigen Takten statt aus dem
  vielzyklischen SDRAM-Controller. Bei einem fetch-lastigen Linux ist das ein
  realer Gewinn.

### Warum Kohärenz hier *einfach* ist

Caches sind berüchtigt für Kohärenz-Fallen (`fence.i`, DMA-Snooping). In diesem SoC
entfällt das Problem fast vollständig, und zwar aus einem konkreten Grund: **Nur die
CPU schreibt jemals ins SDRAM.** SD- und Ethernet-Controller haben MMIO-Puffer, aus
denen die CPU per Software kopiert – es gibt **kein DMA direkt ins SDRAM**. Daraus
folgt ein denkbar einfaches, beweisbar korrektes Schema:

> **Unified-Cache, write-through, invalidate-on-write.** Lesezugriffe (Befehl *und*
> Daten gemeinsam) werden gecacht. Jeder Store geht sofort ins SDRAM **und**
> entwertet die betroffene Cache-Zeile. Der nächste Zugriff holt sie frisch.

Weil Instruktionen und Daten im **selben** Cache liegen, gibt es auch kein
I/D-Kohärenzproblem bei eingelagertem oder selbstmodifizierendem Code – ein `fence.i`
wird praktisch zum No-op. Und weil kein Fremd-Master ins SDRAM schreibt, kann der
Cache nie stale Daten gegenüber einem DMA halten.

### Das Design

Eingehängt wird der Cache (`l1cache.v`) genau dort, wo bisher die Einzelwort-
SDRAM-FSM saß – zwischen Kern-Bus und `sdram32`-Controller:

* **Direct-mapped, 4 KB** = 256 Zeilen × 4 Wörter (16 B). Daten im BRAM, Tags +
  Valid-Bits in Flipflops.
* nur der **SDRAM-Bereich** (`0x8000_0000+`) wird gecacht; MMIO und das Boot-BRAM
  laufen unverändert am Cache vorbei (MMIO *darf* nie gecacht werden – ein
  Statusregister muss bei jedem Lesen frisch sein).
* **Treffer:** Tag-Vergleich + BRAM-Lesewort, wenige Takte.
* **Miss:** die 4 Zeilenwörter einzeln aus `sdram32` nachladen, Zeile gültig setzen,
  angefragtes Wort liefern. Wichtig dabei: der `sdram32`-Handshake verlangt, dass
  `req` **zwischen** zwei Transaktionen kurz low wird – pro Fill-Wort also ein
  Gap-Takt.
* **Store:** write-through an `sdram32` + Zeile invalidieren.
* die bisherige **Timeout-Absicherung** (erzwinge Abschluss, falls das SDRAM nicht
  antwortet) bleibt erhalten, damit ein hängender Zugriff den Kern nicht festnagelt.

So bleibt der Kern selbst unverändert – er sieht weiterhin sein schlichtes
`mem_valid`/`mem_ready`-Handshake, nur eben meistens viel schneller beantwortet.

### Verifikation – und warum „baut sauber" nicht „funktioniert" heißt

Der Cache-Bitstream baute sauber durch: Setup-`soc.clk`-Fmax **66 MHz** (weit über
36), und die gemeldeten Hold-Verletzungen lagen allesamt am **Co-Prozessor-Scratch-
BRAM** (`u_coproc…scratch`) – ein schon vorher bekannter, tolerierter nextpnr-
Fehlalarm, kein Pfad des neuen Cache-BRAMs. Alles schien gut. Es war es nicht.

**Der erste Flash-Boot trappte** – reproduzierbar an derselben Stelle:

```text
 Pruefsumme  sum=0x8CA531AC          ← FALSCH (korrekt wäre 0x4CF65100)
 Starte Linux (S-Mode)...
[M-TRAP #1] mcause=0x00000002 mepc=0x800001D4 mtval=0x00000000
```

Das sieht aus wie die 40,5-MHz-Wand (`mcause=2`, Illegal Instruction), ist aber
etwas ganz anderes. Der entscheidende Unterschied: **Determinismus**. Bei drei Boots
hintereinander kam *exakt* dieselbe falsche Prüfsumme und *exakt* dieselbe Trap-
Adresse. Analoges SDRAM-Zittern würde von Boot zu Boot *streuen*. Eine Zahl, die sich
nie ändert, ist kein Timing-Problem, sondern ein **Logikfehler**.

**Die Diagnose.** Das Cache-Daten-BRAM ist ein *synchrones* BRAM: Man legt in einem
Takt die Adresse an, das Datenwort steht erst **einen Takt später** am Ausgang
`bram_q`. Der ursprüngliche Treffer-Pfad las `bram_q` aber schon im selben Takt, in
dem er den Tag verglich – also **einen Takt zu früh**. Zurück kam der stale Wert der
*vorherigen* Adresse. Da das erste Wort einer frisch gefüllten Zeile direkt aus dem
SDRAM-Fill (`rcap`) stammt, waren nur **drei von vier** Wörtern je Zeile falsch –
genug, um die Prüfsumme zu verfälschen (`0x8CA531AC` statt `0x4CF65100`, ein
sichtbarer Fingerabdruck der Korruption) und beim Ausführen eine kaputte Instruktion
zu holen.

**Der Fix** ist ein einzelner Wartezustand: Nach dem Tag-Vergleich geht die FSM in
`S_HIT` und liefert `bram_q` erst *dort*, wenn das BRAM-Wort gültig ist:

```verilog
// vorher (falsch): im selben Takt
if (hit) begin rdata <= bram_q; ready <= 1'b1; st <= S_GAP; end
// nachher (richtig): einen Takt warten, bis bram_q gueltig ist
if (hit) begin st <= S_HIT; end
...
S_HIT: begin rdata <= bram_q; ready <= 1'b1; st <= S_GAP; end
```

Danach bootet der gecachte 36-MHz-Bitstream **sauber bis zum Login** – frisch aus
dem SPI-Flash, mitgelesen mit 1 333 333 Bd (Systemtakt/27) über `pyserial`:

```text
 Pruefsumme  sum=0x4CF65100          ← wieder korrekt
 Starte Linux (S-Mode)...
[    0.000000] Linux version 6.6.52 ...
nanosipeed login:
```

Dass Linux durchbootet, beweist zugleich die **Kohärenz**: Jeder eingelagerte
Kernel-Befehl wurde einmal als Datum geschrieben und später als Instruktion geholt –
ein stiller write-through-/invalidate-Fehler hätte sich sofort als `mcause=0x2`
gezeigt.

> 💡 **Drei Lehren.** (1) „Synthese sauber" heißt nicht „korrekt" – nur die Hardware
> sagt die Wahrheit. (2) **Determinismus trennt die Fehlerklassen**: ein *immer
> gleicher* Trap ist Logik, ein *streuender* ist analoges Timing. (3) Die
> **Leselatenz synchroner BRAMs** ist eine klassische Falle – wer den Ausgang zu
> früh abgreift, bekommt lautlos die vorherige Adresse zurück.

## S14.5 Zusammenfassung und ehrliche Grenze

* Der **Flaschenhals ist das SDRAM-Interface**, nicht die CPU-Logik. Der geroutete
  `soc.clk`-Fmax liegt weit über 36 MHz; die Programm­ausführung aus dem SDRAM
  nicht.
* **36 MHz** ist die verifizierte Obergrenze (bootet stabil bis Login); **40,5 MHz**
  scheitert reproduzierbar mit Illegal-Instruction-Trap beim Linux-Start.
* Jede Taktänderung verlangt die passende **DTB-Zeitbasis** – der **Serial→SD-
  Writer** macht dieses Update (und Kernel-Updates) ohne Kartenwechsel möglich.
* Ein **L1-Cache** hebt die effektive Leistung beim selben Takt, verschiebt aber
  die Taktwand nicht. Dank „nur die CPU schreibt SDRAM" ist er mit write-through +
  invalidate ohne `fence.i`- oder DMA-Kopfschmerzen korrekt – nach dem Fix der
  BRAM-Leselatenz (`S_HIT`) **auf echter Hardware verifiziert**: 36 MHz + Cache
  bootet sauber aus dem Flash bis zum Login.
* **„Baut sauber" ≠ „funktioniert".** Erst der Hardware-Boot deckte den Cache-Bug
  auf; ein *deterministischer* Trap verriet Logik (nicht analoges Timing), und die
  Leselatenz synchroner BRAMs war die Ursache.
* Wer **über 36 MHz** hinaus will, muss das SDRAM-Timing selbst angehen
  (Abtastphase, CAS-Latenz) oder CPU und SDRAM in getrennte Taktdomänen legen –
  eine lohnende, aber deutlich größere Baustelle. **Genau die gehen wir in S14.6
  an – und landen bei 48 MHz CPU.**

## S14.6 Die Wand umgehen: zwei Taktdomänen und eine CDC-Brücke

Die ehrliche Grenze aus S14.5 lautete: Die CPU-Logik hätte Luft (Fmax ~66 MHz),
nur das *gemeinsame* SDRAM hält bei 36. Die Konsequenz ist naheliegend, aber
aufwendig: **Man gibt der CPU einen eigenen, schnellen Takt und lässt nur den
SDRAM-Controller im langsamen 36-MHz-Takt laufen.** Dazwischen muss eine Brücke
die Daten sauber über die Taktgrenze reichen – eine *Clock-Domain-Crossing*-Logik
(CDC).

### Der Plan – und zwei Hindernisse

```text
   clk_cpu (schnell, 48 MHz)          clk_mem (langsam, 36 MHz)
 ┌───────────────────────────┐      ┌──────────────────────────┐
 │  CPU + L1-Cache + MMIO     │      │  sdram32-Controller      │
 │           │ c_* (req/rdy)  │      │        │ m_* (req/rdy)   │
 │           ▼                │      │        ▼                 │
 │      ┌─────────── cdc_sdram.v (asynchron) ───────────┐       │
 │      │  Toggle-Handshake + Double-Flop-Synchronizer  │       │
 └──────┴───────────────────────────────────────────────┴──────┘
```

Zwei Dinge standen im Weg:

1. **Der GW2AR hat nur zwei rPLL-Sites.** Eine erzeugt bereits `clk_mem` (36 MHz)
   samt phasenverschobenem `sdramclk` (CLKOUTP). Für einen *zweiten*, schnellen
   CPU-Takt braucht man die zweite PLL – die aber war vom HDMI-Video-Takt belegt.
   Lösung: Ein Parameter `USE_HDMI` schaltet `console_hdmi` samt Video-PLL per
   `generate` ab und gibt die zweite Site frei:

   ```verilog
   generate if (USE_HDMI) begin : g_hdmi
       console_hdmi u_hdmi (...);          // belegt die 2. PLL
   end else begin : g_nohdmi
       assign console_rdata = 32'd0;       // sauberer Tie-off
       assign tmds_* = 1'b0; assign vid_lock = 1'b0;
   end endgenerate
   ```

   Danach: PLL 1 → `clk_mem` 36 MHz, PLL 2 (`pll_cpu`) → `clk_cpu` 48 MHz
   (`IDIV_SEL(8) FBDIV_SEL(15) ODIV_SEL(16)`, VCO 768 MHz, PFD 3 MHz).

2. **Zwei Takte brauchen zwei Resets.** Erst wenn *beide* PLLs eingerastet sind
   (`both_locked = pll_lock & pll_cpu_lock`), laufen zwei getrennte Power-on-Reset-
   Zähler an – einer im `clk_mem`-Takt (`resetn_mem`), einer im `clk_cpu`-Takt
   (`resetn`). So startet jede Domäne sauber mit ihrem eigenen synchronen Reset.

### Die Brücke: ein Toggle-Handshake

Ein voller asynchroner FIFO wäre Overkill – die CPU hat immer nur *eine* SDRAM-
Transaktion offen (single-outstanding). Es genügt ein **Toggle-Handshake** mit
Double-Flop-Synchronizern (`cdc_sdram.v`):

* **CPU-Seite** (`clk_cpu`): rastet Adresse/Schreibdaten in Halte-Register, kippt
  *ein* Request-Toggle-Bit `req_tgl`.
* **MEM-Seite** (`clk_mem`): synchronisiert `req_tgl` über zwei Flipflops, fährt
  *eine* `sdram32`-Transaktion, rastet die Lesedaten, kippt `ack_tgl`.
* **CPU-Seite**: synchronisiert `ack_tgl`, gibt `c_ready` mit gültigem `c_rdata`
  aus.

Weil die Nutzdaten in Halte-Registern *stabil stehen*, während nur das eine
Toggle-Bit die Grenze quert, ist kein Mehrbit-Wort je „halb“ übernommen – die
klassische CDC-Falle ist umgangen.

### Noch ein paar MHz aus dem Dividierer

48 MHz lagen über dem gerouteten Fmax des Ausgangs-Designs (~66 MHz mit wenig
Marge). Der kritischste Pfad war der **Radix-2-Dividierer**: eine 33-Bit-
Ripple-Carry-Subtraktion pro Iteration. Sie wurde auf **zwei Phasen** aufgeteilt –
untere 17 Bit in einem Takt, obere 16 Bit mit übernommenem Borrow im nächsten (64
statt 32 Iterationen). Der kombinatorische Pfad halbiert sich; der Fmax stieg von
**66 auf 68,6 MHz**. Verifiziert gegen das ursprüngliche Verhalten per iverilog-
Testbench (200 005 Zufallsfälle gegen `a/b` und `a%b`) und am Board.

> ⚠️ **Nur wenige MHz pro Umbau.** Der Gewinn war real, aber klein: Viele Pfade
> clustern bei ~66–69 MHz. Jedes Retiming hebt nur den gerade längsten Pfad; der
> nächste wartet schon dahinter. Der Weg über 48 MHz hinaus ist ein langer
> Stapellauf kleiner Schritte, kein einzelner Hebel.

### Welcher Pfad kommt als Nächstes? Erst messen, dann bauen

Die naheliegende Vermutung für den nächstlängsten Pfad war der **Multiplizierer** –
immerhin drei parallele 32×32-Produkte (MUL/MULH/MULHSU/MULHU), kombinatorisch bis
in den Registerfile-Writeback. Also umgebaut: die drei Multiplizierer durch *einen*
gemeinsamen 33×33-signed-Multiplizierer ersetzt (vorzeichen- bzw. null-erweiterte
Operanden decken alle vier Varianten ab) und das Produkt zusätzlich über einen
Extra-Takt registriert (MUL wird so zum Zwei-Takt-Befehl).

**Das Ergebnis war lehrreich – und ernüchternd:** Der geroutete Fmax *stieg nicht*
(65,5 statt 68,6 MHz, der Unterschied ist Placement-Rauschen), dafür erschienen neue
Hold-Verletzungen und MUL kostete einen Takt mehr. Der Blick in den
nextpnr-Critical-Path-Report verriet, warum: Der längste Pfad läuft gar nicht durch
den Multiplizierer, sondern durch die **32-Bit-Addier-/Subtrahier-Carry-Kette der
Haupt-ALU** (`x_rs1 + opnd_b` bzw. `x_rs1 - x_rs2`) – vom Registerfile-Lesen durch
die Ripple-Carry-Addition. Der Multiplizierer taucht im kritischen Pfad überhaupt
nicht auf. Der Umbau wurde folgerichtig wieder verworfen.

Also der nächste Versuch: die **Haupt-ALU pipelinen** – ihr Ergebnis in einem
Extra-Takt (`S_ALU`) registrieren, damit der Writeback-Mux aus dem ALU-Pfad fällt.
Auch das **half nicht, sondern schadete**: Fmax sank auf **61,4 MHz**, und jeder
ALU-Befehl (die häufigsten überhaupt) kostete nun einen Takt mehr. Der Blick in den
Report erklärt auch das: Der kritische Pfad ist ein *einziger* Register-zu-Register-
Sprung **Registerfile-Lesen → Operanden-Mux → Addierer → Ergebnis-Register** – und
er wird nicht von der Carry-Kette dominiert (nur ein paar Carry-Stufen tauchen auf),
sondern vom **Routing zum Registerfile-Leseport und den Mux-LUT-Ebenen davor**. Ein
Register *hinter* den Addierer zu hängen verkürzt diesen Sprung nicht, wenn der
Engpass *davor* liegt. Beide Umbauten wurden verworfen.

> 💡 **Zwei Lehren.** (1) **Den kritischen Pfad liest man aus dem Report, man rät ihn
> nicht.** Der „offensichtliche“ Verdächtige (der breite Multiplizierer) war
> unschuldig. (2) **Ausgangs-Registern hilft nur, wenn der Engpass *hinter* dem
> Register liegt.** Hier sitzt er davor (Regfile-Lese-Routing + Mux-Ebenen), also
> brachte das Pipelinen nichts. Der einzige echte Weg über 48 MHz hinaus wäre eine
> **echte Pipeline** – getrennte Fetch-/Decode-/Execute-/Writeback-Stufen mit
> registriertem Registerfile-Lesen und Forwarding-Logik. Das ist kein Retiming mehr,
> sondern eine neue Mikroarchitektur (vgl. die 132-MHz-Diskussion): viel Arbeit,
> Ausgang offen, mit spürbarem IPC-Risiko. 48 MHz bleibt der vernünftige Halt.

### Das Ergebnis – die neue ehrliche Grenze

* **CPU 48 MHz / SDRAM 36 MHz** bootet reproduzierbar (3/3 im SRAM-Test *und*
  dauerhaft aus dem Flash) bis zum antwortenden `nanosipeed login:` – korrekte
  Prüfsumme `0x4CF65100`, keine Traps. Das sind **+33 % CPU-Takt** gegenüber dem
  gemeinsamen 36-MHz-Design.
* **54 MHz bleiben marginal** (Marge 68,6/54 ≈ 1,27, hing im Test) – 48 MHz ist
  der sichere Deckel ohne weiteren Retiming-Stapellauf.
* Die **DTB-Zeitbasis muss jetzt 48 MHz** sein (`mtime`/CLINT tickt in der CPU-
  Domäne), die Konsole läuft bei `clk_cpu/27` = **1 777 778 Bd**. Beides stellt der
  Serial→SD-Writer aus S14.3 ohne Kartenwechsel ein.
* **Praxis-Falle beim Verifizieren:** Nach `openFPGALoader -r` (lädt aus dem Flash)
  erst **~3 s setteln lassen**, dann die Konsole mitschneiden – sonst überlagert die
  JTAG-Reset-Aktivität die Leitung und man liest lauter Garbage, obwohl der Boot in
  Wahrheit sauber ist.

> 🏁 **Die wirklich ehrliche Grenze.** Nicht die Gatter und nicht mehr das SDRAM
> allein, sondern das **Zusammenspiel vieler fast gleich langer Pfade bei ~68 MHz**
> deckelt den CPU-Takt. 48 MHz ist der Punkt, an dem der Aufwand pro gewonnenem MHz
> steil ansteigt – ein guter Ort zum Innehalten.
