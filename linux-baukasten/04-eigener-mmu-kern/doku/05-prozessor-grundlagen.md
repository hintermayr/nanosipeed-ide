# Kapitel 5 – Wie ein Prozessor funktioniert

Bevor wir unseren RISC-V bauen, klären wir das allgemeine Prinzip: Was *ist* ein
Prozessor, und wie führt er Befehle aus? Dieses Kapitel ist Hintergrund – wer
Rechnerarchitektur kennt, springt zu [Kapitel 6](06-riscv-isa.md).

## 5.1 Die Grundidee: Befehle aus dem Speicher abarbeiten

Ein Prozessor (CPU) ist eine Maschine, die **eine Liste von Befehlen** abarbeitet.
Die Befehle liegen als Zahlen im **Speicher**. Die CPU merkt sich mit dem
**Programmzähler (PC, Program Counter)**, *wo* im Speicher der nächste Befehl
steht. Die ewige Schleife lautet:

```
   1. Hole den Befehl, auf den der PC zeigt       (FETCH)
   2. Entschlüssle, was er bedeutet                (DECODE)
   3. Führe ihn aus                                (EXECUTE)
   4. Setze den PC auf den nächsten Befehl
   → zurück zu 1.
```

Diese Schleife – **Fetch, Decode, Execute** – ist das Herz *jeder* CPU, vom
kleinsten Mikrocontroller bis zum Server-Prozessor. Unser Kern tut nichts anderes.

📐 **Diagramm – die Grundschleife:**

```mermaid
graph LR
  F["FETCH<br/>Befehl @PC holen"] --> D["DECODE<br/>entschlüsseln"]
  D --> E["EXECUTE<br/>ausführen"]
  E --> U["PC = PC + 4"]
  U --> F
```

## 5.2 Register: der Schreibtisch der CPU

Rechnen direkt im Hauptspeicher wäre langsam. Darum hat die CPU einen kleinen Satz
sehr schneller Speicherplätze: die **Register**. RISC-V (32-Bit) hat **32
Register** à 32 Bit, genannt `x0` bis `x31`. Sie sind der „Schreibtisch": Fast
alle Befehle rechnen mit Registern.

- `x0` ist eine Besonderheit: Es ist **fest 0** und lässt sich nicht ändern. Das
  ist ein cleverer Trick (z. B. „kopiere `x5` nach `x6`" = „addiere `x5` + `x0`").
- Die übrigen 31 Register sind frei nutzbar. Software gibt ihnen Rollen und Namen
  (z. B. `sp` = Stapelzeiger, `ra` = Rücksprungadresse, `a0`–`a7` = Argumente) –
  das ist die **ABI** (Application Binary Interface), eine Konvention, keine
  Hardware-Eigenschaft.

In Verilog ist die Registerdatei einfach ein kleines Array:
```verilog
reg [31:0] regs [0:31];     // 32 Register à 32 Bit
```

## 5.3 Die ALU: das Rechenwerk

Das Rechnen selbst erledigt die **ALU** (Arithmetic Logic Unit). Sie bekommt zwei
Zahlen und eine Operation (addieren, subtrahieren, UND, ODER, schieben,
vergleichen …) und liefert ein Ergebnis. In Verilog ist das oft nur ein großer
`case`:
```verilog
case (operation)
  ADD: ergebnis = a + b;
  SUB: ergebnis = a - b;
  AND: ergebnis = a & b;
  OR : ergebnis = a | b;
  // ... Schieben, Vergleichen ...
endcase
```
Die ALU ist **kombinatorisch** (keine Takte): Ergebnis folgt sofort den Eingängen.

## 5.4 Der Speicherbus: Reden mit der Außenwelt

Die CPU muss Befehle holen und Daten laden/speichern. Dafür hat sie einen
**Speicherbus** – ein Bündel Signale, über das sie mit RAM und Peripherie spricht.
Unser Kern nutzt einen einfachen Bus im Stil von PicoRV32:

| Signal | Richtung | Bedeutung |
|--------|----------|-----------|
| `mem_valid` | CPU → | „Ich will jetzt einen Zugriff" |
| `mem_addr` | CPU → | die Adresse (32 Bit) |
| `mem_wdata` | CPU → | zu schreibende Daten |
| `mem_wstrb` | CPU → | welche Bytes schreiben (0 = Lesen) |
| `mem_ready` | → CPU | „Zugriff fertig" (vom Speicher) |
| `mem_rdata` | → CPU | gelesene Daten |

Der Ablauf (ein **Handshake**): Die CPU legt Adresse an und setzt `mem_valid=1`.
Der Speicher (oder die Peripherie) erledigt den Zugriff und meldet `mem_ready=1`,
mit den Daten in `mem_rdata`. Die CPU übernimmt und macht weiter.

📐 **Diagramm – ein Lesezugriff:**

```
  Takt    1     2     3
  valid   ▔▔▔▔▔▔▔▔▔▔▔╲___
  addr    ⟨  0x1000       ⟩
  ready   ______▔▔▔▔╲_____   ← Speicher braucht hier 1 Takt
  rdata   ──────⟨ 0x42 ⟩──   ← gültig, wenn ready=1
```

