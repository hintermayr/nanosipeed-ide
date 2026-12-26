# Vertiefung V2 – Sv32-Übersetzung Schritt für Schritt

In [Kapitel 11](11-mmu-sv32.md) haben wir die MMU im Prinzip kennengelernt. Hier
rechnen wir eine **vollständige Übersetzung mit echten Hex-Zahlen** durch – so sieht
man genau, wie aus einer virtuellen eine physische Adresse wird.

## V2.1 Das Szenario

Wir wollen die virtuelle Adresse **`0x4000_1234`** in S-Mode zu einer physischen
Adresse übersetzen. Dafür bauen wir Seitentabellen, die diese Adresse auf die
physische Seite **`0x0013_7000`** abbilden (eine 4-KB-Seite, les-/schreibbar).

## V2.2 Schritt 0 – die virtuelle Adresse zerlegen

Sv32 zerlegt die 32-Bit-Adresse in VPN[1], VPN[0] und Offset ([Kapitel 11](11-mmu-sv32.md)):

```
   0x4000_1234 = 0100 0000 0000 0000 0001 0010 0011 0100
                 └──── VPN[1] ────┘└──── VPN[0] ───┘└─ Offset ─┘
                   Bits 31..22        Bits 21..12     Bits 11..0
```

Rechnen wir die Felder aus:
- **VPN[1]** = Bits [31:22] = `0x4000_1234 >> 22` = `0x100` = **256**
- **VPN[0]** = Bits [21:12] = `(0x4000_1234 >> 12) & 0x3FF` = `0x001` = **1**
- **Offset** = Bits [11:0] = `0x234` = **564**

Merke: Der **Offset (0x234)** wird *nicht* übersetzt – er bleibt am Ende gleich.

## V2.3 Schritt 1 – satp zeigt auf die Wurzeltabelle

Das CSR `satp` enthält den Modus (1 = Sv32 an) und die physische Seitennummer (PPN)
der Wurzeltabelle. Nehmen wir an, die Wurzeltabelle liegt physisch bei
**`0x0010_0000`**. Dann ist:
```
   satp = (1 << 31) | (0x00100000 >> 12)
        = 0x80000000 | 0x00000100
        = 0x8000_0100
```
Die MMU holt aus `satp` die Wurzeltabellen-Basis zurück: `0x100 << 12 = 0x0010_0000`.

## V2.4 Schritt 2 – den Wurzeleintrag lesen (VPN[1]=256)

Die MMU liest den Eintrag an Index **256** der Wurzeltabelle. Jeder Eintrag ist
4 Byte groß:
```
   Adresse des Eintrags = Wurzelbasis + VPN[1] * 4
                        = 0x0010_0000 + 256 * 4
                        = 0x0010_0000 + 0x400
                        = 0x0010_0400
```
Dort steht (in unserem Beispiel aufgebaut) ein **Zeiger** auf die zweite Tabelle,
die physisch bei `0x0010_1000` liegt:
```
   PTE = (0x00101000 >> 12) << 10 | V
       = 0x101 << 10 | 1
       = 0x0004_0401
```
Die MMU prüft: V=1 (gültig) ✓, R=W=X=0 → es ist ein **Zeiger**, kein Blatt. Also
weiter zur nächsten Stufe. Nächste Tabelle: `(0x00040401 >> 10) << 12 = 0x0010_1000`.

## V2.5 Schritt 3 – den Blatt-Eintrag lesen (VPN[0]=1)

Jetzt liest die MMU Index **1** der zweiten Tabelle:
```
   Adresse = 0x0010_1000 + 1 * 4 = 0x0010_1004
```
Dort steht ein **Blatt** (Leaf), das auf die physische Seite `0x0013_7000` zeigt,
mit Rechten R+W+A+D:
```
   PTE = (0x00137000 >> 12) << 10 | (V|R|W|A|D)
       = 0x137 << 10 | (1|2|4|64|128)
       = 0x4DC00 | 0xC7
       = 0x0004_DCC7
```
Die MMU prüft:
- **V=1** ✓ gültig,
- mindestens eines von R/W/X gesetzt (R=1, W=1) → es ist ein **Blatt**,
- **Rechte** passen für einen Lese-/Schreibzugriff in S-Mode ✓,
- **A=1** (Accessed) bereits gesetzt → kein Rückschreiben nötig.

