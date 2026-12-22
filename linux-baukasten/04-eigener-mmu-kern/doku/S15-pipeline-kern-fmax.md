# S15 – Der Pipeline-Kern im SoC: Drop-in, die Fmax-Überraschung und die Jagd auf den kritischen Pfad

[Kapitel S14](S14-takt-cache-sd-update.md) endete bei einer ehrlichen Decke: Nicht
die Gatter und nicht mehr das SDRAM allein, sondern das **Zusammenspiel vieler fast
gleich langer Pfade bei ~68 MHz** deckelt den CPU-Takt des *Multi-Cycle*-Kerns. Mit
getrennten Taktdomänen läuft er sicher bei **48 MHz**.

Parallel ist ein zweiter Kern entstanden: ein **5-stufiger Pipeline-Kern**
(`rv32ima_mmu_pipe.v`, Verzeichnis `06_eigener_kern_doppelter_takt/`). Die Hoffnung
dahinter ist naheliegend – wenn jeder Befehl in Stufen zerfällt, sollte jede Stufe
kürzer und der Takt höher werden. Dieses Kapitel erzählt, was beim Einbau in den
echten Linux-SoC wirklich passiert ist. Es ist eine Lehrstunde darüber, dass
**„pipelined" nicht automatisch „schneller getaktet" heißt** – und wie man mit dem
nextpnr-Timing-Report systematisch herausfindet, *wo* es wirklich klemmt.

## S15.1 Warum überhaupt eine Pipeline?

Der Multi-Cycle-Kern braucht pro Befehl mehrere Takte (Fetch, Decode, Execute,
Memory, Writeback nacheinander). Eine Pipeline überlappt diese Phasen: Während
Befehl *n* in der MEM-Stufe steht, ist *n+1* in EX, *n+2* in ID usw. Im Idealfall
retiriert so **jeden Takt ein Befehl** (CPI → 1) statt alle 4–5 Takte einer.

Der hier gebaute Kern ist bewusst schlicht gehalten:

* **5 Stufen** IF/ID/EX/MEM/WB,
* **kein Forwarding**, sondern ein **Interlock-Stall**: hängt ein Befehl vom
  Ergebnis des direkt davor ab, schiebt die ID-Stufe eine „Blase" ein, bis der Wert
  im Registerfile steht,
* **präzise Page-Faults** in EX (die Sv32-Übersetzung passiert in *einem* EX-Takt,
  ein Fault wird exakt dem auslösenden Befehl zugeordnet),
* **dTLB** (16 Einträge, direkt abgebildet) + ein gemeinsamer Page-Table-Walker am
  Datenport.

> ⚠️ **Der fehlende Forwarding-Pfad kostet IPC, nicht Takt.** Ohne Forwarding
> erzeugt jede datenabhängige Befehlsfolge eine Interlock-Blase. Das drückt die
> *reale* Befehle-pro-Takt-Rate deutlich unter 1. Merke dir das – am Ende des
> Kapitels ist es der entscheidende Punkt.

## S15.2 Einbau ohne den produktiven Top anzufassen

Der Linux-SoC aus Band 2/3 (`soc_sdlinux_top.v`) instanziiert die CPU als Modul
`rv32ima_mmu_core` mit einer festen Portliste und einem **Ein-Port-Bus**
(`mem_valid`/`mem_ready`/`mem_addr`/…). Der Pipeline-Kern hat dagegen getrennte
Instruktions- und Datenanschlüsse und einen globalen `mem_wait`-Eingang zum
Einfrieren. Damit kein einziger Edit am erprobten Top nötig ist, gibt es zwei
Zwischenstücke:

1. **`soc_pipe_busadapter.v`** – serialisiert Fetch und Datenzugriff auf den einen
   physischen Port. Eine kleine FSM `S_DATA → S_FETCH → S_REL` setzt `mem_wait`,
   solange sie noch nicht beide Seiten bedient hat, und gibt den Kern im Zustand
   `S_REL` einen Schritt frei. AMO- und Page-Walk-Sequenzen (mehrere Buszugriffe)
   fallen dabei automatisch korrekt heraus.
