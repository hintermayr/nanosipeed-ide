# Kapitel 9 – Die A-Extension: Atomics (M3)

Meilenstein M3 ergänzt die **A-Extension** (Atomics). Datei: `rv32ima_core.v`.
Atomics sind der Schlüssel zu **Sperren (Locks)** und damit zu
Betriebssystemen und Mehrkern-Code.

## 9.1 Das Problem: gleichzeitige Zugriffe

Stell dir zwei Abläufe vor, die denselben Zähler erhöhen wollen:
```
   lade  Zähler   (z. B. 5)
   addiere 1      (= 6)
   speichere      (6)
```
Wenn beide zwischen „laden" und „speichern" unterbrochen werden, lesen beide 5,
rechnen 6, speichern 6 – obwohl das Ergebnis 7 sein müsste. Das ist eine **Race
Condition**. Betriebssysteme brauchen eine Hardware-Garantie, dass so eine
Lese-Ändere-Schreibe-Folge **unteilbar (atomar)** ist.

💡 **Hintergrund – auch bei einem Kern nötig?** Unser System hat nur *einen* Kern.
Trotzdem braucht Linux die A-Extension: Zum einen prüft es sie (`riscv,isa`), zum
anderen nutzt der Kernel Atomics für Synchronisation auch auf einem Kern (gegen
Interrupts). Ohne `A` würde glibc/der Kernel gar nicht erst laufen.

## 9.2 Die zwei Mechanismen der A-Extension

**1. LR/SC – Load-Reserved / Store-Conditional.** Ein Paar:
- `LR.W addr` – lädt ein Wort **und** merkt sich eine „Reservierung" auf diese
  Adresse.
- `SC.W addr, wert` – speichert **nur**, wenn die Reservierung noch gilt (niemand
  hat die Adresse zwischenzeitlich angefasst). Erfolg → schreibt und liefert 0,
  Misserfolg → schreibt nicht und liefert 1.

Damit baut man beliebige atomare Operationen: LR, rechnen, SC; bei Misserfolg
wiederholen.

**2. AMO – Atomic Memory Operations.** Fertige Lese-Ändere-Schreibe-Befehle in
einem Rutsch:
`AMOSWAP, AMOADD, AMOXOR, AMOAND, AMOOR, AMOMIN, AMOMAX, AMOMINU, AMOMAXU`. Jeder
liest den alten Wert, verknüpft ihn mit dem Operanden, schreibt das Ergebnis zurück
und liefert den **alten** Wert – alles atomar.

## 9.3 Umsetzung in Hardware: Lese-Ändere-Schreibe über States

Ein AMO ist in unserem mehrzykligen Kern eine kleine Sequenz. Dafür gibt es neue
Zustände:
```
   S_AMO_LD  → altes Wort aus dem Speicher laden
   S_AMO_ST  → neuen Wert berechnen und zurückschreiben
```

📐 **Diagramm – ein AMOADD:**

```mermaid
stateDiagram-v2
    S_EXEC --> S_AMO_LD: AMO-Befehl erkannt
    S_AMO_LD --> S_AMO_ST: altes Wort geladen,<br/>neuer Wert = alt + rs2
    S_AMO_ST --> S_FETCH: zurückgeschrieben,<br/>rd = altes Wort
```

Die Verknüpfung (add/xor/min/…) erledigt eine kleine Funktion:
```verilog
function [31:0] amo_compute(input [4:0] op, input [31:0] alt, input [31:0] arg);
    case (op)
        AMOADD : amo_compute = alt + arg;
        AMOSWAP: amo_compute = arg;
        AMOXOR : amo_compute = alt ^ arg;
        AMOAND : amo_compute = alt & arg;
        AMOOR  : amo_compute = alt | arg;
        AMOMIN : amo_compute = ($signed(alt) < $signed(arg)) ? alt : arg;
        // ... max, minu, maxu ...
    endcase
endfunction
```

## 9.4 Eine fiese Timing-Falle (real getroffen)

⚠️ **Falle.** Beim AMO muss der *neue* Wert berechnet sein, **bevor** der
Schreib-Zustand die Daten auf den Bus legt. Im ersten Versuch wurde der neue Wert
aus einem Registerwert berechnet, der zu diesem Zeitpunkt noch den *alten* Inhalt
hatte → es wurde der falsche Wert geschrieben. Lösung: Den neuen Wert aus dem
**frisch geladenen** `mem_rdata` berechnen und *im selben Takt* in `mem_wdata`
ablegen, in dem der Ladezustand die Daten liefert. Solche „Ein-Takt-zu-früh/zu-
spät"-Fehler sind typisch für mehrzyklige Designs – und ein starkes Argument für
die Simulation, in der man jedes Signal pro Takt sieht.

## 9.5 LR/SC: die Reservierung

Für LR/SC merkt sich der Kern eine **Reservierungsadresse** in einem Register:
```verilog
reg reservation_valid;
reg [31:0] reservation_addr;
```
- `LR.W`: lädt das Wort, setzt `reservation_valid=1`, `reservation_addr=addr`.
- `SC.W`: prüft, ob die Reservierung noch für diese Adresse gilt. Wenn ja →
  schreiben, `rd=0`; wenn nein → nicht schreiben, `rd=1`. Danach Reservierung
  löschen.

In einem Einzelkern-System ohne echte Nebenläufigkeit ist die Reservierung meist
erfolgreich – aber die korrekte Semantik (inkl. Löschen bei anderen Zugriffen)
muss trotzdem stimmen, sonst scheitern Kernel-Sperren subtil.

## 9.6 Verifikation: selbstprüfend, 10/10

Ab M3 wechseln wir von „differenziell gegen PicoRV32" zu **selbstprüfenden** Tests
(PicoRV32 hat keine A-Extension zum Vergleichen). Das Testprogramm
(`test_atomic.c`) führt jeden AMO und LR/SC-Fall aus und prüft das Ergebnis selbst:
```
   swap, add, xor, and, or, min, max, minu, maxu  (je ein Test)
   + ein LR/SC-Paar
   = 10 Prüfungen  →  "PASS 10/10"
```

🔧 **Praxis:**
```bash
./sim_m3.sh      # erwartet: PASS 10/10
```

## 9.7 Zusammenfassung

- M3 ergänzt die **A-Extension**: **LR/SC** (Reservierung) und **AMO\*** (atomare
  Lese-Ändere-Schreibe-Befehle).
- AMOs laufen über die Zustände **S_AMO_LD → S_AMO_ST**; die Verknüpfung macht
  `amo_compute`.
- **Timing-Falle:** der neue Wert muss aus dem *frisch geladenen* Datum berechnet
  werden – ein Takt Versatz = falscher Wert.
- **LR/SC** nutzt eine Reservierungsadresse mit korrekter Lösch-Semantik.
- Verifiziert **selbstprüfend: 10/10**.
- `A` ist Pflicht für Linux – auch auf einem Einzelkern.

Damit ist die reine Rechen-ISA (IMA) komplett. Jetzt kommt die Betriebssystem-
Seite: **Privilegien, CSRs und Traps** – der größte Schritt Richtung Linux.

---

*Weiter mit [Kapitel 10 – Privilegien, CSRs & Traps (M4)](10-privilegien-csr-traps.md).*
