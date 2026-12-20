# Kapitel 24 – Schneller und schärfer: TLB, Werkzeug-Shell und 36 MHz

[Kapitel 23](23-interaktive-shell.md) endete mit einem lebendigen Prompt:
`nanosipeed:/#`. Linux bootete, die eigene Shell antwortete. Aber „es läuft"
und „es läuft *gut*" sind zwei Dinge. Drei Beobachtungen störten:

1. **Der Boot dauerte ewig** – über zwei Minuten bis zum Prompt.
2. **Die Shell konnte reden, aber nicht hineinschauen** – keine Prozessliste,
   kein Blick in den Speicher.
3. **Der Kern lief mit 27 MHz** – obwohl der FPGA mehr hergibt.

Dieses Kapitel arbeitet diese drei Punkte **der Reihe nach** ab, jeder nach
demselben Schema wie Kapitel 22: **Problem → Analyse → Lösung → Ergebnis**, mit
den **echten Logs** von Simulation und Board und den Fixes Schritt für Schritt.
Am Ende bootet dasselbe Linux in **einem Viertel der Zeit**, und die Shell ist
ein kleines Diagnose-Werkzeug geworden.

Der rote Faden: *Keine Vermutung ohne Messung.* Jeder der drei Schritte beginnt
mit einer Zahl aus einem Log und endet mit einer besseren Zahl aus einem Log.

---

## 24.1 Problem 1 – Der Boot dauert 137 Sekunden

### Symptom

Der Kernel druckt seine Meldungen mit Zeitstempeln (`rdtime`, gezählt in echten
Takten). Die entscheidende Zeile ist die, an der er an das Userland übergibt:

```
[  134.23] Run /init as init process
```

**134 Sekunden** nur bis `/init`. Dazu kamen unterwegs Phasen, die minutenlang
stillstanden – in Kapitel 22 mussten wir dafür sogar einen Timer-Clamp und einen
Jitterentropy-Patch einbauen, nur damit der Boot überhaupt *durchläuft*. Beide
waren Symptombekämpfung. Die eigentliche Ursache lag tiefer.

### Analyse: jeder Speicherzugriff läuft den vollen Seitentabellen-Walk

Sobald Linux die MMU einschaltet (`satp.MODE=1`), ist **jede** Adresse virtuell:
jeder Befehls-Fetch, jeder Load, jeder Store. Unser Kern `rv32ima_mmu_core.v`
übersetzt eine virtuelle Adresse mit einem **zweistufigen Sv32-Page-Walk**:

```
VA ──► Wurzeltabelle[VPN1]  (1. SDRAM-Lesezugriff)
       │
       └─► Blatt-Tabelle[VPN0] (2. SDRAM-Lesezugriff) ──► physische Adresse
```

Das heißt: **jeder einzelne Speicherzugriff kostete zwei zusätzliche
SDRAM-Lesezugriffe** für die Übersetzung. Ein simples `lw` wurde so von einem
auf drei SDRAM-Zugriffe aufgebläht. Bei einem mehrzyklischen Kern ohne Cache ist
das der mit Abstand größte Zeitfresser – und er trifft *ausnahmslos jeden*
Zugriff, Milliarden mal über einen Boot.

Der Fachbegriff für das, was hier fehlt, ist uralt: ein **TLB** (Translation
Lookaside Buffer) – ein winziger Cache, der sich die letzten
Übersetzungen merkt, damit der teure Walk nur beim *ersten* Zugriff auf eine
Seite nötig ist.

### Lösung: eine 32-Einträge-TLB in den Kern

Eingebaut wurde eine **direkt abgebildete TLB mit 32 Einträgen**. Der Index ist
`va[16:12]` (die unteren fünf Bits der Seitennummer), der Tag die volle
Seitennummer `va[31:12]`:

```verilog
localparam TLBN = 32;
reg        tlb_val[0:TLBN-1];     // Eintrag gueltig?
reg [19:0] tlb_tag[0:TLBN-1];     // VPN = va[31:12]
reg [31:0] tlb_pte[0:TLBN-1];     // Blatt-PTE (A/D schon gesetzt)
reg        tlb_sup[0:TLBN-1];     // Superpage (4 MB)?

wire [4:0]  tlb_idx = tr_va[16:12];
wire        tlb_hit = tlb_val[tlb_idx] && (tlb_tag[tlb_idx] == tr_va[31:12]);
```

Der neue Zustand `S_TR_LOOK` schaut *vor* dem Walk in die TLB. Bei einem Treffer
wird in **einem Takt** direkt die physische Adresse gebildet und losgelaufen –
der zweistufige Walk entfällt komplett:

```verilog
S_TR_LOOK: begin
    if (tlb_hit && tlb_adok) begin
        if (!perm_ok(tlb_hpte, tr_acc, tr_eff)) page_fault(tr_acc, tr_va);
        else do_dispatch(tlb_hpa);          // Treffer: Walk gespart!
    end else begin
        // Fehltreffer: regulaerer 2-Ebenen-Walk, Ergebnis fuellt die TLB
        ...
    end
end
```

Zwei Feinheiten, die Korrektheit sichern:

* **Nur mit gesetztem A-Bit (und D bei Schreibzugriff) eintragen.** So muss aus
  einem TLB-Treffer nie das A/D-Bit nachträglich in die Seitentabelle
  zurückgeschrieben werden – der Treffer-Pfad bleibt ein reiner Lesevorgang.
* **Flush bei `sfence.vma` und bei jedem Schreiben von `satp`.** Ändert die
  Software das Mapping, müssen alle gemerkten Übersetzungen verworfen werden,
  sonst liest der Kern über ein veraltetes Mapping. Das ist der klassische
  TLB-Konsistenzfehler – und der am leichtesten zu übersehen.

### Verifikation in der Simulation

Bevor irgendetwas aufs Board ging, wurde der MMU-Selbsttest `test_mmu.c` um einen
gezielten **TLB-Treffer-plus-Flush-Test** erweitert. Die Idee: eine Seite lesen
(füllt die TLB), dann das Mapping *im Speicher* auf eine andere Seite ändern,
ohne `sfence` erneut lesen (muss den **alten** Wert liefern = TLB-Treffer), dann
`sfence.vma` und wieder lesen (muss den **neuen** Wert liefern = Flush wirkt):

```c
savearea[5] = *(volatile unsigned*)0x0081F000u;   // fuellt TLB (alte Seite)
l2[31] = LEAF(0x00015000u, V|R|W|A|D);            // PTE im Speicher aendern
savearea[6] = *(volatile unsigned*)0x0081F000u;   // ohne sfence -> alte Seite
__asm__ volatile("sfence.vma");                   // TLB leeren
savearea[7] = *(volatile unsigned*)0x0081F000u;   // -> neue Seite
```

```
CHK(savearea[5]==0xAAAA0000u);   // Erstzugriff: alte Seite
CHK(savearea[6]==0xAAAA0000u);   // Treffer: alte Seite trotz geaenderter PTE
CHK(savearea[7]==0xBBBB1111u);   // nach sfence: neue Seite (Flush ok)
```

Ergebnis: `PASS 00000008/00000008`, und **keine Regression** in den übrigen
Testbänken (M4–M9, mmu\_exec, sbi\_linux alle grün). Ein feiner, aber wichtiger
Punkt bei der Testauslegung war die Wahl der virtuellen Adresse `0x81F000`:
TLB-Index 31, kollisionsfrei gegenüber den niedrig liegenden Code- und
Tabellen-Seiten. Mit einer schlecht gewählten Adresse hätte der Test eine
Kollision mit sich selbst produziert und wäre nie aussagekräftig gewesen.

### Ergebnis am Board

Bitstream in den SPI-Flash, Power-Cycle, Boot mitgeschnitten:

```
[  45.425106] Run /init as init process
```

**45,4 Sekunden statt 137** – etwa **dreimal schneller**, allein durch den TLB.
Die Shell verhielt sich unverändert korrekt. Die Fmax des Designs lag bei
42,59 MHz (dazu gleich mehr in 24.3).

> **Was man mitnimmt:** Der größte Hebel lag nicht in cleveren Tricks (Clamp,
> jent-Patch aus Kapitel 22 – beide Symptombehandlung), sondern in der
> Architektur. Ein TLB ist das erste, was ein mehrzyklischer MMU-Kern braucht,
> sobald er echtes Linux trägt.

---

## 24.2 Problem 2 – Die Shell kann reden, aber nicht hineinschauen

### Problem

Die Shell aus Kapitel 23 konnte Dateien lesen und Text ausgeben. Was ihr fehlte,
war der Blick **ins laufende System**: Welche Prozesse laufen? Was steht an einer
bestimmten Speicheradresse? Für ein Diagnose-Werkzeug auf einem selbst gebauten
SoC sind genau das die interessanten Fragen.

### Lösung: vier neue Builtins über `/proc` und `/dev/mem`

Ohne libc, nur mit rohen `ecall`-Syscalls, kamen vier Befehle dazu:

| Befehl | Mechanismus | Syscalls |
|---|---|---|
| `ps` | numerische Verzeichnisse in `/proc`, je `/proc/<pid>/comm` lesen | openat 56, getdents64 61, read 63 |
| `pwd` | gibt schlicht `/` aus | – |
| `peek ADR [N]` | N 32-bit-Wörter ab physischer Adresse lesen | openat `/dev/mem`, llseek 62, read 63 |
| `poke ADR WERT` | ein 32-bit-Wort schreiben | openat `/dev/mem` O_RDWR, llseek, write 64 |

`peek`/`poke` arbeiten über **`/dev/mem`** – das Kernel-Fenster auf den
physischen Speicher. Dafür war ein kleiner, aber notwendiger Schritt in der
initramfs-Spezifikation nötig, denn `/dev` hatte bisher nur `console`:

```
nod /dev/mem 600 0 0 c 1 1
```

(Gerätenummer 1,1 = das Zeichengerät `mem`.) Dazu muss der Kernel mit
`CONFIG_DEVMEM=y` und **ohne** `CONFIG_STRICT_DEVMEM` gebaut sein – beides war
schon gegeben.

### Fallstrick: `/dev/mem` zeigt auf RISC-V kein MMIO

Der erste Board-Test von `peek` ging prompt daneben – ausgerechnet dort, wo es am
spannendsten schien, nämlich am CLINT-Timer:

```
nanosipeed:/# peek 0x0200bff8
peek: read-Fehler
```

**Analyse:** Das ist *kein* Shell-Bug. Auf RISC-V bildet der generische
`/dev/mem`-Lesepfad nur **echtes RAM** in den Kernel-Adressraum ab, keine
Geräte-Register (MMIO). Ein Lesezugriff auf die CLINT-Region
(`0x0200_0000…`) wird vom Kernel abgewiesen, bevor überhaupt ein Byte fließt.
Das ist erwartetes Kernel-Verhalten.

**Gegenprobe mit echtem RAM** (ab `0x8000_0000`, wohin die Firmware das
Kernel-Image lädt):

```
nanosipeed:/# peek 0x80000000 4
0x80000000: 0x0d40006f
0x80000004: 0x00000000
0x80000008: 0x00400000
0x8000000c: 0x00000000
```

Der Wert `0x0d40006f` ist kein Zufall: Es ist der **allererste Befehl des
Linux-Image**, ein `j`-Sprung über den Header hinweg. Die Shell liest also durch
Linux hindurch genau das Wort, das die Firmware aus Kapitel 22 von der SD-Karte
nach `0x8000_0000` geladen hat. Das Werkzeug funktioniert – es zeigt nur ehrlich
die Grenzen von `/dev/mem`.