2. **`soc_pipe_coreswap.v`** – ein Wrapper-Modul, das **exakt `rv32ima_mmu_core`
   heißt** und dieselbe Portliste trägt, innen aber (Pipeline-Kern + Adapter)
   verdrahtet. Baut man den SoC mit dieser Datei *statt* der originalen
   `rv32ima_mmu_core.v`, wird der Pipeline-Kern als **Drop-in** eingesetzt – der Top
   merkt nichts.

Die Gleichwertigkeit des `mem_wait`-Einfrierens ist in Simulation abgesichert:
`run_tests.sh` baut aus einem frischen Temp-Verzeichnis **12 Testbenches** und
erwartet überall „ALLE TESTS BESTANDEN":

```
== Kern-Funktionstests (RV32IMA + Zicsr + Sv32-MMU) ==
  a / m / csr / mmu / mmif        ==> bestanden
== SoC-Integration ==
  wait / soc(1port) / clint-irq / plic-irq / l1-sdram / l1-realsd / 2clk-cdc  ==> bestanden
== 12 bestanden, 0 fehlgeschlagen ==
```

> 💡 **„Baut sauber" ≠ „läuft".** Ein früherer Lauf meldete fälschlich Grün, weil
> `iverilog 2>/dev/null; vvp` nach einem Compile-Fehler ein *altes* `.vvp`
> wiederbenutzte. Lehre: Regressionen immer aus einem frischen, leeren Verzeichnis
> bauen – genau das macht `run_tests.sh`.

## S15.3 Die Überraschung: die Pipeline routet *langsamer*

Der Drop-in synthetisiert und routet den vollständigen Linux-SoC fehlerfrei und
packt ein flashbares Bitstream. Dann der erste gerouteten Timing-Report – und er
ist ernüchternd:

| Kern im vollen SoC | gerouteter `clk_cpu`-Fmax |
|---|---|
| Multi-Cycle (`rv32ima_mmu_core`) | ~68 MHz |
| **Pipeline, erste Fassung** | **44,41 MHz** |

Die Pipeline ist im vollen SoC also **langsamer** als der Multi-Cycle-Kern. Das
wirkt paradox, hat aber einen handfesten Grund, den der nextpnr-Report (`--freq`
bewusst hoch gesetzt, damit der Router den echten Deckel ausreizt) zeigt: Der
kritische Pfad liegt im **dTLB-Lookup in der EX-Stufe**.

```
data_va = idex_rv1 + idex_imm      ← 32-Bit-Carry-Kette
   → dti = data_va[15:12]
   → dt_hit  (dTLB-Tag-Vergleich, braucht data_va[31:12])
   → dt_perm / dt_adok  (Rechte- und A/D-Prüfung)
   → dt_usable → need_walk → ex_stall
   → Fan-out auf viele Register-Enables (idex_freeze, exmem_*, mdu_busy …)
```

Der Multi-Cycle-Kern verteilt die MMU-Übersetzung über **mehrere** Takte; die
Pipeline quetscht Adressrechnung, TLB-Lookup, Rechteprüfung *und* die
Walk-Entscheidung in **einen** EX-Takt. Genau diese Verdichtung – der eigentliche
Sinn einer Pipeline – macht den EX-Pfad hier zum Flaschenhals.

## S15.4 Erster Schnitt: die Adressrechnung eine Stufe vorziehen

Die sicherste, beweisbar neutrale Optimierung sitzt ganz vorn im Pfad: die
32-Bit-Addition `rs1 + imm`. Sie steht bisher in EX (nach dem ID/EX-Register), ihre
Operanden `rv1` und `imm` liegen aber schon in **ID** fest. Also berechnet man die
Lade-/Speicheradresse *eine Stufe früher* und registriert sie:

```verilog
reg [31:0] idex_data_va;   // in ID vorberechnete Lade/Speicher/AMO-Adresse
...
end else if (!idex_freeze) begin
    idex_rv1 <= rv1;  idex_imm <= imm;
    idex_data_va <= rv1 + imm;     // == idex_rv1 + idex_imm, aber Addition in ID
end
...
wire [31:0] data_va = idex_data_va;   // Alias -> alle Downstream-Nutzer unverändert
```

