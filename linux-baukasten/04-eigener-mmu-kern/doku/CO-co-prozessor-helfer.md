# CO – Variante 3: Ein Co-Prozessor (zweiter Kern als Helfer)

Kapitel MC hat gezeigt, dass ein zweiter Kern als **gleichberechtigter SMP-Hart**
aufs FPGA passt. Das ist nicht der einzige Weg, einen zweiten Kern zu nutzen. Dieses
Kapitel baut die **asymmetrische** Variante: ein zweiter rv32i-Kern als **dedizierter
Helfer** – ein *Co-Prozessor*, dem die Haupt-CPU (die unter Linux läuft) Aufträge gibt
und dessen Ergebnis sie abholt. Kein gemeinsames Betriebssystem, kein Arbiter, keine
Cache-Kohärenz: der Helfer hat seinen eigenen Code, rechnet eigenständig und meldet sich
über eine **Mailbox**. Die Daten reichen beide über einen **gemeinsamen Speicher**
(*shared memory*) hin und her.

> Warum asymmetrisch statt SMP? Weil der Zweck ein anderer ist. SMP will *mehr vom
> Gleichen* (zwei Linux-fähige Kerne, die sich die Last teilen). Der Co-Prozessor will
> *etwas Spezielles auslagern*: eine enge Rechenschleife, einen Hash, eine Prüfsumme –
> ohne dass die Haupt-CPU dabei blockiert. Genau so arbeiten in echter Hardware eine
> GPU, ein Krypto-Beschleuniger oder der „Sensor-Hub" neben dem Hauptprozessor.

---

## CO.1 Die zwei Kanäle: Signalisierung und Daten

Ein Beschleuniger braucht zwei getrennte Dinge, und es lohnt sich, sie sauber zu trennen:

1. **Signalisierung** – „Es liegt ein Auftrag an" / „Ich bin fertig". Das sind wenige
   Bits, die *sofort* sichtbar sein müssen. Dafür dient die **Mailbox**: drei Register,
   rein kombinatorisch lesbar.
2. **Daten** – der eigentliche Puffer, den der Helfer verarbeitet. Das können viele
   Wörter sein. Dafür dient das **shared memory**: ein Block-RAM, den beide Kerne sehen.

