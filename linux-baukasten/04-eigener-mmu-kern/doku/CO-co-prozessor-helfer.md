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
| `+0x04` ARG    | liest | Operand (Anzahl Wörter bzw. Bytes) |
| `+0x08` RESULT | schreibt | Ergebnis-Skalar – das Schreiben setzt `done`, löscht `go` |
| `+0x0C` CMD    | liest | Befehl: 0 = Summe, 1 = SHA-256 |

Das **CMD**-Register macht aus dem Helfer einen *Mehrzweck*-Beschleuniger: eine
einzige Firmware, die je nach Befehl verschiedene Dinge tut. Der Host setzt CMD + ARG,
bevor er den Start-Puls gibt.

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

Für eine Skalar-Rechnung (Summe) genügt dieser Eingabekanal; das Ergebnis kommt über
die Mailbox. Sobald der Helfer aber einen *Datenblock* zurückgeben soll – etwa einen
32-Byte-SHA-256-Digest –, braucht es einen **Rückweg**. Deshalb steht symmetrisch ein
zweiter SDP-Block als **Ausgabepuffer** daneben: Schreiber = 2. Kern, Leser = Haupt-CPU.

Und für echte Arbeit in C braucht der Helfer einen **Stack**. Sein ROM ist nur-lesbar,
die gemeinsamen Puffer sind für den Helfer je nur Lesen bzw. Schreiben – also bekommt er
ein drittes, **privates Scratch-RAM** (2 KiB, voller Lese-/Schreibzugriff, nur er sieht
es). Dort liegen Stack und Zwischenwerte (bei SHA-256 z. B. der 256-Byte-Nachrichtenplan
`w[64]`). Das ist ein gewöhnliches Single-Port-RAM, mit Byte-Enables für `sb`/`sh`.

Die Speicher des Helfers im Überblick:

| Region | Adresse (Helfer) | Art | Zweck |
|--------|------------------|-----|-------|
| ROM | `0x0000_0000` | Block-ROM 8 KiB | Firmware (Code + Konstanten) |
| Mailbox | `0x1000_0000` | Register | Signalisierung |
| SH-IN | `0x2000_0000` | SDP-BRAM 1 KiB | Eingabepuffer (Host→Helfer) |
| SCRATCH | `0x3000_0000` | SP-BRAM 2 KiB | Stack + Arbeitsdaten |
| SH-OUT | `0x4000_0000` | SDP-BRAM 256 B | Ausgabepuffer (Helfer→Host) |

Der Programmspeicher ist bewusst ein **Block-ROM** (die Firmware schreibt nie in ihren
eigenen Code): das hält ihn aus den LUTs heraus – sonst würde er als *verteiltes RAM*
inferiert und sprengte die Logik.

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

## CO.5 Die Helfer-Firmware (in C)

Solange der Helfer nur summierte, war er eine Handvoll Assembler. Mit SHA-256 lohnt
sich **C**: ein winziges Startup (`coproc_crt0.S`) setzt den Stackpointer ans obere
Ende des Scratch-RAM und springt in die C-Hauptschleife `cmain()`:

```c
void cmain(void) {
    for (;;) {
        while (!(MBOX[0] & 1u)) { }          /* auf go warten */
        u32 cmd = MBOX[3], arg = MBOX[1], res = 0u, i;
        if (cmd == 1u) { sha256(arg); res = arg; }       /* SHA-256 ueber arg Bytes */
        else { for (i = 0; i < arg; i++) res += SHIN[i]; } /* Summe von arg Woertern */
        MBOX[2] = res;                       /* RESULT -> setzt done, loescht go */
    }
}
```

Der Helfer läuft also ewig: pollen, Befehl ausführen, Ergebnis melden, wieder pollen.
Gebaut wird mit `-march=rv32i -nostdlib -nostartfiles -O2` – **ohne** M-Extension und
ohne libgcc. Das ist kein Zufall:

> SHA-256 kommt mit `add`, `xor`, `and`, `not`, Shifts und Rotationen aus – **kein
> einziges Multiplizieren oder Dividieren**. Deshalb läuft es auf dem nackten RV32I-Kern.
> Würde der Compiler doch ein `a*b` erzeugen, bräuchte es `__mulsi3` aus libgcc – das ist
> bei `-nostdlib` nicht da und der Link schlüge fehl. SHA-256 indexiert nur mit festen
> Schrittweiten (→ Shifts), also bleibt alles sauber in RV32I.

Die Firmware ist am Ende rund 1,6 KB groß und passt locker ins 8-KiB-ROM.

## CO.5b SHA-256 auf dem zweiten Kern

Der eigentliche Rechner ist eine kompakte, lehrbuchgetreue SHA-256-Implementierung
(FIPS 180-4). Zwei Dinge sind für diesen Aufbau typisch:

**Padding „on the fly".** Statt die Nachricht erst in einen gepolsterten Puffer zu
kopieren, liefert eine Funktion `padbyte(i, …)` das *i*-te Byte der gepolsterten
Nachricht direkt: echte Bytes aus SH-IN, dann das `0x80`-Byte, dann Nullen, zuletzt
die 64-Bit-Bitlänge big-endian. So braucht der Helfer keinen extra Kopierpuffer.

**Digest in den Ausgabepuffer.** Am Ende schreibt der Helfer die acht Zustandswörter
`h[0..7]` nach SH-OUT:

```c
for (blk = 0; blk < 8; blk++) SHOUT[blk] = h[blk];   /* 32-Byte-Digest */
```

