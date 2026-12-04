# Kapitel 10 – Privilegien, CSRs & Traps (M4)

Meilenstein M4 ist der größte Sprung Richtung Betriebssystem. Datei:
`rv32ima_priv_core.v`. Hier bekommt der Kern **Privileg-Ebenen (M/S/U)**,
**Control-and-Status-Register (CSRs)** und **Trap-Logik** – alles, was ein Kernel
braucht, um die Kontrolle zu behalten.

## 10.1 Warum Privilegien? Das Schutzprinzip

Ein Betriebssystem muss mehr dürfen als ein Nutzerprogramm: Es verwaltet Speicher,
Geräte, andere Prozesse. Würde jedes Programm alles dürfen, könnte ein Fehler (oder
Angriff) das ganze System übernehmen. Darum gibt es **Privileg-Ebenen**:

```
   M (Machine)     – volle Kontrolle; unsere Firmware (SBI). Das "BIOS".
   S (Supervisor)  – das Betriebssystem (Linux-Kernel).
   U (User)        – Anwendungen; am wenigsten Rechte.
```

Der Kern merkt sich in einem Register `priv` die aktuelle Ebene. Bestimmte Befehle
und CSRs sind nur in höheren Ebenen erlaubt. Ein Nutzerprogramm, das etwas
Verbotenes versucht, löst einen **Trap** aus – die CPU springt kontrolliert in den
Kernel.

## 10.2 CSRs: die Steuerregister

**CSRs** (Control-and-Status-Register) sind Sonderregister mit 12-Bit-Adressen.
Jede Ebene hat ihren Satz (`m…` für Machine, `s…` für Supervisor). Die wichtigsten
(vgl. [Kapitel 6](06-riscv-isa.md)):

| CSR | Bedeutung |
|-----|-----------|
| `mstatus` | globaler Status: Interrupt-Freigabe (MIE/SIE), vorige Ebene (MPP) |
| `mtvec` | Adresse des M-Trap-Handlers |
| `mepc` | PC, an dem der Trap unterbrach (Rücksprungziel) |
| `mcause` | Ursache des Traps (Code) |
| `mtval` | Zusatzinfo (z. B. die fehlerhafte Adresse) |
| `mie` / `mip` | Interrupt-Freigabe / anstehende Interrupts |
| `mscratch` | freies Rettungsregister für den Handler |
| `medeleg`/`mideleg` | Delegation von Ausnahmen/Interrupts an S |
| `satp` | MMU-Steuerung (Kapitel 11) |

In Hardware ist jedes CSR einfach ein `reg`, und die CSR-Befehle lesen/schreiben
sie. Der Lesepfad ist ein großer `case` über die CSR-Adresse:
```verilog
always @* case (csr_adresse)
    12'h300: csr_rdata = csr_mstatus;
    12'h305: csr_rdata = csr_mtvec;
    12'h341: csr_rdata = csr_mepc;
    // ... alle CSRs ...
    default: csr_rdata = 32'd0;      // unbekannte CSRs lesen 0
endcase
```

💡 **Hintergrund – „unbekannte CSRs lesen 0".** Das `default: 0` (und Ignorieren
beim Schreiben) ist eine bewusste Design-Entscheidung mit großer Wirkung: Linux
tastet beim Booten viele optionale CSRs ab. Würde unser Kern darauf mit „illegaler
Befehl" reagieren, bräche Linux ab. Weil er stattdessen **nachsichtig** mit 0
antwortet, kommt Linux durch. Diese Nachsicht war eine Voraussetzung dafür, dass
der Kernel überhaupt startet ([Kapitel 20](20-linux-boot-intern.md)).

## 10.3 Die CSR-Befehle (Zicsr)

Drei Grundbefehle, jeder liest den alten Wert *und* verändert:
- `CSRRW` – schreibt einen neuen Wert (Write).
- `CSRRS` – setzt Bits (Set): `csr |= wert`.
- `CSRRC` – löscht Bits (Clear): `csr &= ~wert`.