### `poke` zerstörungsfrei testen

`poke` schreibt in den physischen Speicher – ein Fehlgriff kann den laufenden
Kernel korrumpieren. Woher weiß man, wohin man gefahrlos schreiben darf? Die
Antwort liefert das System selbst:

```
nanosipeed:/# cat /proc/iomem
80000000-807fffff : System RAM
  80001000-80558787 : Kernel image
    ...
bffff000-ffffffff : Reserved
```

Oberhalb `0x80558787` liegt freies System-RAM. Statt dort einfach
„hineinzuschießen", wurde der Schreibpfad **zerstörungsfrei per
Read-Modify-Restore** nachgewiesen: Originalwert merken, Testmuster schreiben,
zurücklesen, Original wiederherstellen.

```
nanosipeed:/# peek 0x80700000
0x80700000: 0x00000001                 (Original gemerkt)
nanosipeed:/# poke 0x80700000 0xdeadbeef
poke 0x80700000 <- 0xdeadbeef
nanosipeed:/# peek 0x80700000
0x80700000: 0xdeadbeef                 (Schreiben bestaetigt!)
nanosipeed:/# poke 0x80700000 0x00000001
poke 0x80700000 <- 0x00000001          (Original wiederhergestellt)
```

So ist bewiesen, dass `poke` wirklich schreibt – ohne bleibenden Schaden.

### Ergebnis am Board

```
nanosipeed:/# ps
  PID  BEFEHL
  1  init
  2  kthreadd
  ...
  19  khvcd
```

`ps` zeigt die echte Prozessliste: **PID 1 ist unser `init`** (die Shell selbst),
dahinter die Kernel-Threads bis `khvcd` (der Treiber der SBI-Konsole). Die Shell
ist damit vom reinen Prompt zu einem kleinen Systeminspektor geworden.

---

## 24.3 Problem 3 – Der Kern läuft mit 27 MHz

### Vorüberlegung: was alles am Takt hängt

Der Takt kommt aus einer `rPLL` im Board-Top. Bisher war sie ein reiner
Durchlass: 27 MHz rein, 27 MHz raus. Ihn anzuheben klingt nach einer
Einzeiler-Änderung – ist es aber nicht, denn **mehrere Konstanten im System sind
in Takten oder relativ zum Takt definiert** und müssen mitgezogen werden, sonst
bricht etwas Subtiles:

* **UART-Baudteiler** `UART_DIV` – falsch, und die serielle Konsole liefert nur
  Müll.
* **SDRAM-Abtastphase** (die PLL liefert dem SDRAM einen 90°-phasenverschobenen
  Takt) – falsch, und das SDRAM liest Datensalat.
* **SDRAM-Power-up-Wartezeit** `INIT_WAIT` (in Takten) – zu kurz, und das SDRAM
  initialisiert nicht.
* **`timebase-frequency` im Device Tree** – der `mtime`-Zähler tickt mit dem
  Systemtakt; sagt die DTB eine falsche Frequenz, läuft die **ganze Linux-Zeit**
  falsch (Timeouts, `sleep`, Scheduling).

Zielwert: **36 MHz**, exakt `27 × 4/3`. Ein glatter Teilerfaktor, und – so die
Annahme – mit Sicherheitsabstand unter der gemessenen Fmax von ~42,6 MHz.

### Erster Build: eine böse Überraschung

Nach dem Ändern der PLL-Teiler lief der Bitstream-Build. Der entscheidende Blick
gilt dem Timing-Report von `nextpnr` **nach dem Routing**:

```
Info: Max frequency for clock 'soc.clk': 33.07 MHz (PASS at 12.00 MHz)
```

**33,07 MHz.** Das liegt *unter* unseren angepeilten 36 MHz. Mit diesem Bitstream
wäre der Kern übertaktet – genau das Gegenteil von „läuft perfekt". Der zweite
Blick klärte, warum die früher genannten 42,6 MHz hier nicht auftauchten: Der
Lauf hatte **kein Frequenzziel** (`PASS at 12.00 MHz` = Default). Ohne Ziel
platziert `nextpnr` den kritischen Pfad nicht optimal.

