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

Der entscheidende Trick: Weil die Übersetzung über **Tabellen im RAM** läuft, kann
das Betriebssystem für jeden Prozess einen *eigenen* Satz Tabellen führen. Ein
Umschalten des Prozesses ist dann nur ein Umschalten des Tabellen-Wurzelzeigers –
derselbe virtuelle Zeiger `0x0040_0000` landet bei Prozess A woanders als bei
Prozess B. Das ist die Grundlage für echtes Multitasking.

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

Zwei Stufen, je 1024 Einträge – daher „zweistufig". Warum gerade zwei Stufen zu je
10 Bit? Jede Tabelle ist damit genau **1024 Einträge × 4 Byte = 4 KB** groß,
passt also selbst exakt in eine Seite. Das ist kein Zufall, sondern das Designziel
von Sv32: Tabellen und Seiten haben dieselbe Körnung, der Speicherverwalter muss nur
*eine* Blockgröße kennen.

**Zwei Seitengrößen.** Sv32 kann eine virtuelle Adresse auf zwei Arten auflösen:
- eine **4-KB-Seite** über den vollen zweistufigen Lauf (Wurzeltabelle → 2. Tabelle),
- eine **4-MB-Megapage (Superpage)**, wenn schon der Eintrag der Wurzeltabelle ein
  **Blatt** ist. Dann fallen VPN[0] und Offset zu einem gemeinsamen 22-Bit-Offset in
  die 4-MB-Seite zusammen, und die 2. Tabelle entfällt.

Eine 4-MB-Megapage muss physisch **4-MB-ausgerichtet** sein: Der untere PPN-Teil
(`PPN[0]`) des Blatt-Eintrags muss 0 sein, sonst ist die Superpage „misaligned" und
die MMU meldet einen Page-Fault. Megapages sparen Tabellenplatz und Walk-Aufwand für
große, zusammenhängende Bereiche (etwa den Kernel selbst).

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

## 11.4 Der Seitenlauf im Detail: woher kommt jede Adresse?

Der Reiz des Walkers ist, dass jede Zwischenadresse aus einem festen Rezept
entsteht: **Tabellenbasis plus Index mal 4**. Das folgende Diagramm zeigt den
kompletten Datenfluss einer 4-KB-Übersetzung – von der virtuellen Adresse über die
beiden PTEs bis zur fertigen physischen Adresse:

```mermaid
flowchart LR
  VA["virtuelle Adresse · VPN1 · VPN0 · Offset"] --> S["satp · MODE 1 · Wurzel-PPN"]
  S --> B1["Wurzeltabelle · Basis gleich Wurzel-PPN mal 4096"]
  VA -->|VPN1 mal 4 als Byte-Index| B1
  B1 --> P1["PTE Ebene 1 · Zeiger · R W X alle 0"]
  P1 --> B2["zweite Tabelle · Basis gleich PTE1-PPN mal 4096"]
  VA -->|VPN0 mal 4 als Byte-Index| B2
  B2 --> P2["PTE Ebene 2 · Blatt · mindestens ein R W X"]
  P2 --> PP["physische Seite · Blatt-PPN mal 4096"]
  VA -->|Offset unveraendert| PP
  PP --> PA["physische Adresse · Seite plus Offset"]
```

Zwei Dinge sind hier zu sehen:
- Die **virtuelle Adresse speist drei Mal** ein: VPN[1] wählt den Eintrag der
  Wurzeltabelle, VPN[0] den Eintrag der 2. Tabelle, der Offset wandert unverändert
  durch.
- Aus jeder PTE wird die **physische Seitennummer (PPN)** gelesen und mit 4096
  multipliziert (also 12 Stellen nach links geschoben), um die nächste Basisadresse
  zu bekommen. Genau das leisten die Makros `LEAF`/`PTR` aus Abschnitt 11.5 –
  nur rückwärts gelesen.

## 11.5 Der Seitentabelleneintrag (PTE)

Jeder Eintrag (Page Table Entry, 32 Bit) enthält die physische Seitennummer plus
**Flag-Bits**. Das volle Sv32-Layout:

