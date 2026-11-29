# Kapitel 13 – SDRAM: Physik und Controller (M7 / M9b.2)

Der Prozessor braucht **Hauptspeicher** – und zwar mehr als die paar KB On-Chip-
BRAM. Das Board hat 8 MB **SDRAM**, aber SDRAM ist kein simpler Speicher: Es hat
eine eigene „Sprache" aus Kommandos und Timing. Dieses Kapitel erklärt, wie SDRAM
*physisch* funktioniert und wie unser selbst gebauter **Controller** (`sdram.v` /
`sdram32.v`) es bedient.

## 13.1 Was ist SDRAM – und warum ist es kompliziert?

**DRAM** (Dynamic RAM) speichert jedes Bit als **Ladung in einem winzigen
Kondensator**. Das ist extrem kompakt (daher die 8 MB), hat aber zwei Konsequenzen:

1. **Die Ladung verrinnt.** Jede Zelle muss regelmäßig **aufgefrischt** werden
   (Refresh), sonst „vergisst" sie ihr Bit – tausende Male pro Sekunde.
2. **Zugriff ist indirekt.** Die Zellen sind in einem Gitter aus **Zeilen (Rows)**
   und **Spalten (Columns)** organisiert. Man muss erst eine ganze Zeile „öffnen"
   (ins Zwischenregister laden), dann eine Spalte lesen/schreiben, dann die Zeile
   wieder „schließen".

**SDRAM** (Synchronous DRAM) macht das Ganze **taktsynchron**: Alle Kommandos laufen
im Takt. Unser Controller muss diese Kommando-Choreografie korrekt erzeugen.

📐 **Diagramm – das Zeilen/Spalten-Gitter:**

```
                Spalten (Columns) 0 1 2 3 ...
              ┌─────────────────────────────┐
   Zeile 0 →  │ · · · · · · · · · · · · · · │
   Zeile 1 →  │ · · · · · · · · · · · · · · │   jede Zelle = 1 Kondensator
   Zeile 2 →  │ · · ▓ · · · · · · · · · · · │   (▓ = das adressierte Bit)
     ...       │ ...                          │
              └─────────────────────────────┘
   Zugriff: 1. ACTIVE (Zeile öffnen) → 2. READ/WRITE (Spalte) → 3. PRECHARGE (schließen)
```

Ein SDRAM ist zusätzlich in mehrere **Bänke** unterteilt (unser Die: 4 Bänke). Jede
Bank hat ihr eigenes Zeilenregister, kann also unabhängig eine Zeile offen halten.
Die vollständige physische Adresse ist deshalb ein Tripel aus **Bank · Zeile ·
Spalte** – und genau in dieser Aufteilung zerlegt der Controller die Wortadresse,
die er von der CPU-Seite bekommt.

## 13.2 Die SDRAM-Kommandos

Ein SDRAM versteht eine Handvoll Kommandos, die über die Steuerleitungen
(`ras`, `cas`, `we`) kodiert werden:

| Kommando | `ras` | `cas` | `we` | Zweck |
|----------|-------|-------|------|-------|
| `ACTIVE` | 0 | 1 | 1 | eine Zeile öffnen (Bank + Row anlegen) |
| `READ` | 1 | 0 | 1 | eine Spalte lesen |
| `WRITE` | 1 | 0 | 0 | eine Spalte schreiben |
| `PRECHARGE` | 0 | 1 | 0 | die Zeile schließen |
| `AUTO REFRESH` | 0 | 0 | 1 | alle Zellen auffrischen |
| `MODE REGISTER SET` | 0 | 0 | 0 | Betriebsparameter einstellen (z. B. CAS-Latenz) |
| `NOP` | 1 | 1 | 1 | nichts tun (Takt überbrücken) |

Dazu gibt es **Timing-Regeln**: Nach `ACTIVE` muss man `T_RCD` Takte warten, bevor
man lesen darf; nach `READ` kommen die Daten erst `CL` (CAS-Latenz) Takte später;
usw. Hält man ein Timing nicht ein, liefert das SDRAM Müll.

## 13.3 Unsere Politik: Closed-Page mit Auto-Precharge

Es gibt verschiedene Strategien, wie ein Controller die Zeilen verwaltet. Wir
wählen die einfachste korrekte: **Closed-Page mit Auto-Precharge**. Pro Zugriff:
```
   ACTIVE (Zeile öffnen) → READ/WRITE (mit Auto-Precharge-Flag) → fertig
```
Das Auto-Precharge-Flag (Adressbit A10) schließt die Zeile *automatisch* nach dem
Zugriff. Vorteil: keine Buchhaltung über offene Zeilen. Nachteil: etwas langsamer
(jeder Zugriff öffnet neu). Für Einfachheit und Korrektheit die richtige Wahl.