Jeweils kommt der alte CSR-Wert ins Zielregister `rd`. Damit steuert Software das
ganze System. Beispiel (Interrupts global freigeben):
```c
asm("csrs mstatus, %0" :: "r"(1<<3));   // MIE-Bit setzen
```

⚠️ **Falle (real, aber unsere Schuld im Test).** Die Set/Clear-Semantik ist leicht
zu verwechseln: `CSRRC mstatus, 0xF000` *löscht* diese Bits, es bleibt
`alt & ~0xF000`. In einem frühen Test war der *erwartete* Wert falsch berechnet –
der Kern war korrekt. Lektion: Beim Testen ist die *Erwartung* genauso fehleranfällig
wie das Design.

## 10.4 Traps: Ausnahmen und Interrupts

Ein **Trap** ist ein kontrollierter „Sprung ins Betriebssystem". Zwei Arten:
- **Ausnahme (Exception):** synchron, durch den laufenden Befehl verursacht –
  z. B. illegaler Befehl, Seitenfehler, `ECALL`.
- **Interrupt:** asynchron, von außen – z. B. Timer, Gerät.

Wenn ein Trap passiert, macht die Hardware **automatisch**:
1. `mepc ← aktueller PC` (wohin zurückkehren),
2. `mcause ← Ursache`, `mtval ← Zusatzinfo`,
3. die vorige Privileg-Ebene wird in `mstatus.MPP` gesichert, Interrupts werden
   gesperrt,
4. `PC ← mtvec` (Sprung zum Handler),
5. Privileg wechselt auf M (bzw. S bei Delegation).

Der Handler (Software) tut, was nötig ist, und kehrt mit **`mret`** zurück: Die
Hardware stellt Ebene und Interrupt-Status aus `mstatus` wieder her und springt an
`mepc`. (`sret` analog für S-Mode.)

📐 **Diagramm – ein Trap und die Rückkehr:**

```
   Nutzercode läuft ...
        │  ECALL / Seitenfehler / Interrupt
        ▼
   [HW] mepc=PC, mcause=Ursache, PC=mtvec, Ebene↑
        ▼
   Trap-Handler (Kernel/SBI) bearbeitet
        │  mret / sret
        ▼
   [HW] PC=mepc, Ebene wiederhergestellt → weiter wie vorher
```

Dasselbe als Flussdiagramm, diesmal mit der **Delegationsentscheidung** explizit: Beim
Eintritt prüft die Hardware, ob der Trap laut `medeleg`/`mideleg` nach S delegiert ist.
Davon hängt ab, *welcher* Satz CSRs (`m…` oder `s…`) gefüllt und *welcher* Vektor
(`mtvec` oder `stvec`) angesprungen wird:

📐 **Diagramm – Trap-Eintritt, Handler und Rückkehr:**

```mermaid
flowchart TB
    RUN["Code laeuft · Ebene U oder S"] -->|ECALL oder Seitenfehler oder Interrupt| CHK{"laut medeleg oder mideleg an S delegiert"}
    CHK -->|ja| SENT["Eintritt S-Mode · sepc gleich PC · scause gleich Ursache · PC gleich stvec"]
    CHK -->|nein| MENT["Eintritt M-Mode · mepc gleich PC · mcause gleich Ursache · PC gleich mtvec"]
    MENT --> MSAVE["mstatus · MPP gleich alte Ebene · MIE nach MPIE · MIE gleich 0"]
    SENT --> SSAVE["sstatus · SPP gleich alte Ebene · SIE nach SPIE · SIE gleich 0"]
    MSAVE --> HAND["Trap-Handler bearbeitet · Kontext ueber mscratch oder sscratch retten"]
    SSAVE --> HAND
    HAND -->|mret oder sret| RET["HW stellt Ebene und Interrupt-Status her · PC gleich mepc oder sepc"]
    RET --> RUN
```