Also der Lauf mit explizitem Ziel `--freq 40`:

```
Info: Max frequency for clock 'soc.clk': 43.83 MHz (PASS at 40.00 MHz)   <- nach PLACEMENT
...
ERROR: Max frequency for clock 'soc.clk': 33.07 MHz (FAIL at 40.00 MHz)  <- nach ROUTING
```

Die Platzierung *schätzte* 43,83 MHz, aber das **Routing** drückte sie wieder auf
33,07 MHz. Das ist die reale, geroutete Obergrenze – und sie reicht nicht.

### Analyse: der kritische Pfad liegt im PLIC, nicht im CPU-Kern

Die naheliegende Vermutung wäre: der mehrzyklische CPU-Kern ist zu langsam. Der
Critical-Path-Report sagt etwas anderes:

```
Info: Critical path report for clock 'soc.clk' (posedge -> posedge):
  clk-to-q  0.23  Source soc.u_plic.threshold_DFFRE_Q_1.Q
  ...   Defined in: plic.v:25
  ...   Defined in: plic.v:35
  ... (lange ALU/Carry-Kette) ...
  Sink ... soc.u_plic.pending_DFFR_Q ...
```

Der Engpass sitzt im **PLIC** (`plic.v`), dem Interrupt-Controller – konkret in
der kombinatorischen Prioritäts-Auflösung, einer `for`-Schleife über alle sieben
Interrupt-Quellen, die die höchstpriore anstehende Quelle sucht:

```verilog
always @* begin
    best = 4'd0; bestp = 3'd0;
    for (k=1; k<=7; k=k+1)
        if (pending[k] && enable[k] && (prio[k] > threshold) && (prio[k] > bestp))
            begin best = k[3:0]; bestp = prio[k]; end
end
```

Das synthetisiert zu einer **siebenfach verketteten Vergleichskette**, und ihr
Ergebnis `best` indiziert dann auch noch das `pending`-Register, um beim Claim
`pending[best]` zu löschen – alles in **einem** Takt. Diese lange Kette, nicht
der Kern, war die 33-MHz-Wand.

### Lösung: `best` registrieren

Der Fix ist klein und schneidet den langen Pfad in zwei: Die kombinatorische
Auflösung schreibt in `best_c`, und ein **Register** `best` übernimmt sie einen
Takt später. Damit endet die lange Kette an einem Flipflop, statt noch durch den
`pending`-Decoder weiterzulaufen.

```verilog
reg [3:0] best_c; reg [2:0] bestp_c;   // kombinatorisch (lange Kette)
reg [3:0] best;                        // registriert (1 Takt spaeter)
always @* begin
    best_c = 4'd0; bestp_c = 3'd0;
    for (k=1; k<=7; k=k+1)
        if (pending[k] && enable[k] && (prio[k] > threshold) && (prio[k] > bestp_c))
            begin best_c = k[3:0]; bestp_c = prio[k]; end
end
// im getakteten Block:
best <= best_c;
```

Die dadurch entstehende **Latenz von einem Takt** ist für level-basierte
Interrupts völlig unkritisch: `meip` und der Claim folgen einen Takt später, die
Semantik bleibt konsistent (der zurückgegebene Claim-Wert und das gelöschte
`pending`-Bit stimmen weiter überein).

Erneuter P&R-Lauf:

```
Info: Max frequency for clock 'soc.clk': 43.73 MHz (PASS at 40.00 MHz)
```