Die frühe Stufe hatte nur die Mailbox (ein Skalar rein, ein Skalar raus → „Summe 1..N").
Das genügt für eine Zahl, aber nicht für einen *Datenblock*. Erst das shared memory
macht echtes Auslagern möglich: die Haupt-CPU legt ein ganzes Array (oder einen Block
zum Hashen) in den gemeinsamen Speicher, der Helfer liest ihn und arbeitet.

```mermaid
flowchart LR
    H["Haupt-CPU · Linux"]
    MB["Mailbox · go · arg · result"]
    SH["Shared RAM · 256 Woerter Puffer"]
    CO["2. Kern · rv32i · eigene Firmware"]
    H -->|"start · arg"| MB
    H -->|"Puffer fuellen"| SH
    MB -->|"go · arg"| CO
    SH -->|"Puffer lesen"| CO
    CO -->|"result · done"| MB
    MB -->|"done · result"| H
```

---

## CO.2 Die Mailbox

Aus Sicht des Helfers liegt die Mailbox bei `0x1000_0000`:

| Offset | Richtung Helfer | Bedeutung |
|-------:|-----------------|-----------|
| `+0x00` STATUS | liest | Bit 0 = `go` (ein Auftrag liegt an) |
| `+0x04` ARG    | liest | Operand, hier: Anzahl Wörter im Puffer |
| `+0x08` RESULT | schreibt | Ergebnis – das Schreiben setzt `done`, löscht `go` |

Aus Sicht der Haupt-CPU liegt dieselbe Mailbox memory-mapped bei `0x0200_9000`:
ARG schreiben → an `+0x00` den Start-Puls schreiben → `+0x00` pollen, bis `done` kommt →
RESULT an `+0x08` lesen. Das Start-Register ist ein **1-Takt-Puls**: ein Schreibzugriff
setzt `go`, aber das Register bleibt nicht „hängen" – sonst würde der Helfer denselben
Auftrag endlos neu starten.

---

## CO.3 Das shared memory – und warum Semi-Dual-Port

Der Puffer ist ein Block-RAM von 256 Wörtern (1 KiB). Beide Kerne müssen hinein- bzw.
herauslesen – das klingt nach einem **echten Dual-Port-RAM** (zwei vollwertige
Lese-/Schreibports). Genau hier lauert ein Hardware-Fallstrick:

> Ein **echtes** Dual-Port-BRAM mit *zwei Schreibports* lässt sich im GW2AR bei **32 Bit
> Breite nicht abbilden** – die Synthese bricht mit *„no valid mapping found for
> memory"* ab. Der Baustein kann in diesem Modus nur schmalere Wörter.

Die Lösung ist das passende Primitiv: **Semi-Dual-Port** (SDP) – *ein* Schreibport,
*ein* Leseport, mit getrennten Adressen. Das bildet auf genau einen BSRAM-Block ab.
Für einen Beschleuniger ist das sogar die natürliche Form:

- **Schreibport = Haupt-CPU.** Sie füllt den Eingabepuffer.
- **Leseport = 2. Kern.** Er liest den Puffer und rechnet.
- Das **Ergebnis** kommt über die Mailbox (RESULT) zurück – ein einzelnes Wort braucht
  keinen zweiten RAM-Rückkanal.

Der Puffer ist also ein reiner **Eingabekanal**. Bräuchte man später einen
Datenrückweg (etwa einen 32-Byte-Digest), würde man symmetrisch einen zweiten
SDP-Block als **Ausgabepuffer** danebenstellen (Schreiber = 2. Kern, Leser = Haupt-CPU).

Der Programmspeicher des Helfers ist übrigens ein **Block-ROM** (die Firmware schreibt
nie in ihren eigenen Code): das hält ihn aus den LUTs heraus – sonst würde er als
*verteiltes RAM* inferiert und sprengte die Logik.

---

## CO.4 Der Bus-Handshake im Helfer (ein Fallstrick weniger)

Der Helfer hat einen winzigen eigenen Speicherbus: Adresse anlegen, Block-RAM lädt
(ein Takt Latenz), Daten übergeben. Dabei tritt derselbe Fehler auf, der schon beim
Haupt-SoC lauerte:

> Hält der Kern sein `mem_valid` nach dem `mem_ready` noch einen Takt, startet die
> Zustandsmaschine **denselben Zugriff ein zweites Mal** – und der Befehlsstrom gerät
> aus dem Tritt (Summe kam als 0 heraus). Abhilfe: ein Wartezustand (`A_LOW`), der einen
> neuen Zugriff erst zulässt, **wenn `mem_valid` gefallen ist**.

Die Zustände sind damit: `A_IDLE` (Adresse übernehmen) → `A_READ` (RAM lädt) → `A_DONE`
(Daten liefern, `mem_ready`) → `A_LOW` (warten, bis der alte Zugriff vorbei ist).

---

## CO.5 Die Helfer-Firmware

Sie ist 64 Byte reiner RV32I-Assembler, kein Stack, nur Register:

```asm
_start:
    li   s0, 0x10000000     # Mailbox
    li   s1, 0x20000000     # Shared RAM
poll:
    lw   t0, 0(s0)          # STATUS
    andi t0, t0, 1          # go?
    beqz t0, poll
    lw   t3, 4(s0)          # N = Anzahl Woerter
    li   t1, 0              # sum = 0
    mv   t2, s1             # Zeiger auf den Puffer
sumloop:
    beqz t3, done
    lw   t4, 0(t2)          # Puffer-Wort (aus shared RAM)
    add  t1, t1, t4
    addi t2, t2, 4
    addi t3, t3, -1
    j    sumloop
done:
    sw   t1, 8(s0)          # RESULT -> setzt done
    j    poll               # naechsten Auftrag abwarten
```

Der Helfer läuft also ewig: pollen, Puffer summieren, Ergebnis melden, wieder pollen.

---

## CO.6 Von Linux aus benutzen

In der Shell `nsh` gibt es dafür das Kommando `coproc N`. Es schreibt über `/dev/mem`
die Werte 1..N in den Puffer (`0x0200_9400` aufwärts), setzt ARG = N, löst den Start-Puls
aus, pollt auf `done` und liest das Ergebnis:

```
/ # coproc 100
2. Kern: Summe Puffer[0..99] = 5050  (Daten via shared RAM)
```

Dass dieselbe Summe wie in der frühen Mailbox-Stufe herauskommt, ist kein Zufall: der
Puffer enthält 1..N, und die Summe ist N·(N+1)/2. Der Unterschied liegt im Weg – die
Daten sind jetzt als **ganzer Block** durch den gemeinsamen Speicher gereist, nicht als
einzelner Skalar. Damit ist das Muster da, mit dem sich echte Arbeit auslagern ließe,
etwa ein SHA-256 über einen Datenblock (siehe Band 3, Krypto-Grundlage).

---

## CO.7 Verifikation

Der Selbsttest `tb_coproc.v` spielt die Haupt-CPU: er füllt den Puffer mit 1..N, gibt
den Auftrag, wartet auf `done` und vergleicht mit N·(N+1)/2 – für N = 1, 10, 100, 200,
256. Alle 5/5 laufen durch. Ein Detail aus dem Testbench selbst ist lehrreich:

> Treibt man die Puffer-Schreibsignale **auf derselben Taktflanke**, auf der der
> RAM-Block sie abtastet, verliert iverilog durch den Scheduler jeden zweiten
> Schreibzugriff (gerade Indizes blieben `x`). Lösung: Stimulus **auf der negativen
> Flanke** treiben – dann steht er an der Abtast-Flanke stabil an.

Das ist ein reiner Simulations-Effekt, kein Hardware-Fehler – aber einer, der einen
sonst lange rätseln lässt.

---

## CO.8 Einordnung

| | SMP (Kapitel MC) | Co-Prozessor (dieses Kapitel) |
|---|---|---|
| Kerne | gleichberechtigt | Haupt-CPU + Helfer |
| Speicher | gemeinsam, mit Arbiter + Atomics | getrennt; Puffer als shared RAM |
| Software | ein OS über beide | Helfer hat eigene Firmware |
| Kopplung | eng (Cache/Kohärenz-Themen) | lose (Mailbox + Puffer) |
| Zweck | mehr Durchsatz, gleiche Arbeit | spezielle Arbeit auslagern |

Beide Wege sind gebaut und verifiziert. Der Co-Prozessor ist der leichtgewichtige:
er braucht keinen Arbiter und keine kohärenten Atomics, kostet nur einen schlanken
rv32i-Kern plus zwei Block-RAM-Blöcke – und ist das Vorbild für jeden festverdrahteten
Beschleuniger, den man später danebenstellen könnte.