💡 **Hintergrund – warum die Hardware so viel automatisch sichert.** Ein Trap kann den
Nutzercode an *jeder* Stelle unterbrechen. Würde die Hardware nicht selbsttätig `mepc`,
`mcause` und die alte Ebene retten *und zugleich* die Interrupts sperren, könnte schon
der allererste Befehl des Handlers (der ja seine eigenen Register braucht) den Zustand
zerstören, bevor er ihn sichern kann – ein klassisches Henne-Ei-Problem. Deshalb macht
die CPU diese fünf Schritte **in einem einzigen, unteilbaren Takt**, bevor der erste
Handler-Befehl läuft. Der Handler findet so immer eine saubere Ausgangslage vor.

## 10.5 `mcause` – die Ursachen-Codes

Das oberste Bit von `mcause` sagt: Interrupt (1) oder Ausnahme (0). Der Rest ist
der Code. Wichtige Werte:

| mcause | Bedeutung |
|--------|-----------|
| 2 | illegaler Befehl |
| 3 | Breakpoint (EBREAK) |
| 8 | ECALL aus U-Mode |
| 9 | ECALL aus S-Mode (→ unsere SBI!) |
| 11 | ECALL aus M-Mode |
| 12/13/15 | Seitenfehler bei Fetch/Load/Store (Kapitel 11) |
| 0x8000000X | Interrupts (Software/Timer/Extern) |

Der Code `9` ist für uns zentral: So erkennt die SBI-Firmware, dass der Linux-
Kernel sie um etwas bittet (Konsole, Timer …) – siehe [Kapitel 16](16-sbi.md).

## 10.6 Delegation: Traps direkt an S weiterreichen

Normalerweise landet jeder Trap in M-Mode. Für ein Betriebssystem wäre es aber
umständlich, wenn jeder Seitenfehler erst über M zum Kernel müsste. Darum gibt es
**Delegation**: Über `medeleg` (Ausnahmen) und `mideleg` (Interrupts) kann M
festlegen, dass bestimmte Traps *direkt* in S-Mode landen (zum Kernel-Handler in
`stvec`).

Beispiel: Wir delegieren den Supervisor-Timer-Interrupt an S, damit der Linux-
Scheduler seinen Takt direkt bekommt. Nicht delegierbar ist `ECALL aus S` (Code 9)
– der geht *immer* an M (dort sitzt ja die SBI).

Das folgende Bild zeigt die drei Ebenen, die typischen Übergänge zwischen ihnen und
die Rolle der Delegation. Pfeile nach oben sind **Traps** (Rechte steigen), Pfeile
nach unten sind **Rückkehr** per `mret`/`sret` (Rechte sinken):

📐 **Diagramm – Privilegstufen und Delegation:**

```mermaid
flowchart TB
    U["U-Mode · Anwendungen · wenigste Rechte"] -->|ECALL Code 8| M["M-Mode · Firmware SBI · volle Kontrolle"]
    U -->|Seitenfehler · per medeleg delegiert| S["S-Mode · Linux-Kernel"]
    S -->|ECALL Code 9 · nie delegierbar| M
    M -->|mret senkt Ebene nach MPP| S
    S -->|sret senkt Ebene nach SPP| U
    M -->|setzt medeleg und mideleg| DEL["Delegation · welche Traps direkt nach S"]
    DEL -.->|lenkt kuenftige Traps| S
```

Der Normalfall im laufenden Linux-Betrieb ist, dass fast alle Traps dank Delegation
**direkt** in S landen und den M-Mode gar nicht erst stören. Nur zwei Dinge gehen
zwingend über M: die `ECALL`s des Kernels an die SBI (Code 9) und alles, was M sich
bewusst *nicht* delegiert hat (etwa zum Nachbilden fehlender Hardware).

## 10.7 Die Privileg-Ebenen-Sichten: sstatus, sie, sip