💡 **Hintergrund – warum ein Handshake?** Nicht jeder Zugriff ist gleich schnell.
Das Boot-RAM antwortet in 1 Takt, das SDRAM braucht viele Takte (Zeile öffnen,
Spalte lesen …). Der `ready`-Handshake lässt die CPU **warten**, bis die Daten da
sind – egal wie lange das dauert. So funktioniert dieselbe CPU mit schnellem und
langsamem Speicher.

## 5.5 Mehrzyklen vs. Pipeline

Es gibt zwei Grundarchitekturen, wie man Fetch/Decode/Execute in Hardware gießt:

- **Mehrzyklen (multi-cycle):** Ein Befehl durchläuft *nacheinander* mehrere
  Zustände (Takte). Einfach zu bauen, aber je Befehl mehrere Takte → langsamer.
- **Pipeline:** Mehrere Befehle werden *überlappend* bearbeitet (wie ein Fließband:
  während Befehl 1 ausgeführt wird, wird Befehl 2 dekodiert und Befehl 3 geholt).
  Schneller (idealerweise 1 Befehl/Takt), aber deutlich komplexer (Datenabhängig-
  keiten, Sprünge …).

**Unser Kern ist mehrzyklig.** Das ist bewusst: Einfachheit und Korrektheit gehen
vor Geschwindigkeit. Jeder Befehl braucht einige Takte, die CPU läuft mit 27 MHz.
Für Linux ist das langsam (der Boot dauert Minuten), aber es *funktioniert* und ist
überschaubar. Eine Pipeline wäre ein eigenes, großes Projekt (siehe Ausblick,
[Kapitel 21](21-debugging-ausblick.md)).

📐 **Diagramm – der Unterschied:**

```
  Mehrzyklen:   [F D E]      [F D E]      [F D E]
                 Befehl1      Befehl2      Befehl3     (nacheinander)

  Pipeline:     [F][D][E]
                   [F][D][E]
                      [F][D][E]                        (überlappend)
```

## 5.6 Was die CPU noch braucht: Sprünge, Ausnahmen, Privilegien

Die Grundschleife „PC+4" reicht für geradlinige Programme. Echte Software braucht
mehr:

- **Sprünge (branches/jumps):** Der PC wird nicht auf PC+4, sondern auf eine
  andere Adresse gesetzt (für Schleifen, Funktionen, Bedingungen).
- **Ausnahmen & Interrupts (Traps):** Etwas Unerwartetes passiert (illegaler
  Befehl, Seitenfehler) oder etwas Äußeres meldet sich (Timer, Taste). Die CPU
  springt in einen **Handler** und kehrt danach zurück. Dafür gibt es eigene
  Register (CSRs) und Mechanismen (siehe [Kapitel 10](10-privilegien-csr-traps.md)).
- **Privileg-Ebenen (M/S/U):** Betriebssysteme brauchen Schutz: Der Kernel darf
  mehr als ein Nutzerprogramm. RISC-V hat dafür drei Ebenen (Machine, Supervisor,
  User). Mehr dazu ebenfalls in Kapitel 10.
- **Virtueller Speicher (MMU):** Damit jeder Prozess seinen eigenen, geschützten
  Adressraum hat, übersetzt eine **Memory Management Unit** virtuelle in physische
  Adressen (siehe [Kapitel 11](11-mmu-sv32.md)).

All das baut unser Kern Schritt für Schritt auf – genau das sind die Meilensteine
M1 bis M5.

## 5.7 Wie viel Hardware ist eine CPU?

Erstaunlich wenig, im Kern: eine Registerdatei (32 DFF-Gruppen), eine ALU (ein
paar hundert LUTs), ein PC-Register, eine FSM für die Zustände, und die
Dekodierlogik. Unser kompletter Kern – mit M, A, CSRs, Traps *und* MMU – braucht
nur etwa **5.600 LUT4**. Das zeigt: Ein Prozessor ist kein Hexenwerk, sondern eine
überschaubare, gut strukturierte Zustandsmaschine. Die Kunst liegt im **Detail und
in der Korrektheit**, nicht in schierer Größe.

## 5.8 Zusammenfassung

- Eine CPU arbeitet ewig die Schleife **Fetch – Decode – Execute** ab, geführt vom
  **Programmzähler (PC)**.
- **32 Register** (`x0`=0) sind der schnelle Schreibtisch; die **ALU** rechnet.
- Über einen **Speicherbus mit `ready`-Handshake** redet die CPU mit RAM und
  Peripherie – schnell oder langsam, egal.
- Unser Kern ist **mehrzyklig** (einfach, korrekt, 27 MHz) statt gepipelined.
- Für echte Software kommen **Sprünge, Traps, Privilegien und MMU** hinzu – die
  Meilensteine M1–M5.
- Eine vollständige CPU ist überraschend kompakt (~5.600 LUT4).

Jetzt fehlt nur noch, *welche* Befehle unsere CPU genau verstehen soll. Das legt
die **RISC-V-Architektur** fest – das Thema des nächsten Kapitels.

---

*Weiter mit [Kapitel 6 – Die RISC-V-Architektur im Detail](06-riscv-isa.md).*