```
   31                20 19        10 9   8 7 6 5 4 3 2 1 0
  ┌────────────────────┬────────────┬─────┬─┬─┬─┬─┬─┬─┬─┬─┐
  │     PPN[1] (12)     │  PPN[0](10)│ RSW │D│A│G│U│X│W│R│V│
  └────────────────────┴────────────┴─────┴─┴─┴─┴─┴─┴─┴─┴─┘
```

| Bit | Name | Bedeutung |
|-----|------|-----------|
| V | Valid | Eintrag gültig? |
| R/W/X | Read/Write/eXecute | Leserecht / Schreibrecht / Ausführrecht |
| U | User | darf U-Mode zugreifen? |
| G | Global | Mapping in allen Adressräumen gültig (nur TLB-Hinweis) |
| A | Accessed | wurde zugegriffen (von HW gesetzt) |
| D | Dirty | wurde geschrieben (von HW gesetzt) |
| RSW | reserved for SW | von der Software frei nutzbar |
| PPN[1:0] | Physical Page Number | physische Seitennummer (22 Bit, für die 34-Bit-Physik von Sv32) |

Ein **Blatt** hat mindestens eines von R/W/X gesetzt; ein **Zeiger** hat R=W=X=0
(und zeigt mit seiner PPN auf die nächste Tabelle). In unserem Code:
```verilog
`define LEAF(phys,fl) ((((phys)>>12)<<10) | (fl))   // Blatt: Seitennr + Flags
`define PTR(phys)     ((((phys)>>12)<<10) | V)       // Zeiger auf nächste Tabelle
```
Man liest die Makros so: `phys >> 12` wirft den 12-Bit-Offset weg (übrig bleibt die
Seitennummer), `<< 10` schiebt sie an ihren Platz ab Bit 10 im PTE, und die Flags
(`fl` bzw. nur `V`) kommen in die unteren Bits. Genau diese Form erwartet die MMU
beim Zurücklesen.

Auch das CSR **`satp`** hat ein eigenes Format, das denselben Gedanken trägt:
```
   31     30        22 21                          0
  ┌──┬──────────────┬──────────────────────────────┐
  │MD│  ASID (9)     │        Wurzel-PPN (22)        │
  └──┴──────────────┴──────────────────────────────┘
```
`MD` (MODE) = 1 schaltet Sv32 ein, die **Wurzel-PPN** zeigt (mal 4096) auf die
Wurzeltabelle. `ASID` (Address Space ID) bleibt in unserem Kern ungenutzt, gehört
aber zum Format.

## 11.6 Ein durchgerechnetes Adressbeispiel

Nehmen wir die virtuelle Adresse **`0x0040_1234`** und übersetzen sie von Hand – genau
so, wie es die Hardware tut. Gegeben sei ein `satp` mit MODE=1, dessen Wurzeltabelle
physisch bei **`0x8020_0000`** liegt.

**Schritt 0 – satp aufbauen.** Wurzel-PPN = `0x8020_0000 >> 12 = 0x80200`. Mit
MODE-Bit 31 gesetzt: `satp = 0x8000_0000 | 0x0008_0200 = 0x8008_0200`.

**Schritt 1 – virtuelle Adresse zerlegen.** `0x0040_1234` in die drei Felder:

| Feld | Rechnung | Wert |
|------|----------|------|
| VPN[1] | `(0x0040_1234 >> 22) & 0x3FF` | `0x001` (= 1) |
| VPN[0] | `(0x0040_1234 >> 12) & 0x3FF` | `0x001` (= 1) |
| Offset | `0x0040_1234 & 0xFFF` | `0x234` |

**Schritt 2 – Eintrag der Wurzeltabelle lesen.** Adresse = Tabellenbasis + VPN[1]·4
= `0x8020_0000 + 1·4 = 0x8020_0004`. Dort steht ein **Zeiger**-PTE, der auf die 2.
Tabelle bei physisch `0x8020_1000` verweist:
`PTR = (0x8020_1000 >> 12) << 10 | V = (0x80201 << 10) | 1 = 0x2008_0401`.
Weil R=W=X=0 sind, weiß die MMU: kein Blatt, also weiterlaufen.