S-Mode darf nicht alle M-Bits sehen. Darum sind `sstatus`, `sie`, `sip`
**maskierte Sichten** auf die M-Register: Der Kernel sieht/ändert nur „seine"
Bits. In Hardware ist das eine Bitmaske beim Lesen/Schreiben:
```verilog
12'h100: csr_rdata = csr_mstatus & SSTATUS_MASK;   // sstatus = Teil von mstatus
```

Konkret arbeitet der Linux-Kernel überwiegend mit den **S-Sichten**. Sie sind keine
eigenen Register, sondern maskierte Fenster auf dieselbe Hardware, die M nutzt – so
teilen sich beide Ebenen z. B. *ein* Status-Register, sehen aber nur „ihre" Bits:

| S-CSR | gespiegelt auf | Bedeutung für den Kernel |
|-------|----------------|--------------------------|
| `sstatus` | `mstatus` (maskiert) | Status aus S-Sicht: `SIE`, `SPIE`, `SPP`, `SUM`, `MXR` |
| `stvec` | eigenes Register | Adresse des S-Trap-Handlers |
| `sepc` | eigenes Register | Rücksprung-PC eines nach S delegierten Traps |
| `scause` | eigenes Register | Ursache des S-Traps |
| `stval` | eigenes Register | Zusatzinfo, z. B. fehlerhafte Adresse |
| `sie` / `sip` | `mie` / `mip` (maskiert) | Interrupt-Freigabe / anstehend, S-Sicht |
| `sscratch` | eigenes Register | Rettungsregister für den S-Handler |
| `satp` | eigenes Register | MMU-Steuerung: Wurzel-Seitentabelle und Modus (Kapitel 11) |

Dass `sstatus`, `sie` und `sip` nur **Fenster** auf die `m…`-Register sind, ist genau
die Trennung, die S-Mode daran hindert, an den M-eigenen Bits (etwa `MPP` oder der
globalen M-Interrupt-Freigabe) zu drehen – ohne dass dafür doppelte Hardware nötig
wäre.

## 10.8 Verifikation: selbstprüfend, 13/13

Der Test (`test_priv.c`) prüft 13 Dinge, u. a.:
- CSR-Lese/Schreib-Semantik (W/S/C),
- `ECALL` aus U/S/M (Codes 8/9/11) und `EBREAK` (3) und illegaler Befehl (2) mit
  korrektem `mtval`,
- `mret` und der Wechsel M→U,
- **Delegation**: ein Trap aus U, der dank `medeleg` in S landet, und einer, der
  von S nach M geht.

Der Trap-Handler im Test ist in Assembler geschrieben und rettet seinen Kontext
über `mscratch`/`sscratch` – genau das Muster, das später die SBI nutzt.

🔧 **Praxis:**
```bash
./sim_m4.sh      # erwartet: PASS 13/13
```

## 10.9 Zusammenfassung

- M4 bringt **Privileg-Ebenen M/S/U**, **CSRs** und **Trap-Logik** – die
  Betriebssystem-Grundlage.
- **CSRs** sind Steuerregister; unbekannte lesen 0 (wichtige Nachsicht für Linux).
- Die **CSR-Befehle** `CSRRW/S/C` lesen-und-ändern.
- Ein **Trap** sichert `mepc/mcause/mtval`, springt nach `mtvec`, hebt die Ebene;
  `mret/sret` kehren zurück.
- **`mcause`-Code 9** (ECALL aus S) ist der Draht zur SBI.
- **Delegation** (`medeleg/mideleg`) reicht Traps direkt an S.
- Verifiziert **selbstprüfend: 13/13**.

Jetzt fehlt für ein „richtiges" Linux nur noch der virtuelle Speicher – die
**Sv32-MMU**, der vielleicht anspruchsvollste Baustein.

---

*Weiter mit [Kapitel 11 – Die Sv32-MMU (M5)](11-mmu-sv32.md).*