**Von 33,07 auf 43,73 MHz** – allein durch das Registrieren eines einzigen
Signals. Jetzt hat das 36-MHz-Ziel **21 % Reserve**. Die Lehre: Beim
Timing-Engpass zählt nicht das Bauchgefühl („bestimmt die CPU"), sondern der
Critical-Path-Report.

### Die abhängigen Konstanten – alle mitgezogen

| Stelle | 27 MHz | 36 MHz | warum |
|---|---|---|---|
| PLL | FBDIV=0, IDIV=0, ODIV=32 | FBDIV=3, IDIV=2, ODIV=16 (VCO 576 MHz) | `27·4/3` |
| SDRAM-Phase | PSDA `1000` = 8/32 = 90° | PSDA `0100` = 4/16 = **90°** | gleiche Phase halten! |
| UART-Teiler | 234 | 313 | `36e6/115200 ≈ 312,5` |
| SDRAM INIT\_WAIT | 2800 (104 µs) | 3800 (106 µs) | ≥ 100 µs Power-up bleiben |
| DTB timebase/clock | 27000000 | 36000000 | muss zur `mtime`-Rate passen |
| Timer-Clamp MIN\_DELTA | 2 700 000 | 3 600 000 | bleibt ~100 ms bei neuem Takt |

Der heikelste Eintrag ist die **SDRAM-Phase**. Die PLL-Phasenverschiebung wird in
Schritten von `1/ODIV` einer Periode gewählt. Mit `ODIV=32` ergab `PSDA=8` genau
90°. Hätte man `PSDA` unverändert gelassen, wären es bei `ODIV=16` plötzlich 180°
geworden – und das SDRAM hätte Datenmüll geliefert. Durch die Anpassung auf
`PSDA=4` bleiben es dieselben 90° wie vorher. (Dass der Kernel überhaupt bootet,
ist bereits der erste Beweis, dass die Phase stimmt; `peek` bestätigt es
anschließend direkt.)

Außerdem bekam der Build-Lauf dauerhaft das Timing-Ziel verpasst:

```bash
nextpnr-himbaechel ... --freq 40
```

ohne das platziert `nextpnr` nur für 12 MHz und meldet eine irreführend niedrige
Fmax.

### Die Device-Tree-Blob nachziehen

Die `timebase-frequency` steht in `eigenkern.dts` und muss neu zu DTB kompiliert
werden. Kontrolle, dass der Wert wirklich drin ist:

```
$ dtc -I dtb -O dts eigenkern.dtb | grep -E 'timebase|clock-frequency'
    timebase-frequency = <0x2255100>;
        clock-frequency = <0x2255100>;
```

`0x2255100` = **36 000 000**. Die DTB muss zusammen mit dem neuen Bitstream aufs
Board – das Kernel-Image selbst bleibt unverändert (es kennt den Takt nicht, es
erfährt ihn aus der DTB).

### Ergebnis am Board – und der Beweis, dass die Zeit stimmt

Nach Flash (Bitstream in SPI-Flash, neue `BOARD.DTB` auf SD) und Power-Cycle kam
die serielle Konsole **sauber bei 115200** – erster Beweis, dass der UART-Teiler
313 stimmt. Dann die Kernel-Meldungen:

```
[    0.000257] sched_clock: 64 bits at 36MHz, resolution 27ns, ...
[    0.355161] Calibrating delay loop ... 72.00 BogoMIPS (lpj=144000)
[   34.006875] Run /init as init process
```

* `sched_clock … at 36MHz` – die DTB-timebase wird korrekt erkannt.
* `72.00 BogoMIPS` – vorher 54,00; das Verhältnis `72/54 = 1,33 = 36/27` stimmt
  exakt.
* `Run /init` bei **34,0 s** – vorher 45,4 s; die Vorhersage `45,4 × 27/36 = 34,0`
  trifft punktgenau.

Der wichtigste Test ist aber ein **Korrektheitstest**, kein Geschwindigkeitstest:
Läuft die Linux-Zeit *real*? Wenn `mtime` (36 MHz) und DTB zusammenpassen, muss
die Board-`uptime` genauso schnell steigen wie die Wanduhr am PC. Gemessen:

```
Board-uptime: 104s -> 113s   (Delta 9 s)
Host-Realzeit dazwischen:    9,11 s
Verhaeltnis Board/Host = 0,988   (1,00 = korrekt)
```

0,988 – im Rahmen der 1-Sekunden-Granularität von `uptime` praktisch exakt 1,0.
Die Zeit läuft echtzeitgenau. Zum Abschluss der direkte Beweis, dass das SDRAM
bei der neuen Phase sauber liest:

```
nanosipeed:/# peek 0x80000000
0x80000000: 0x0d40006f          (erster Kernel-Befehl, wie bei 27 MHz)
```

---

## 24.4 Die Hardware-Routine: Bitstream und DTB gehören zusammen

Ein praktischer Punkt, der leicht zu Fehlersuche-Stunden führt: Beim
Takt-Umstieg **müssen Bitstream und DTB gemeinsam** aufs Board. Flasht man nur
den 36-MHz-Bitstream, aber lässt die 27-MHz-DTB auf der SD, glaubt Linux, die
Zeit vergehe zu langsam; umgekehrt zu schnell. Der bewährte Ablauf:

```
1. SD aus dem Board ziehen, in den PC-Reader.     (Board bleibt am Strom)
2. Neue BOARD.DTB auf die SD kopieren.            (IMAGE bleibt unveraendert)
3. Bitstream -f in den SPI-Flash  (JTAG/ttyUSB0, UART-Port ttyUSB1 frei lassen).
4. SD zurueck ins Board, USB-C aus/an = Power-Cycle.
```

Warum SPI-Flash statt SRAM: Das FT2232-Interface (ttyUSB1 = UART) verstummt nach
einem JTAG-SRAM-Flash, und ein SRAM-Load startet ein hängendes System nicht neu.
Der Bitstream im SPI-Flash plus Power-Cycle lädt den FPGA aus eigener Kraft – die
UART bleibt am Leben.

---

## 24.5 Was man mitnimmt

* **Architektur schlägt Trickserei.** Der TLB (24.1) brachte den 3×-Sprung, den
  kein Clamp und kein Patch aus Kapitel 22 erreichen konnte. Diese waren nötig,
  um den Boot *durchzubringen*; der TLB machte ihn *schnell*.
* **Ein Werkzeug zeigt ehrlich seine Grenzen.** `peek`/`poke` (24.2) arbeiten auf
  RAM – dass `/dev/mem` auf RISC-V kein MMIO abbildet, ist eine Eigenschaft des
  Kernels, kein Fehler der Shell. Ein `poke`-Test gehört zerstörungsfrei gebaut.
* **Beim Timing zählt der Report, nicht das Bauchgefühl.** Der Engpass saß im
  PLIC, nicht im CPU-Kern (24.3). Ein einziges registriertes Signal hob die Fmax
  von 33 auf 44 MHz.
* **Am Takt hängt mehr als die PLL.** UART-Teiler, SDRAM-Phase, Init-Wartezeit
  und vor allem die DTB-`timebase` müssen mitgezogen werden – sonst bootet es
  vielleicht trotzdem, aber die Zeit ist falsch.

Gesamtbilanz über die drei Schritte: Boot **137 s → 34 s** (rund **4× schneller**),
und die Shell ist ein kleiner Systeminspektor geworden. Derselbe Kern, dasselbe
Linux – nur gründlich durchgemessen und an den richtigen Stellen geschärft.

> ➜ **Wie weit geht der Takt wirklich?** Dass die Fmax jetzt bei 44 MHz liegt,
> heißt noch nicht, dass der Kern mit 44 MHz läuft. [S14](S14-takt-cache-sd-update.md)
> reizt die Grenze am Board aus (36 MHz ok, 40,5 MHz kippt), zeigt, dass die Wand
> im **SDRAM** steht und nicht in der Logik, und baut zwei Werkzeuge dazu: ein
> „Seriell → SD"-Update und einen L1-Cache.
