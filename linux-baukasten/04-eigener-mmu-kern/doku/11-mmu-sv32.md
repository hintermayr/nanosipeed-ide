# Kapitel 11 – Die Sv32-MMU: virtueller Speicher (M5)

Meilenstein M5 ist technisch der Höhepunkt des Prozessors: die **Memory Management
Unit (MMU)** mit **Sv32**-Übersetzung. Datei: `rv32ima_mmu_core.v` – der
vollständigste Kern. Hier bekommt jeder Prozess seinen eigenen, geschützten
Adressraum. Ohne das kein „richtiges" Linux.

## 11.1 Warum virtueller Speicher?

Bisher waren Adressen *physisch*: Adresse 0x1000 = Speicherzelle 0x1000. Für ein
Betriebssystem ist das untragbar, weil:
- **Schutz:** Prozess A darf nicht in den Speicher von Prozess B oder des Kernels
  schreiben.
- **Isolation:** Jeder Prozess soll glauben, er habe den ganzen Adressraum für
  sich (einfacheres Programmieren, Laden an fester Adresse).
- **Flexibilität:** Physischer Speicher kann zerstückelt sein, der Prozess sieht
  trotzdem einen zusammenhängenden Bereich.

Die Lösung: **virtuelle Adressen**, die die MMU in **physische** übersetzt – für
*jeden* Speicherzugriff, in Hardware.

```
   Prozess sieht:        MMU übersetzt:        echter Speicher:
   virtuelle Adresse ──► [Seitentabellen] ──► physische Adresse
   0x0040_0000                                0x8013_7000  (irgendwo)
```

## 11.2 Sv32: Seiten und zweistufige Tabellen

**Sv32** ist das 32-Bit-Übersetzungsschema von RISC-V. Grundidee: Der Speicher wird
in **Seiten (Pages)** zu je **4 KB** eingeteilt. Für jede virtuelle Seite sagt eine
**Seitentabelle (Page Table)**, auf welche physische Seite sie zeigt und mit welchen
Rechten.

Eine virtuelle 32-Bit-Adresse wird so zerlegt:

```
   31          22 21          12 11             0
  ┌──────────────┬──────────────┬────────────────┐
  │  VPN[1] (10) │  VPN[0] (10) │  Offset (12)   │
  └──────────────┴──────────────┴────────────────┘
     Index in       Index in        Byte in der
     Wurzeltabelle  2. Tabelle       4-KB-Seite
```

- **Offset (12 Bit):** die unteren 12 Bit – Position *innerhalb* der 4-KB-Seite.
  Sie werden nicht übersetzt (4 KB = 2¹²).
- **VPN[1] (10 Bit):** Index in die **Wurzeltabelle** (1024 Einträge).
- **VPN[0] (10 Bit):** Index in die **zweite Tabelle**.

Zwei Stufen, je 1024 Einträge – daher „zweistufig".

## 11.3 Der Page-Table-Walker

Die MMU „läuft" die Tabellen ab (daher **Walker**):

```mermaid
graph TD
  VA["virtuelle Adresse"] --> R["satp → Wurzeltabelle"]
  R --> E1["Eintrag[VPN1] lesen"]
  E1 -->|Blatt?| L1["4-MB-Megapage → fertig"]
  E1 -->|Zeiger| T2["2. Tabelle"]
  T2 --> E2["Eintrag[VPN0] lesen"]
  E2 -->|Blatt| L2["4-KB-Seite → physische Adresse"]
  E2 -->|ungültig| F["Seitenfehler (Page Fault)"]
```

1. Das CSR **`satp`** zeigt auf die Wurzeltabelle (und schaltet die MMU ein).
2. Lies den Eintrag an Index `VPN[1]`.
3. Ist er ein **Blatt** (Leaf), zeigt er direkt auf eine **4-MB-Megapage** – fertig.
4. Ist er ein **Zeiger**, folge ihm zur 2. Tabelle und lies dort Index `VPN[0]` →
   eine **4-KB-Seite** → fertig.
5. Ist ein Eintrag **ungültig** oder passen die **Rechte** nicht → **Seitenfehler**.

Wichtig: Diese Tabellen-Lesezugriffe sind **physisch** (die Tabellen liegen im
echten RAM). Der Walker ist komplett in Hardware – das ist der Kern von M5.

## 11.4 Der Seitentabelleneintrag (PTE)

Jeder Eintrag (Page Table Entry, 32 Bit) enthält die physische Seitennummer plus
**Flag-Bits**:

| Bit | Name | Bedeutung |
|-----|------|-----------|
| V | Valid | Eintrag gültig? |
| R/W/X | Read/Write/eXecute | Leserecht / Schreibrecht / Ausführrecht |
| U | User | darf U-Mode zugreifen? |
| A | Accessed | wurde zugegriffen (von HW gesetzt) |
| D | Dirty | wurde geschrieben (von HW gesetzt) |