Der Trick mit dem **Alias** `data_va` ist wichtig: Weil `data_va` als Name bestehen
bleibt, ändert sich an *keiner* der sieben Nutzungsstellen (`dti`, `dt_hit`, `dt_pa`,
`mem_pa`, `ptw_startva`, `addr_ls`, …) etwas. Und die Transformation ist
**bit-identisch**: `idex_data_va` wird unter *denselben* Latch-Bedingungen geschrieben
wie `idex_rv1`/`idex_imm`, ist also in jedem Takt exakt `idex_rv1 + idex_imm`. Nur die
Addition wandert von EX nach ID – wo noch Luft ist. Alle 12 Tests bleiben grün (inklusive
`mmu`, das den heiklen Load-dann-Store-A/D-Walk abdeckt).

**Das Ergebnis, gemessen am vollen SoC:**

| | gerouteter `clk_cpu`-Fmax |
|---|---|
| vorher | 44,41 MHz |
| **nachher** | **50,21 MHz** (**+13 %**) |

Der Addierer *war* also im kritischen Pfad – und der dTLB-Lookup ist danach **nicht
mehr** der Limiter.

## S15.5 Die Decke wandert: der neue kritische Pfad

Statt eines einzelnen langen Addierers zeigt der Report jetzt einen **diffusen,
routing-dominierten Steuer-Cone** (gekürzt):

```
clk-to-q  Source idex_valid
 → exmem_alu  (ALU-SUM/COUT – die 32-Bit-ALU-Carry-Kette)
 → idex_reg_write → memwb_reg_write → idex_f3
 → mdu_busy      (MUL/DIV-Start-Logik)
 → ifault_pend   (Instruction-Page-Fault-Marke)
 → ptw_is_fetch  (läuft gerade ein Fetch-Walk?)
 → id_pc         (nächster Programmzähler / Redirect)
≈ 19,9 ns gesamt, davon ~7 ns reines Routing
Platzierung springt quer über den Die: (38,37)→(40,39)→(36,17)→(39,12)→(33,15)→(32,20)
```

Das ist **kein** einzelner zu langer Logikpfad mehr, sondern genau der
„viele-fast-gleich-lange-Pfade"-Effekt aus S14 – nur in der Pipeline-Variante: Die
EX-Stufe entscheidet in *einem* Takt über ALU-Ergebnis, Registerschreib-Freigabe,
MDU-Start, Fault- und Walk-Status *und* den nächsten PC (Branch/Trap-Redirect).
Diese hochfächernden Steuersignale zerrt der Platzierer über den halben Chip; die
Logiktiefe ist moderat (~10 LUT-Ebenen), aber das **Routing** macht die Länge.

> 🧭 **Warum ab hier Schluss mit einfachen Siegen ist.** Über 66 MHz zu kommen hieße
> jetzt, diesen Steuer-Cone aufzubrechen – z. B. die Branch-Resolution zu
> registrieren (kostet eine Pipeline-Blase pro Sprung) oder die Flush-/Trap-Logik
> umzubauen. Das sind echte Mikroarchitektur-Eingriffe in die *präzise*
> Fault-Behandlung, mit realem Korrektheitsrisiko und unsicherem Gewinn (der Pfad
> ist routing-, nicht logiktiefen-dominiert). Der Aufwand pro gewonnenem MHz steigt
> hier steil an – dieselbe ehrliche Grenze wie in S14, eine Ebene tiefer.

## S15.6 Ehrliche Bilanz: Takt ist nicht der Hebel

Die Zahlen nebeneinander entlarven die anfängliche Hoffnung:

| Kern | gerouteter Fmax | sicher fahrbarer Takt | reale Leistung |
|---|---|---|---|
| Multi-Cycle | ~68 MHz | 48 MHz | CPI hoch (mehrere Takte/Befehl) |
| Pipeline (optimiert) | 50,21 MHz | ~44 MHz | CPI ~1, aber Interlock-Blasen |