Die Alternative wäre **Open-Page**: die Zeile offen lassen und bei einem Folgezugriff
auf dieselbe Zeile das `ACTIVE` sparen. Das ist schneller bei lokalen Zugriffen, aber
man muss buchführen, *welche* Zeile in *welcher* Bank gerade offen ist, und sie vor
einem Zugriff auf eine andere Zeile erst schließen. Diese Buchhaltung ist genau die
Fehlerquelle, die wir uns bewusst sparen.

## 13.4 Die Initialisierung

SDRAM muss nach dem Einschalten eine **Init-Sequenz** durchlaufen, sonst arbeitet
es nicht:
```
   warten (~100 µs) → PRECHARGE ALL → 8× AUTO REFRESH → MODE REGISTER SET
```
Erst danach ist es betriebsbereit. Unser Controller macht das in einer FSM mit den
Zuständen `S_INIT0 … S_WMRS`. Der Sinn der Schritte: Die ~100 µs Wartezeit gibt der
internen Spannungsreferenz Zeit, sich zu stabilisieren; `PRECHARGE ALL` bringt alle
Bänke in einen definierten (geschlossenen) Zustand; die 8 Refreshes „wecken" alle
Zeilen; und das `MODE REGISTER SET` schreibt einmalig die Betriebsparameter –
vor allem die **CAS-Latenz** und den **Burst-Modus** –, nach denen sich das SDRAM
fortan richtet.

## 13.5 Der Controller als Zustandsmaschine

Der Betrieb ist – wie alles hier – eine FSM. Vereinfacht:

```mermaid
stateDiagram-v2
    [*] --> Init: PRECHARGE/REFRESH/MRS
    Init --> S_IDLE
    S_IDLE --> S_ACT: Anfrage da (req)
    S_IDLE --> Refresh: Refresh fällig
    S_ACT --> S_WRCD: ACTIVE, warte T_RCD
    S_WRCD --> Lesen: READ, warte CL
    S_WRCD --> Schreiben: WRITE
    Lesen --> S_IDLE: Daten übernommen
    Schreiben --> S_IDLE
    Refresh --> S_IDLE
```

Dazu läuft ein **Refresh-Timer** mit: Alle ~7,8 µs muss ein AUTO REFRESH
eingeschoben werden – auch mitten im Betrieb. Der Controller priorisiert das
(sonst gehen Daten verloren).

## 13.6 Der Ablauf einer Transaktion Schritt für Schritt

Ein einzelner Lese- oder Schreibzugriff ist eine kleine Kommando-Kette, bei der
jeder Pfeil für eine feste Zahl von Takten steht. So läuft er ab:

```mermaid
flowchart TB
  IDLE["Leerlauf · Bank Zeile Spalte aus der Wortadresse"] --> ACT["ACTIVE · Zeile oeffnen"]
  ACT -->|warte T_RCD Takte| RW["READ oder WRITE · Spalte mit A10 Auto-Precharge"]
  RW -->|Lesen · warte CL Takte| DAT["Lesedaten gueltig · rdata uebernehmen"]
  RW -->|Schreiben · wdata und DQM im selben Takt| WOK["Schreibdaten uebernommen"]
  DAT --> PRE["Auto-Precharge schliesst Zeile · warte T_RP"]
  WOK --> PRE
  PRE --> IDLE
```

Der wesentliche Unterschied zwischen Lesen und Schreiben: Beim **Schreiben** liegen
die Daten (`wdata`) und die Byte-Maske (`DQM`) **gleichzeitig** mit dem WRITE-Kommando
an. Beim **Lesen** dagegen erscheinen die Daten erst `CL` Takte *nach* dem READ-
Kommando – der Controller muss also die passende Zahl Takte warten, bevor er `rdata`
übernimmt. Genau hier liegt die häufigste Timing-Falle: eine zu früh abgetastete
Lesedatenleitung liefert noch den alten oder einen undefinierten Wert.

Parallel dazu läuft die **Refresh-Schleife**, die sich notfalls vor jede neue
Transaktion drängelt:

```mermaid
flowchart LR
  RUN["Normaler Betrieb"] --> TMR["Refresh-Zaehler laeuft · Grenze etwa 7800 ns"]
  TMR -->|Grenze erreicht| REQ["Refresh faellig · hoechste Prioritaet"]
  REQ --> AR["AUTO REFRESH · alle Zellen aufgefrischt · warte T_RC"]
  AR --> ZERO["Zaehler zuruecksetzen"]
  ZERO --> RUN
```

## 13.7 Timing: die wichtigsten Latenzen

Jeder Pfeil in den Diagrammen oben entspricht einer festen Wartezeit, die im
Datenblatt in Nanosekunden steht und die der Controller in **Takte** umrechnet (bei
27 MHz dauert ein Takt rund 37 ns). Die zentralen Größen:

| Parameter | Bedeutung | typisch |
|-----------|-----------|---------|
| `T_RCD` | RAS-zu-CAS-Verzögerung: von `ACTIVE` bis man lesen/schreiben darf | 2–3 Takte |
| `CL` | CAS-Latenz: von `READ` bis die Lesedaten gültig sind | 2–3 Takte |
| `T_RP` | Row Precharge: von `PRECHARGE` bis die Bank wieder frei ist | 2–3 Takte |
| `T_RC` | Row Cycle: minimaler Abstand zweier `ACTIVE`/`AUTO REFRESH` derselben Bank | ~mehrere Takte |
| `T_REFI` | Refresh-Intervall: nach dieser Zeit muss ein Refresh kommen | ~7,8 µs |

Die goldene Regel: Lieber einen Takt **zu viel** warten als einen zu wenig. Ein zu
früh gesendetes Kommando verletzt das Timing und liefert stillschweigend falsche
Daten – ein zu spätes kostet nur ein wenig Geschwindigkeit. Der Controller rundet
die Datenblattzeiten deshalb immer auf die nächste ganze Taktzahl **auf**.

## 13.8 Die Nutzerseite: ein einfacher req/ready-Bus

Nach außen (zur CPU-Seite) bietet der Controller einen einfachen Bus:
```
   req   → "ich will einen Zugriff"
   we    → schreiben (1) oder lesen (0)
   addr  → Wortadresse (Bank/Zeile/Spalte)
   wdata → Daten zum Schreiben
   ready ← "fertig" (1 Takt; bei Lesen ist rdata jetzt gültig)
   rdata ← gelesene Daten
```

⚠️ **Falle (real, kniffelig).** Zwischen zwei Zugriffen muss `req` kurz auf 0
gehen, damit der Controller den nächsten als *neue* Anfrage erkennt. Ein erster
Entwurf verklemmte bei direkt aufeinanderfolgenden Lesezugriffen (Deadlock). Lösung:
ein `armed`-Flag, das immer gesetzt wird, sobald `req` low ist; der IDLE-Zustand
akzeptiert nur `req && armed`. Dieser Fehler wurde durch Signal-für-Signal-
Verfolgung in der Simulation gefunden.

## 13.9 Das Verhaltensmodell – verifizieren ohne echtes SDRAM

Echtes SDRAM gibt es in der Simulation nicht. Darum schrieben wir ein **Verhaltens-
modell** (`sdram_model.v`): ein vereinfachtes Verilog-Modul, das die SDRAM-Kommandos
dekodiert, Daten in einem Array speichert und die Lesedaten mit korrekter CAS-Latenz
treibt. Gegen dieses Modell prüft die Testbench den Controller: **26/26** Zugriffe
über Bänke, Zeilen, Spalten und Auto-Refresh – alle korrekt.

🔧 **Praxis:**
```bash
./sim_m7.sh      # erwartet: PASS 26/26
```

## 13.10 Von 16 auf 32 Bit – der echte GW2AR-Die (M9b.2)

Der *erste* Controller (M7) war 16 Bit breit. Beim Blick aufs echte eingebettete
SDRAM des GW2AR stellte sich heraus: Es ist **32 Bit breit** (2 M × 32, 4 Bänke).
Darum entstand `sdram32.v` – dieselbe Logik, aber mit 32-Bit-Datenpfad und **4
DQM-Byte-Masken**.

💡 **Hintergrund – DQM und byte-genaues Schreiben.** Will man nur *ein* Byte
schreiben (`SB`), die anderen drei aber unverändert lassen, nutzt man die
**DQM-Masken** (Data Mask): Je Byte sagt ein DQM-Bit „dieses Byte nicht schreiben".
Der Controller setzt `DQM = ~wstrb` (die invertierte Byte-Maske der CPU). Dadurch
entfällt eine frühere Krücke (eine 32↔16-Brücke mit Read-Modify-Write): Ein
32-Bit-Buszugriff der CPU = genau ein 32-Bit-SDRAM-Zugriff. Verifiziert: **25/25**.