**Schritt 3 – Eintrag der 2. Tabelle lesen.** Adresse = `0x8020_1000 + 1·4 =
0x8020_1004`. Dort steht ein **Blatt**-PTE auf die physische Seite `0x8013_7000`,
mit Flags V+R+W+X+U+A+D (= `0xDF`):
`LEAF = (0x8013_7000 >> 12) << 10 | 0xDF = (0x80137 << 10) | 0xDF = 0x2004_DCDF`.
Mindestens ein R/W/X ist gesetzt → das ist das gesuchte Blatt.

**Schritt 4 – physische Adresse zusammensetzen.** Seitenbasis = Blatt-PPN · 4096 =
`0x8013_7000`, dazu der unveränderte Offset `0x234`:

```
   physische Adresse = 0x8013_7000 | 0x234 = 0x8013_7234
```

Die virtuelle `0x0040_1234` zeigt also auf die physische `0x8013_7234`. In C baut man
die beiden Tabellen für dieses Beispiel so auf (kommentiert):
```c
// Zwei je 4 KB große, 4-KB-ausgerichtete Tabellen (im BSS, vorher genullt!)
static uint32_t root[1024] __attribute__((aligned(4096)));
static uint32_t l2  [1024] __attribute__((aligned(4096)));

#define V 0x001
#define LEAF(phys,fl) ((((phys)>>12)<<10) | (fl))   // Blatt
#define PTR(phys)     ((((phys)>>12)<<10) | V)       // Zeiger

void map_example(void) {
    // Wurzeltabelle[VPN1=1] zeigt auf die 2. Tabelle
    root[1] = PTR((uint32_t)l2);
    // 2. Tabelle[VPN0=1] ist ein Blatt auf 0x80137000, Rechte R+W+X+U, A+D
    l2[1]   = LEAF(0x80137000, V | 0x2 | 0x4 | 0x8 | 0x10 | 0x40 | 0x80);
    // satp auf die Wurzel setzen und Sv32 einschalten (MODE=1)
    uint32_t satp = (1u << 31) | (((uint32_t)root) >> 12);
    asm volatile("csrw satp, %0; sfence.vma" :: "r"(satp));
}
```

## 11.7 Rechteprüfung, A/D-Bits und Faults

Bei jedem Zugriff prüft die MMU die Rechte passend zur Zugriffsart:
- **Fetch** braucht `X`, **Load** braucht `R` (oder `X` bei MXR), **Store** braucht
  `W`.
- `U`-Bit + der `SUM`-Schalter regeln, ob S-Mode auf U-Seiten darf.

Die beiden `mstatus`-Schalter im Detail:
- **SUM** (permit Supervisor User Memory): ist er 0, darf S-Mode gar nicht auf
  U-Seiten (U=1) zugreifen – ein Schutz davor, dass der Kernel versehentlich
  Nutzerspeicher anfasst. Mit SUM=1 darf er es (für echte Kopien zwischen Kernel und
  Nutzer).
- **MXR** (Make eXecutable Readable): ist er 1, zählen auch reine X-Seiten als
  lesbar – ein Load auf eine Nur-X-Seite ist dann erlaubt.

Passt etwas nicht, entsteht ein **Seitenfehler** mit dem richtigen Code und der
Fehladresse in `stval`:

| Zugriffsart | braucht Recht | Fehlercode (Exception) |
|-------------|---------------|------------------------|
| Instruction Fetch | `X` | **12** (Instruction Page Fault) |
| Load | `R` (oder `X` bei MXR) | **13** (Load Page Fault) |
| Store / AMO | `W` | **15** (Store/AMO Page Fault) |

Außerdem setzt die Hardware beim Zugriff die **A/D-Bits** (Accessed/Dirty) im PTE:
`A` beim ersten Zugriff überhaupt, `D` zusätzlich beim ersten *schreibenden* Zugriff.
Linux nutzt sie fürs Auslagern (welche Seite wurde lange nicht benutzt, welche muss
vor dem Verwerfen zurückgeschrieben werden). Unsere MMU **schreibt sie selbst in den
PTE zurück** – manche Implementierungen würden stattdessen einen Fault werfen und die
Software die Bits setzen lassen; wir nehmen den direkten Weg in Hardware.