Der Pipeline-Kern gewinnt **nicht über den Takt** – im Gegenteil, sein Deckel liegt
*unter* dem des Multi-Cycle-Kerns, weil er so viel in den EX-Takt packt. Sein
Vorteil ist die **niedrigere CPI**. Und der größte noch ungehobene Leistungssprung
liegt deshalb *nicht* in mehr MHz, sondern in:

1. **Forwarding** – beseitigt die Interlock-Blasen, drückt CPI Richtung 1.
2. **Write-Back-Cache getrennt für I und D** – das 8-MB-SDRAM ist bei ~36 MHz die
   eigentliche Wand (S14); jeder Store trifft beim jetzigen Write-Through-L1 *sofort*
   den langsamen Speicher. Das reichlich vorhandene Block-RAM (~103 KB) ist das
   Kapital, mit dem man die SDRAM-Latenz versteckt.

Konkreter Nebengewinn, der sofort zählt: Der board-fertige Build fährt die CPU über
eine zweite rPLL bei **43,875 MHz** (`soc_sdram_sd_board_pipe.v`,
`IDIV_SEL 7 / FBDIV_SEL 12 / ODIV_SEL 16`, VCO 702 MHz). Beim alten Deckel von 44,41
war diese Frequenz hauchdünn (Marge 1,01 – riskant); durch die dTLB-Optimierung auf
50,21 ist die **Marge jetzt 1,14** – also von „riskant" auf „solide" gehoben. Das
SDRAM bleibt unabhängig bei 36 MHz. (Device-Tree-Falle wie immer: `timebase-` /
`clock-frequency` der DTB muss auf **43 875 000** stehen, der CLINT-`mtime` tickt in
der CPU-Domäne.)

> 🏁 **Die Lehre dieses Kapitels.** Eine Pipeline ist kein Takt-Turbo. Auf einem
> speichergebundenen System mit einer 36-MHz-SDRAM-Wand ist **Leistung = IPC × Takt**,
> und auf diesem Chip holt man mehr aus **IPC** (Forwarding, Caches) als aus der
> MHz-Jagd. Der Pipeline-Kern ist das richtige *Fundament* dafür – aber der nächste
> Schritt heißt Forwarding und Write-Back-Cache, nicht „noch ein paar MHz".

## S15.x – Forwarding: gebaut, gemessen, und eine unbequeme Wahrheit

Der letzte Abschnitt endete mit einer Prognose: Forwarding sei der breiteste Hebel.
Diese Prognose wurde eingelöst – und das Ergebnis ist lehrreicher als ein glatter
Erfolg, weil es *beide* Seiten der Gleichung „Leistung = IPC × Takt" sichtbar macht.

**Zuerst die Messung des Problems.** Ein Profiling-Zähler auf dem `stall`-Signal des
Kerns, laufen gelassen über eine vollständige INT8-CNN-Inferenz (der NPU-Benchmark aus
Band 3), zeigte: **97 276 von 216 128 Takten – fast die Hälfte – sind reine
Interlock-Blasen.** Nicht geschätzt, gezählt. Genau die Datenhazards, die eine Pipeline
*ohne* Forwarding mit Warten überbrückt.

**Dann der Umbau (Variante 2).** Statt für jede Abhängigkeit zu stallen, leitet der Kern
das Ergebnis aus den MEM- und WB-Stufen per Multiplexer direkt an die ALU-Eingänge vor.
Bewusst *nicht* für Speicher-Operationen: deren Adresse `rs1+imm` wird (aus einem früheren
Fmax-Trick) schon eine Stufe vorher in ID gerechnet, und dieser Pfad darf keinen zweiten
Mux bekommen. Lade-/Speicher-Befehle behalten deshalb den vollen Interlock; alles andere
forwardet.