Ein Zahlenbeispiel: Ein `SB` (Store Byte) auf das zweitunterste Byte liefert die
CPU-Byte-Maske `wstrb = 0b0010`. Der Controller invertiert sie zu
`DQM = 0b1101` – die drei Einsen sperren Byte 0, 2 und 3, nur Byte 1 wird
tatsächlich ins SDRAM geschrieben. Ohne DQM müsste man erst die ganzen 32 Bit lesen,
ein Byte ändern und alles zurückschreiben (Read-Modify-Write) – deutlich langsamer
und fehleranfälliger.

## 13.11 Der Takt: PLL mit Phasenverschiebung

SDRAM braucht einen sauberen Takt und richtige **Phasenlage**, damit die Lesedaten
in der Mitte ihres gültigen Fensters abgetastet werden. Dafür erzeugt eine **PLL**
(Phase-Locked Loop, ein Taktvervielfacher im FPGA) aus den 27 MHz Eingangstakt
zwei Takte: den Systemtakt und einen **um 180° phasenverschobenen** SDRAM-Takt
(`O_sdram_clk`).

Warum gerade 180°? Das SDRAM soll seine Daten dann stabil anliegen haben, wenn der
FPGA sie abtastet. Verschiebt man den SDRAM-Takt um eine halbe Periode gegen den
Systemtakt, fällt die aktive Taktflanke des SDRAM genau in die „ruhige Mitte" des
Datenfensters, das der FPGA sieht – und umgekehrt. So vermeidet man, dass man direkt
auf einer Signalflanke abtastet, wo der Wert noch wechselt.

⚠️ **Falle (real, gowin_pack).** Die PLL hat einen internen VCO (voltage-controlled
oscillator), der zwischen **500 und 1250 MHz** liegen muss. Formel:
`VCO = 27 MHz × ODIV_SEL`. Für 27 MHz Ausgang mit `ODIV_SEL=16` wäre VCO = 432 MHz –
**zu niedrig**, gowin_pack bricht ab. Mit `ODIV_SEL=32` → VCO = 864 MHz, gültig,
Ausgang weiterhin 27 MHz. Eine klassische „Zahl liegt knapp außerhalb"-Falle.

## 13.12 Am Board bestätigt

Das eingebettete SDRAM lässt sich nicht simulieren (kein Die-Modell). Der Beweis
kam auf echter Hardware: Ein Selbsttest schrieb Muster über verschiedene
Bänke/Zeilen und las sie zurück. Die UART meldete: **„SDRAM OK: alle Muster korrekt
zurückgelesen."** CAS-Latenz und Taktphase stimmten auf Anhieb. Damit laufen eigener
Kern + eigener SDRAM-Controller mit vollen 8 MB auf echtem Silizium.

## 13.13 Zusammenfassung

- **SDRAM** speichert Bits als Kondensatorladung in einem **Zeilen/Spalten-Gitter**
  (mit mehreren **Bänken**) – braucht **Refresh** und eine **Kommando-Choreografie**
  (ACTIVE/READ/WRITE/PRECHARGE).
- Unser Controller fährt **Closed-Page mit Auto-Precharge**, inklusive Init und
  periodischem Refresh, als **FSM**.
- Eine Transaktion ist eine Kette **ACTIVE → READ/WRITE → Auto-Precharge** mit festen
  Wartezeiten (`T_RCD`, `CL`, `T_RP`); der Refresh drängelt sich alle ~7,8 µs vor.
- Nutzerseite: einfacher **req/ready-Bus**; das `armed`-Flag löst eine Deadlock-
  Falle.
- Verifiziert gegen ein **Verhaltensmodell** (26/26 bzw. 25/25).
- Der echte Die ist **32 Bit** breit; **DQM-Masken** erlauben byte-genaues
  Schreiben.
- Eine **PLL** liefert den um 180° phasenverschobenen SDRAM-Takt (VCO-Falle!).
- **Am Board bestätigt:** 8 MB funktionieren.

Jetzt haben wir alle Bausteine. Im nächsten Kapitel fügen wir sie zu einem
**System-on-Chip** zusammen.

---

*Weiter mit [Kapitel 14 – Der SoC-Top und die Bus-Fabric (M9a)](14-soc-top.md).*