Ein **Blatt** hat mindestens eines von R/W/X gesetzt; ein **Zeiger** hat R=W=X=0.
In unserem Code:
```verilog
`define LEAF(phys,fl) ((((phys)>>12)<<10) | (fl))   // Blatt: Seitennr + Flags
`define PTR(phys)     ((((phys)>>12)<<10) | V)       // Zeiger auf nächste Tabelle
```

## 11.5 Rechteprüfung, A/D-Bits und Faults

Bei jedem Zugriff prüft die MMU die Rechte passend zur Zugriffsart:
- **Fetch** braucht `X`, **Load** braucht `R` (oder `X` bei MXR), **Store** braucht
  `W`.
- `U`-Bit + der `SUM`-Schalter regeln, ob S-Mode auf U-Seiten darf.

Passt etwas nicht, entsteht ein **Seitenfehler** mit dem richtigen Code (12 Fetch,
13 Load, 15 Store) und der Fehladresse in `stval`. Außerdem setzt die Hardware beim
Zugriff die **A/D-Bits** (Accessed/Dirty) im PTE – Linux nutzt sie fürs Auslagern.

## 11.6 Übersetzung nur, wenn sinnvoll

Die MMU ist nicht immer aktiv:
```verilog
wire trans = csr_satp[31] && (priv != M);   // nur wenn satp.MODE=1 und nicht M-Mode
```
- `satp.MODE=1` schaltet Sv32 ein (0 = „bare", keine Übersetzung).
- In **M-Mode** gilt keine Übersetzung (die Firmware arbeitet physisch).

So läuft unsere SBI (M-Mode) physisch, während der Linux-Kernel (S-Mode) mit
eingeschalteter MMU übersetzt arbeitet – genau wie vorgesehen.

## 11.7 Kein TLB – ehrliche Vereinfachung

Echte MMUs cachen Übersetzungen in einem **TLB** (Translation Lookaside Buffer),
damit nicht jeder Zugriff die Tabellen ablaufen muss. Unsere MMU hat **keinen TLB**:
Sie läuft die Tabellen bei *jedem* übersetzten Zugriff neu ab. Das ist langsamer,
aber einfacher und korrekt. Für ein Lernprojekt die richtige Wahl; ein TLB wäre eine
sinnvolle spätere Optimierung ([Kapitel 21](21-debugging-ausblick.md)).

## 11.8 Verifikation: selbstprüfend, 5/5

Der Test (`test_mmu.c`, `link_mmu.ld`) baut echte Seitentabellen und prüft in
S-Mode:
- eine **4-KB-Übersetzung** (schreibe über eine virtuelle Adresse, lies über die
  physische zurück – Wert stimmt),
- eine **4-MB-Megapage** (Identity-Mapping),
- einen **Store-Page-Fault** auf eine nur-lesbare Seite (Ursache 15 + `stval`),
- einen **Load-Page-Fault** auf eine ungemappte Seite (Ursache 13 + `stval`).

⚠️ **Falle (real).** Die Seitentabellen liegen im BSS. Im Simulations-Speicher ist
BSS zunächst *undefiniert* (steht nicht in der `firmware.hex`). Lösung: Die Tabellen
in `main()` explizit mit 0 füllen, bevor man sie benutzt – sonst „liest" der Walker
Zufallswerte.

🔧 **Praxis:**
```bash
./sim_m5.sh      # erwartet: PASS 5/5
```

## 11.9 Damit ist die ISA Linux-komplett

Mit M5 beherrscht der Kern **RV32IMA + Zicsr + M/S/U + Sv32** – das ist die
vollständige ISA, die Linux verlangt. Was jetzt noch fehlt, ist nicht mehr der
Prozessor selbst, sondern seine **Umgebung**: Timer und Interrupts (M6), Speicher
(M7), Firmware (M8) und der Zusammenbau (M9).

## 11.10 Zusammenfassung

- M5 bringt die **Sv32-MMU**: virtueller Speicher über **zweistufige
  Seitentabellen** (4-KB-Seiten, 4-MB-Megapages).
- Ein Hardware-**Page-Table-Walker** übersetzt jede Adresse; **PTE-Flags**
  (V/R/W/X/U/A/D) steuern Gültigkeit und Rechte.
- Rechteverletzungen → **Seitenfehler** (12/13/15) mit `stval`; A/D-Bits werden
  gesetzt.
- Übersetzt wird nur bei `satp.MODE=1` und **nicht in M-Mode**.
- **Kein TLB** (bewusste Vereinfachung).
- Verifiziert **selbstprüfend: 5/5**. Damit ist die **ISA Linux-komplett**.

---

*Weiter mit [Kapitel 12 – CLINT & PLIC: Timer und Interrupts (M6)](12-clint-plic.md).*