Die Haupt-CPU liest diese acht Wörter aus dem Ausgabepuffer und hat den Hash. Damit ist
der Helfer von einem Spielzeug (Summe) zu einem **echten Krypto-Beschleuniger** geworden:
die Haupt-CPU reicht einen Datenblock durch das shared memory, der zweite Kern hasht ihn
unabhängig, das Ergebnis kommt als Block zurück. Genau dieses Muster bräuchte ein
SSH-Server, um Prüfsummen auszulagern (siehe Band 3, SSH-Krypto-Grundlage).

---

## CO.6 Von Linux aus benutzen

In der Shell `nsh` gibt es dafür das Kommando `coproc N`. Es schreibt über `/dev/mem`
die Werte 1..N in den Puffer (`0x0200_9400` aufwärts), setzt ARG = N, löst den Start-Puls
aus, pollt auf `done` und liest das Ergebnis:

```
/ # coproc 100
2. Kern: Summe Puffer[0..99] = 5050  (Daten via shared RAM)
/ # sha256 abc
SHA-256: ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  (2. Kern)
```

Beim `coproc`-Befehl enthält der Puffer 1..N, und die Summe ist N·(N+1)/2 – die Daten
reisen als **ganzer Block** durch den gemeinsamen Speicher. Beim `sha256`-Befehl schreibt
Linux den Text in den Eingabepuffer, setzt CMD = 1, und liest nach `done` die acht
Digest-Wörter aus dem Ausgabepuffer. Der Hash `ba7816bf…` ist der offizielle SHA-256 von
„abc" – **gerechnet vom zweiten Kern**, während die Haupt-CPU frei wäre.

---

## CO.7 Verifikation

Der Selbsttest `tb_coproc.v` spielt die Haupt-CPU. Er prüft **beide** Befehle: zwei
Summen (N = 10, 100 → N·(N+1)/2) und drei SHA-256 gegen die offiziellen **NIST-Test­
vektoren** – die leere Nachricht, „abc" und den 56-Byte-Standardstring. Der Digest aus
dem Ausgabepuffer muss Byte für Byte stimmen. Alle 5/5 laufen durch; damit ist die
SHA-256-Rechnung des zweiten Kerns gegen eine unabhängige Referenz abgesichert.

Zwei Fallstricke haben dabei Zeit gekostet:

> **Zu schmale Adresse.** Das ROM wuchs auf 2048 Wörter (11 Bit Index), die
> Adressregister-Variable war aber noch 10 Bit breit. Der Zugriff auf das fehlende
> oberste Bit lieferte `x` → das ROM gab Müll → der Kern führte Unsinn aus (gar nichts
> lief mehr). Lehre: beim Vergrößern eines Speichers die Indexbreite *überall*
> mitziehen.

> **Testbench-Scheduler-Race.** Treibt man die Puffer-Schreibsignale auf *derselben*
> Taktflanke, auf der der RAM-Block sie abtastet, verliert iverilog jeden zweiten
> Schreibzugriff (gerade Indizes blieben `x`). Lösung: Stimulus auf der **negativen**
> Flanke treiben. Reiner Simulations-Effekt, kein Hardware-Fehler.

## CO.8 Ein Hold-Time-Fehlalarm beim Bitstream-Bau

Beim Platzieren meldete `nextpnr` plötzlich **Hold-Time-Verletzungen** auf dem Pfad vom
Adressregister `raddr_r` zum Scratch-/Ausgabepuffer-BRAM – und brach mit Fehler ab,
obwohl das Setup-Timing mühelos hielt (66 MHz ≫ 40,5 MHz). Setup fragt „ist der Pfad
schnell genug?", Hold fragt „kommen die Daten nicht *zu früh*?".

Der Schlüssel ist, dass es hier ein **Fehlalarm** ist. Die FSM schreibt den Puffer nur
im Takt `A_READ`, über den Puls `scr_we`. Zu diesem Zeitpunkt liegt `raddr_r` schon einen
ganzen Takt stabil an (gesetzt im vorigen `A_IDLE`). An genau der Flanke, an der `raddr_r`
*wechselt* (A_IDLE→A_READ), ist `scr_we` noch 0 – es wird erst an dieser Flanke auf 1
gesetzt, das BRAM sieht also noch die alte 0. Mit anderen Worten:

> Es wird **nie** geschrieben, während die Adresse wechselt. Die statische Timing-Analyse
> kennt diese Korrelation zwischen Write-Enable und Adresse aber nicht – sie nimmt
> pessimistisch an, an *jeder* Flanke könnte ein Schreibvorgang stattfinden, und meldet
> Hold. Auf Silizium kann der Fehler nicht auftreten.

Ein struktureller Umbau (Single-Port → Semi-Dual-Port) änderte das Urteil des Werkzeugs
nicht – die Schreibadresse bleibt zwangsläufig `raddr_r`. `nextpnr` schließt das Routing
aber vollständig ab und schreibt eine gültige Platzierung. Deshalb toleriert das
Build-Skript einen **reinen** Hold-Abbruch (mit harten Wächtern: jeder andere Fehler –
fehlendes BRAM-Mapping, Setup-FAIL – bricht weiterhin ab) und packt den Bitstream. Die
Lehre: ein getakteter Schreibport an einem BRAM, dessen Adresse aus einem Register mit
kurzer Leitung kommt, löst in diesem Flow regelmäßig Hold-Fehlalarme aus – man muss
verstehen, *warum* sie harmlos sind, statt sie blind zu ignorieren.

---

## CO.9 Einordnung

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