Die physische Seitennummer: `(0x0004DCC7 >> 10) = 0x137` → physische Seite
`0x137 << 12 = 0x0013_7000`.

## V2.6 Schritt 4 – physische Adresse zusammensetzen

Jetzt kombiniert die MMU die physische Seite mit dem **unveränderten Offset**:
```
   physische Adresse = (physische Seite) | Offset
                     = 0x0013_7000 | 0x234
                     = 0x0013_7234
```

**Ergebnis:** Die virtuelle Adresse `0x4000_1234` übersetzt zu physisch
`0x0013_7234`. Genau diese physische Adresse legt die CPU dann auf den Speicherbus.

📐 **Diagramm – der ganze Walk auf einen Blick:**

```
   VA 0x4000_1234
     │ VPN[1]=256          VPN[0]=1           Offset=0x234
     ▼                                            │
   satp → Wurzel @0x100000                        │
     │ [256]*4 = +0x400                            │
     ▼                                            │
   Zeiger → 2.Tabelle @0x101000                    │
     │ [1]*4 = +0x004                              │
     ▼                                            │
   Blatt → phys. Seite 0x137000 ──────────────────┤
                                                   ▼
                        physische Adresse: 0x137000 | 0x234 = 0x0013_7234
```

## V2.7 Was bei einem Fehler passiert

Wäre an irgendeiner Stelle etwas falsch, gäbe es einen **Seitenfehler**
([Kapitel 11](11-mmu-sv32.md)):
- **V=0** in einem Eintrag → Page Fault (ungültig).
- Zugriffsart passt nicht zu R/W/X → Page Fault (z. B. Schreiben auf R-only = Code 15).
- **U/Privileg** passt nicht → Page Fault.

Der Fehlercode (12 Fetch / 13 Load / 15 Store) landet in `scause`, die Fehladresse
(`0x4000_1234`) in `stval`. Der Kernel (S-Mode) bekommt den Fault und entscheidet:
echte Zugriffsverletzung (Programm abschießen) oder nachladbare Seite (einlagern).

## V2.8 Der Megapage-Abkürzung

Wäre schon der **Wurzeleintrag** ein Blatt gewesen (R/W/X gesetzt statt Zeiger),
hätte die MMU direkt eine **4-MB-Megapage** abgebildet – ohne zweite Tabelle. Dann
bestünde die physische Adresse aus der Megapage-Basis plus den unteren **22 Bit**
der virtuellen Adresse (VPN[0]+Offset). Megapages spart der Kernel für große,
zusammenhängende Bereiche (z. B. den Kernel selbst) – weniger Tabellen, weniger
Walk-Aufwand.

## V2.9 Warum das langsam ist (und was ein TLB brächte)

Für *jeden* Speicherzugriff macht unsere MMU diesen Walk neu: zwei zusätzliche
Speicherlesezugriffe (Wurzel + Blatt), plus evtl. A/D-Rückschreiben. Ein einziger
`lw` wird so zu drei Speicherzugriffen. Ein **TLB** ([Kapitel 11](11-mmu-sv32.md))
würde die letzten Übersetzungen cachen – bei wiederholten Zugriffen auf dieselbe
Seite entfiele der Walk komplett. Das ist der größte Hebel, um den Linux-Boot zu
beschleunigen.

## V2.10 Zusammenfassung

- Die VA wird in **VPN[1], VPN[0], Offset** zerlegt (10/10/12 Bit).
- Die MMU liest, von `satp` ausgehend, den **Wurzeleintrag** (Index VPN[1]), folgt
  dem **Zeiger**, liest den **Blatt-Eintrag** (Index VPN[0]).
- Die **physische Adresse** = physische Seite aus dem Blatt **|** unveränderter
  Offset. Im Beispiel: `0x4000_1234 → 0x0013_7234`.
- Fehler → **Page Fault** mit Code in `scause`, Adresse in `stval`.
- **Megapages** (4 MB) kürzen auf eine Stufe ab; ein **TLB** würde den Walk cachen.

---

*Weiter mit [Vertiefung V3 – SDRAM-Timing im Detail](V3-sdram-timing.md).*