**Ein Bug, der die Tücke der Mikroarchitektur zeigt.** Die erste Fassung bestand elf von
dreizehn Multiplikations-Tests – und fiel bei genau zweien: `MULH` und `REMovf`. Beides
der *zweite* Befehl einer Kette aus zwei mehrtaktigen Multiplizier-/Divisions-Befehlen.
Die Ursache war kein Forwarding-Fehler, sondern ein *Read-during-Write*: der lange MDU
davor hält den Konsumenten so lange fest, dass sein Operand genau in dem Takt ins
Registerfile zurückgeschrieben wird, in dem der Konsument ihn liest – er fängt den alten
Wert (0) ein, und der Erzeuger ist dann schon aus dem Forward-Fenster gelaufen. Bei
`REMovf` löste die 0 fälschlich den „Division-durch-Null"-Pfad aus. Die Lösung ist ein
klassischer *Write-first-Bypass* am Registerfile: schreibt die WB-Stufe das gerade
gelesene Register, liefere den neuen Wert statt des alten. Zwölf Benches grün, CNN
bit-genau – erst *nach* diesem Bypass.

**Der IPC-Gewinn ist real:** die CNN-Inferenz fällt von **216 128 auf 154 560 Takte
(−28,5 %)**, die Interlock-Blasen von 97 276 auf 33 404 (−66 %). Die Messung war richtig,
der Hebel war echt.

**Und jetzt die unbequeme Wahrheit – der Takt.** Die Erwartung war, dass Variante 2
*Fmax-neutral* bleibt, weil der Adress-Addierer ja in ID blieb. Das war **falsch**. Der
3:1-Multiplexer *vor* der 32-Bit-ALU – „nimm den Wert aus MEM, aus WB oder aus dem
Register" – wird zum neuen kritischen Pfad. Sauber gegengemessen am selben Prüfstand:

| Kern | geroutete Fmax | LUT4 |
|---|---|---|
| Interlock (ohne Forwarding) | **63,8 MHz** | 6025 |
| mit Forwarding (Variante 2) | **47,1 MHz** | 6277 |

Forwarding ist also *flächenbillig* (ganze 252 LUTs mehr), aber *timing-teuer* (−26 %).
Im vollen Linux-SoC fällt der CPU-Takt von **50,21 auf 38,47 MHz (−23 %)** – unter das
43,875-MHz-Board-Ziel. Damit ist die Unterscheidung „Variante 1 vs. 2" hinfällig: der
Mux kostet den Takt so oder so. Genau die Warnung, mit der Band 3 die Forwarding-Frage
überhaupt eröffnet hatte („ein benutzbarer Kern mit Forwarding zieht jede Pipeline auf
~70–75 MHz zurück"), bestätigt sich – nur eine Ebene tiefer.

**Die Bilanz, ehrlich gerechnet.** Durchsatz = Takt × (1/CPI):

$$\frac{38{,}47}{43{,}875}\times\frac{216\,128}{154\,560} \approx 0{,}88 \times 1{,}40 \approx \mathbf{+23\,\%}$$

Der CPI-Gewinn (−28,5 %) ist *größer* als der Taktverlust (−23 %), netto bleibt also ein
Plus von gut 15–23 % Durchsatz. Aber der Preis ist der Takt-Headroom: die CPU rückt von
ihren 43,875 MHz herunter in die Nähe der 36-MHz-SDRAM-Wand – genau der Abstand, den die
zwei Taktdomänen aus S14 erst geschaffen hatten, schmilzt.

> 🏁 **Die eigentliche Lehre.** „Leistung = IPC × Takt" ist keine Schönwetter-Formel, in
> der man einen Faktor gratis verbessert. Forwarding *kauft* IPC mit Takt. Auf diesem
> speichergebundenen System zahlt sich der Tausch knapp aus – aber nur, weil die halbe
> Laufzeit vorher in Blasen steckte. Wer den Spitzentakt braucht, nimmt den
> Interlock-Kern; wer Durchsatz braucht und mit einem niedrigeren CPU-Takt leben kann,
> nimmt das Forwarding. Es gibt hier kein „besser", es gibt eine **bewusste Wahl** – und
> die Kunst des Mikroarchitekten ist, sie *gemessen* zu treffen statt geraten.