```mermaid
flowchart TB
  ZUG["Zugriff · Art und virtuelle Adresse"] --> WALK["Walker laeuft · PTE gefunden"]
  WALK -->|V gleich 0| FAULT["Page-Fault · Code 12 oder 13 oder 15 · stval gesetzt"]
  WALK -->|V gleich 1| RIGHTS["Rechte pruefen · R W X und U mit SUM und MXR"]
  RIGHTS -->|Recht fehlt| FAULT
  RIGHTS -->|Recht vorhanden| AD["A setzen · bei Store auch D setzen"]
  AD --> OK["Zugriff erlaubt · physische Adresse steht"]
```

## 11.8 Übersetzung nur, wenn sinnvoll

Die MMU ist nicht immer aktiv:
```verilog
wire trans = csr_satp[31] && (priv != M);   // nur wenn satp.MODE=1 und nicht M-Mode
```
- `satp.MODE=1` schaltet Sv32 ein (0 = „bare", keine Übersetzung).
- In **M-Mode** gilt keine Übersetzung (die Firmware arbeitet physisch).

So läuft unsere SBI (M-Mode) physisch, während der Linux-Kernel (S-Mode) mit
eingeschalteter MMU übersetzt arbeitet – genau wie vorgesehen.

## 11.9 Kein TLB – ehrliche Vereinfachung

Echte MMUs cachen Übersetzungen in einem **TLB** (Translation Lookaside Buffer),
damit nicht jeder Zugriff die Tabellen ablaufen muss. Unsere MMU hat **keinen TLB**:
Sie läuft die Tabellen bei *jedem* übersetzten Zugriff neu ab. Das ist langsamer,
aber einfacher und korrekt. Für ein Lernprojekt die richtige Wahl; ein TLB wäre eine
sinnvolle spätere Optimierung ([Kapitel 21](21-debugging-ausblick.md)).

Ein praktischer Nebeneffekt: Weil es keinen TLB gibt, brauchen wir uns um dessen
Invalidierung kaum zu sorgen. Linux ruft nach jeder Tabellenänderung `sfence.vma`
auf, um alte TLB-Einträge zu verwerfen – bei uns ist das weitgehend ein No-Op, weil
nie ein Eintrag gecacht wurde. Korrekt bleibt es trotzdem, nur eben ohne
Beschleunigung.

## 11.10 Verifikation: selbstprüfend, 5/5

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

## 11.11 Damit ist die ISA Linux-komplett

Mit M5 beherrscht der Kern **RV32IMA + Zicsr + M/S/U + Sv32** – das ist die
vollständige ISA, die Linux verlangt. Was jetzt noch fehlt, ist nicht mehr der
Prozessor selbst, sondern seine **Umgebung**: Timer und Interrupts (M6), Speicher
(M7), Firmware (M8) und der Zusammenbau (M9).

## 11.12 Zusammenfassung

- M5 bringt die **Sv32-MMU**: virtueller Speicher über **zweistufige
  Seitentabellen** (4-KB-Seiten, 4-MB-Megapages).
- Jede Tabelle ist selbst **4 KB** groß (1024 Einträge × 4 Byte) – Tabellen und
  Seiten haben dieselbe Körnung.
- Ein Hardware-**Page-Table-Walker** übersetzt jede Adresse: Basis + Index·4,
  zweimal; **PTE-Flags** (V/R/W/X/U/G/A/D) steuern Gültigkeit und Rechte.
- Ein **durchgerechnetes Beispiel** zeigt `0x0040_1234` → `0x8013_7234`.
- Rechteverletzungen → **Seitenfehler** (12/13/15) mit `stval`; A/D-Bits werden
  gesetzt; `SUM`/`MXR` verfeinern die Prüfung.
- Übersetzt wird nur bei `satp.MODE=1` und **nicht in M-Mode**.
- **Kein TLB** (bewusste Vereinfachung).
- Verifiziert **selbstprüfend: 5/5**. Damit ist die **ISA Linux-komplett**.

---

*Weiter mit [Kapitel 12 – CLINT & PLIC: Timer und Interrupts (M6)](12-clint-plic.md).*
