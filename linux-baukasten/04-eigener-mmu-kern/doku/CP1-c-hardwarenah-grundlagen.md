# CP1 — Hardwarenahes C: Datentypen, Zeiger, Bits und Register

Dies ist der erste von vier Teilen einer durchgehenden Anleitung zur
**hardwarenahen C-Programmierung** für den selbst gebauten RISC-V. Die vier Teile
bilden eine Kette:

1. **CP1 (dieser Teil)** — die Sprache selbst: Datentypen, `volatile`, Zeiger, Bits,
   Register, Speicherlayout, inline-Assembler.
2. **[CP2](CP2-c-compilieren-toolchain.md)** — compilieren: die vier gcc-Phasen,
   Flags, Startcode, Linker-Skript, ELF→Binär.
3. **[CP3](CP3-c-debuggen.md)** — debuggen: Simulation, UART-Ausgaben, Disassembly,
   Trap-Diagnose, PC-Sampler.
4. **[CP4](CP4-c-uebertragung-zielsystem.md)** — aufs Zielsystem bringen: Bitstream,
   Flashen, UART, SD.

CP1 setzt dort an, wo die Grundlagen [G8](G8-compiler-linker.md) (Compiler/Linker) und
der Workflow [S12](S12-bare-metal-workflow.md) (drei-Dateien-Muster) aufhören: Es geht
nicht darum, *dass* man eine Firmware baut, sondern **wie man C so schreibt, dass es
direkt auf Register und Speicher zugreift** — ohne Betriebssystem, ohne libc, ohne
Netz und doppelten Boden. Alle Register-Adressen stammen aus der echten Firmware
(`board_boot.c`, `periph_demo.c`, `fat32_demo.c`); die Speicherkarte steht komplett in
[B – Speicherkarte](B-speicherkarte.md).

## CP1.1 Warum hardwarenahes C anders ist

Auf dem PC ist C eine bequeme Sprache: `printf` schreibt irgendwohin, `malloc` holt
Speicher aus dem Nichts, `int` ist „groß genug". Bare-metal fällt all das weg. Hier
gilt:

- **Jede Adresse ist echt.** Schreibst du nach `0x02000008`, geht ein Byte physisch auf
  die UART-Leitung. Schreibst du nach `0x00000000`, überschreibst du deinen eigenen
  Startcode.
- **Jedes Bit zählt.** Register sind in Felder aufgeteilt; ein falsch gesetztes Bit
  kippt einen anderen Kanal.
- **Breiten sind nicht egal.** Ein Register ist exakt 32 Bit breit. Ein `int` *muss*
  dann 32 Bit sein, sonst liest du halb daneben.

Deshalb beginnt hardwarenahes C mit der Frage: **Wie breit ist mein Datum, und wo
genau liegt es?** Das klärt dieser Teil.

## CP1.2 Datentypen mit garantierter Breite: `stdint`

Die eingebauten C-Typen (`int`, `long`, `short`) haben keine *garantierte* Breite — der
Standard legt nur Mindestgrößen fest. Für Register-Zugriffe ist das lebensgefährlich:
Ein 16-Bit-`int` würde ein 32-Bit-Register nur zur Hälfte treffen.

Die Lösung heißt `<stdint.h>` — **Typen mit fester Breite**:

| Typ        | Breite | Wertebereich                 | typischer Einsatz                 |
|------------|--------|------------------------------|-----------------------------------|
| `uint8_t`  | 8 Bit  | 0 … 255                      | ein einzelnes Byte, UART-Zeichen  |
| `int8_t`   | 8 Bit  | −128 … 127                   | kleines vorzeichenbehaftetes Byte |
| `uint16_t` | 16 Bit | 0 … 65535                    | Halbwort, kleine Zähler           |
| `uint32_t` | 32 Bit | 0 … 4 294 967 295            | **ein Register, eine Adresse**    |
| `int32_t`  | 32 Bit | −2³¹ … 2³¹−1                 | vorzeichenbehaftete 32-Bit-Zahl   |
| `uint64_t` | 64 Bit | 0 … 2⁶⁴−1                    | der 64-Bit-`mtime`-Zähler (CLINT) |

```c
#include <stdint.h>

uint32_t reg_wert;      /* exakt 32 Bit – passt auf ein MMIO-Register */
uint8_t  byte;          /* exakt 8 Bit  – ein UART-Zeichen            */
uint64_t zeit;          /* exakt 64 Bit – der mtime-Zähler aus dem CLINT */
```

> **Hinweis zum Projekt-Stil.** Die bestehende Projekt-Firmware benutzt oft das kürzere
> `unsigned` statt `uint32_t` (z. B. `#define UART_TX (*(volatile unsigned*)0x…)`). Das
> ist auf *dieser* Toolchain korrekt, **weil hier `unsigned` garantiert 32 Bit breit
> ist** (ILP32-ABI, siehe [CP2](CP2-c-compilieren-toolchain.md)). `uint32_t` sagt die
> Absicht nur deutlicher. Verlässt du dich auf `unsigned == 32 Bit`, bist du an genau
> dieses ABI gebunden; `uint32_t` ist portabler. Beide Schreibweisen tauchen in diesem
> Buch auf und meinen dasselbe.

💡 **Warum `u` am Zahlenende?** `0x3Fu`, `6750000u`, `1u<<7` — das Suffix `u` macht die
Konstante **vorzeichenlos**. Bei Bit-Schiebereien ist das wichtig: `1u << 31` ist
definiert, `1 << 31` (signed) ist undefiniertes Verhalten. Die Projekt-Firmware setzt
das `u` konsequent (`i & 0x3Fu`, `(1u<<3)`).

## CP1.3 `volatile` — das wichtigste Schlüsselwort hardwarenah

`volatile` sagt dem Compiler: **„Diese Speicherstelle kann sich außerhalb deines Codes
ändern — lies und schreibe sie bei jedem Zugriff wirklich, optimiere nichts weg."**
Für normale Variablen im RAM ist das unnötig; für Hardware-Register ist es **Pflicht**.

Das Lehrbeispiel ist das Busy-Warten auf die UART. Das Status-Register `UART_STAT`
(Adresse `0x0200000C`) hat in **Bit 0** das Sende-Busy-Flag: 1 = Sender noch
beschäftigt. Die Sende-Routine wartet, bis es 0 wird:

```c
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
#define UART_TX   (*(volatile unsigned*)0x02000008u)

void putc(char c){
    while (UART_STAT & 1u) { }   /* warte, solange Bit 0 (tx_busy) gesetzt ist */
    UART_TX = (unsigned char)c;  /* dann Byte ins Senderegister                */
}
```

**Ohne `volatile`** sieht der Compiler in `while (UART_STAT & 1u){}` eine Bedingung, die
sich — nach seiner Logik — nie ändert (er liest das Register ja nur einmal und sieht
keinen Schreibzugriff darauf). Er „optimiert" dann zu einer von zwei Katastrophen:

- Er liest das Register **einmal** vor der Schleife und prüft ewig denselben Wert →
  **Endlosschleife**, falls Bit 0 gerade 1 war.
- Oder er wirft die Schleife ganz weg und sendet zu früh → **verlorene Zeichen**.

Mit `volatile` zwingst du den Compiler, bei *jedem* Schleifendurchlauf das Register neu
aus der Hardware zu lesen. Genau deshalb steht in **jedem** `#define` eines
Projekt-Registers ein `volatile`:

```c
#define GPIO_OUT  (*(volatile unsigned*)0x02000000u)   /* 6 LEDs, Maske 0x3F  */
#define UART_DATA (*(volatile unsigned*)0x02000008u)   /* TX senden            */
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)   /* Bit0 tx_busy, Bit1 rx*/
#define UART_RX   (*(volatile unsigned*)0x02000014u)   /* RX empfangen         */
```

⚠️ **Die zähe Falle.** Lässt du `volatile` weg, *funktioniert die Firmware oft mit
`-O0` und hängt mit `-O1`*. Der Fehler erscheint also erst, wenn du optimiert baust —
und ist dann schwer zu finden. Die Regel ist hart: **Jeder MMIO-Zugriff ist
`volatile`.** (Vertieft in [G10 – MMIO und Busse](G10-mmio-busse.md).)

💡 **`volatile` auch bei Warteschleifen.** Eine leere Zählschleife zur Verzögerung
(`for (volatile unsigned d=0; d<200000u; d++){}`) braucht `volatile` am Zähler, sonst
streicht der Compiler die ganze (scheinbar wirkungslose) Schleife. Das steht so im
Lauflicht-Lehrbeispiel in [S12.9](S12-bare-metal-workflow.md).

## CP1.4 Zeiger und Zeigerarithmetik

Ein **Zeiger** ist eine Variable, die eine Adresse enthält. Hardwarenah ist er das
zentrale Werkzeug: Ein Register *ist* nichts anderes als „der Speicher an einer festen
Adresse", und darauf zeigt man mit einem Zeiger.

```c
uint32_t  wert = 0x1234;
uint32_t *p    = &wert;   /* p zeigt auf wert; &wert ist die Adresse von wert */
uint32_t  x    = *p;      /* *p  liest den Wert, auf den p zeigt   -> 0x1234  */
*p = 0xABCD;              /* *p  schreibt an die Adresse           -> wert=0xABCD */
```

**Zeigerarithmetik** rechnet in Einheiten des Zeiger-*Typs*, nicht in Bytes. Das ist die
häufigste Stolperstelle:

```c
uint32_t *p = (uint32_t*)0x80000000u;  /* zeigt in den SDRAM (siehe B-Speicherkarte) */
p + 1;   /* NICHT 0x80000001, sondern 0x80000004 – ein uint32_t ist 4 Bytes groß! */

uint8_t *b = (uint8_t*)0x80000000u;
b + 1;   /* hier wirklich 0x80000001 – ein uint8_t ist 1 Byte groß */
```

Daraus folgt das Grundmuster, mit dem bare-metal-Code einen Speicherbereich wortweise
abläuft — hier ein SDRAM-Selbsttest (Muster schreiben, zurücklesen):

```c
#define SDRAM ((volatile uint32_t*)0x80000000u)   /* SDRAM-Basis, 8 MB         */

void sdram_test(void){
    for (uint32_t i = 0; i < 1024u; i++)
        SDRAM[i] = i * 0x01010101u;               /* Muster schreiben          */
    for (uint32_t i = 0; i < 1024u; i++)
        if (SDRAM[i] != i * 0x01010101u)
            ps("FEHLER\n");                        /* zurücklesen und prüfen    */
}
```

`SDRAM[i]` ist exakt dasselbe wie `*(SDRAM + i)`: Index `i` bedeutet „das `i`-te
32-Bit-Wort ab der Basis", also Adresse `0x80000000 + 4*i`. Dieselbe Technik liest der
echte SD-/FAT-Code in `fat32_demo.c` einen 512-Byte-Sektor als Array.

🔧 **`uintptr_t` — Adressen als Zahl.** Will man mit einer Adresse *rechnen* (z. B.
ausrichten), braucht man einen Ganzzahltyp, der jede Adresse aufnimmt: `uintptr_t` aus
`<stdint.h>`. Hin und her gewandelt wird mit Casts:

```c
uintptr_t a = (uintptr_t)p;    /* Zeiger -> Zahl */
a = (a + 4095u) & ~4095u;      /* auf die nächste 4-KB-Grenze aufrunden (Alignment) */
uint32_t *seite = (uint32_t*)a; /* Zahl -> Zeiger */
```

## CP1.5 Bitmanipulation: Masken, Shifts, Register-Felder

Register sind selten eine einzige Zahl — meist bündeln sie viele einzelne **Flags und
Felder** in ihren 32 Bit. Um gezielt eines zu setzen oder zu lesen, braucht man vier
Operationen. Das ist das Handwerk jeder Treiber-Zeile:

| Ziel                         | Operator | Idiom                          |
|------------------------------|----------|--------------------------------|
| **Bit prüfen**               | `&`      | `if (REG & (1u<<n))`           |
| **Bit setzen** (auf 1)       | `\|=`    | `REG \|= (1u<<n);`             |
| **Bit löschen** (auf 0)      | `&= ~`   | `REG &= ~(1u<<n);`             |
| **Bit umschalten (toggle)**  | `^=`     | `REG ^= (1u<<n);`              |
| **Feld maskieren** (unten)   | `&`      | `wert & 0x3Fu` (untere 6 Bit)  |
| **Feld an Position legen**   | `<<`     | `(x & 0xF) << 8` (Bits 8..11)  |

Konkret aus der echten Firmware:

```c
/* --- Bits PRÜFEN (lesen) --- */
if (UART_STAT & 1u) { /* tx_busy gesetzt? */ }
if (UART_STAT & 2u) { /* rx_has  gesetzt? Bit 1 = Byte empfangen */ }

/* --- Bits SETZEN --- */
/* mstatus-Bit 3 (MIE, globale Interrupts) und mie-Bit 7 (MTIE, Timer-IRQ) ein: */
CSRS(mstatus, (1u<<3));   /* 1u<<3 = 0x08  -> genau Bit 3           */
CSRS(mie,     (1u<<7));   /* 1u<<7 = 0x80  -> genau Bit 7           */

/* --- Feld MASKIEREN (nur die unteren 6 Bit auf die 6 LEDs) --- */
GPIO_OUT = ticks & 0x3Fu; /* 0x3F = 0b0011_1111 -> Bits 0..5       */

/* --- Bitfeld AUSLESEN: Nibble an Position i heraus --- */
unsigned d = (v >> i) & 0xFu;   /* 4 Bit ab Stelle i isolieren (aus ph())  */
```

Zwei Grundregeln, die alles tragen:

- **`1u << n`** erzeugt eine Maske mit *genau einem* gesetzten Bit an Stelle `n`.
  Mehrere kombiniert man mit `|`: `(1u<<3) | (1u<<7)` setzt Bit 3 **und** 7.
- **`~maske`** kippt alle Bits — aus „setze dieses Bit" (`| maske`) wird „lösche dieses
  Bit" (`&= ~maske`). Das `~` ist der Dreh- und Angelpunkt beim Löschen.

> **Read-Modify-Write.** `REG |= (1u<<n)` ist in Wahrheit „REG lesen, Bit setzen,
> zurückschreiben" — drei Schritte. Bei einem `volatile`-Register tut der Compiler
> genau das. Wichtig: Dabei bleiben **alle anderen Bits erhalten**. `REG = (1u<<n)`
> dagegen würde alle übrigen Bits auf 0 setzen — ein häufiger Treiber-Bug.

## CP1.6 Zugriff auf memory-mapped Register: das `#define`-Muster

Jetzt fügen sich Zeiger, `volatile` und Breiten zum zentralen Idiom zusammen. Ein
Hardware-Register liegt an einer **festen Adresse**; man greift darauf zu, indem man
diese Adresse in einen `volatile`-Zeiger castet und dereferenziert:

```c
#define UART_TX (*(volatile unsigned*)0x02000008u)
/*           │  │        │          │  └ die physische Adresse
 *           │  │        │          └ ... eines 32-Bit-Registers (unsigned = 32 Bit)
 *           │  │        └ ... das sich jederzeit ändern darf (volatile)
 *           │  └ dereferenziere diesen Zeiger -> jetzt ist es "das Register selbst"
 *           └ ab jetzt ist UART_TX wie eine ganz normale Variable benutzbar
 */
UART_TX = 'A';            /* schreibt 'A' ins Senderegister -> Byte geht raus */
unsigned s = UART_STAT;   /* liest das Statusregister                         */
```

Weil das Makro schon das `*` (Dereferenzierung) enthält, benutzt man `UART_TX` **wie
eine Variable** — ohne weiteren `*`. Das ist bewusst so: Der Code liest sich wie
normaler C-Code, obwohl jeder Zugriff die Hardware trifft.

Die komplette Registerkarte dieses SoC (alle in **jeder** Firmware gleich):

| Register     | Adresse        | Breite | Bedeutung                                    |
|--------------|----------------|--------|----------------------------------------------|
| `GPIO_OUT`   | `0x02000000`   | 32 Bit | 6 LEDs in Bits 0..5 (Maske `0x3F`)           |
| `UART_TX`    | `0x02000008`   | 32 Bit | geschriebenes Byte geht auf die TX-Leitung   |
| `UART_STAT`  | `0x0200000C`   | 32 Bit | **Bit 0** tx_busy, **Bit 1** rx_has          |
| `UART_RX`    | `0x02000014`   | 32 Bit | empfangenes Byte (untere 8 Bit)              |
| SDRAM-Basis  | `0x80000000`   | —      | 8 MB Arbeitsspeicher                         |
| CLINT-Basis  | `0x02010000`   | —      | Timer/Software-IRQ (`mtime`, `mtimecmp`)     |

(Vollständig und mit Takt-Details in [B – Speicherkarte](B-speicherkarte.md).)

## CP1.7 Endianness: in welcher Reihenfolge liegen die Bytes?

Ein 32-Bit-Wort besteht aus vier Bytes. **Endianness** ist die Frage, in welcher
Reihenfolge diese vier Bytes im Speicher liegen. Unser RISC-V ist **little-endian**:
Das *niederwertigste* Byte liegt an der *kleinsten* Adresse.

Der Wert `0x12345678` an Adresse `0x80000000` liegt also so:

```text
Adresse:   80000000  80000001  80000002  80000003
Byte:         0x78      0x56      0x34      0x12
            (niedrig)                     (hoch)
```

Das sieht man **direkt** im Projekt-Werkzeug `bin2hex.py`, das rohe Bytes zu
32-Bit-Worten zusammensetzt — es baut das Wort explizit little-endian:

```python
w = data[i] | (data[i+1] << 8) | (data[i+2] << 16) | (data[i+3] << 24)
#   Byte 0 unten  Byte 1 ...                           Byte 3 ganz oben
```

**Warum es dich betrifft:** Immer, wenn du denselben Speicher einmal als Bytes und
einmal als Wort ansiehst (z. B. ein Längenfeld aus einem UART-Datenstrom, siehe das
`[ksize u32 LE]`-Protokoll in [S11.7](S11-flash-brennen.md), oder ein FAT32-Feld in
`fat32_demo.c`). Ein Beispiel: Vier über die UART empfangene Bytes zu einer Zahl
zusammensetzen — **du** bestimmst die Reihenfolge und musst sie zum Sender passend
wählen:

```c
/* 4 Bytes little-endian zu einer u32 zusammenbauen (so erwartet es upload-linux.py) */
uint32_t le32(uint8_t b0, uint8_t b1, uint8_t b2, uint8_t b3){
    return (uint32_t)b0 | ((uint32_t)b1 << 8)
         | ((uint32_t)b2 << 16) | ((uint32_t)b3 << 24);
}
```

⚠️ **Falle.** Castest du einen `uint8_t*`-Puffer direkt auf `uint32_t*` und liest ihn,
bekommst du die little-endian-Interpretation „geschenkt" — aber nur, wenn die
Byte-Reihenfolge der Quelle auch little-endian ist. Netzwerk-Protokolle sind oft
*big*-endian; dann musst du die Bytes von Hand drehen.

## CP1.8 Alignment: Zugriffe auf passende Grenzen

**Alignment** heißt: Ein 32-Bit-Zugriff sollte auf einer durch 4 teilbaren Adresse
stehen, ein 16-Bit-Zugriff auf einer durch 2 teilbaren. Der Grund ist die Hardware: Der
Speicherbus holt 32-Bit-Worte an Wortgrenzen; ein „schiefer" Zugriff über eine
Wortgrenze hinweg ist entweder langsam, wird in zwei Zugriffe zerlegt — oder löst auf
diesem Kern einen **Fault** aus.

```c
uint32_t *p = (uint32_t*)0x80000000u;  *p;  /* OK:  durch 4 teilbar          */
uint32_t *q = (uint32_t*)0x80000002u;  *q;  /* schief: NICHT durch 4 teilbar */
```

Das Linker-Skript und der Startcode kümmern sich an den wichtigen Stellen selbst darum.
Im echten `link_board.ld` steht `. = ALIGN(4)` am Anfang und Ende des BSS-Bereichs:

```ld
.bss (NOLOAD) : {
    . = ALIGN(4); _sbss = .;     /* auf 4 ausrichten, damit die Wort-Null-Schleife passt */
    *(.bss*) *(.sbss*) *(COMMON)
    . = ALIGN(4); _ebss = .;
} > RAM
```

Der Startcode nullt BSS **wortweise** (`sw zero, 0(t0); addi t0,t0,4`) — das setzt
voraus, dass Anfang und Ende durch 4 teilbar sind. Genau das garantiert `ALIGN(4)`.

🔧 **Alignment selbst erzwingen.** Für einen 4-KB-ausgerichteten Puffer (z. B. eine
Seitentabelle für die MMU, siehe [K4 – MMU-Code](K4-code-mmu.md)) nutzt man das
Compiler-Attribut:

```c
uint32_t seitentabelle[1024] __attribute__((aligned(4096)));
```

## CP1.9 Structs, Padding und gepackte Structs

Ein `struct` fasst mehrere Felder zusammen. Der Compiler legt sie **hintereinander im
Speicher** ab — fügt aber oft **Füllbytes (Padding)** ein, damit jedes Feld richtig
ausgerichtet liegt (CP1.8). Das ist bei Register-Blöcken praktisch, bei
Dateiformaten gefährlich.

**Register als struct** — statt vieler `#define` kann man einen zusammenhängenden
Registerblock als `struct` beschreiben:

```c
typedef struct {
    volatile uint32_t data;   /* +0x00 : TX/RX-Daten   */
    volatile uint32_t ctrl;   /* +0x04 : Steuerung      */
    volatile uint32_t stat;   /* +0x08 : Status          */
} uart_regs_t;

#define UART ((uart_regs_t*)0x02000000u)
UART->stat;    /* Zugriff auf das Statusregister bei Basis+0x08 */
```

Hier liegen die Felder exakt auf `+0`, `+4`, `+8` — kein Padding, weil alle `uint32_t`
schon 4-ausgerichtet sind.

**Padding wird sichtbar**, sobald Felder verschiedener Breite gemischt werden:

```c
struct beispiel {
    uint8_t  a;    /* Offset 0                              */
    /* 3 Füllbytes, damit b auf Offset 4 (durch 4 teilbar) liegt */
    uint32_t b;    /* Offset 4                              */
    uint8_t  c;    /* Offset 8                              */
    /* 3 Füllbytes am Ende -> sizeof == 12, nicht 6!        */
};
```

`sizeof(struct beispiel)` ist **12**, obwohl die Nutzdaten nur 6 Byte groß sind. Auf dem
PC ist das egal; wenn die `struct` aber ein **Dateiformat** (FAT32-Bootsektor,
Netzwerk-Header) abbilden soll, zerschießt das Padding das Layout — die Felder stehen
dann an falschen Offsets.

**Gepackte Structs** schalten das Padding ab. Dafür gibt es `__attribute__((packed))`:

```c
struct __attribute__((packed)) fat_dir_entry {
    uint8_t  name[11];    /* Offset 0                        */
    uint8_t  attr;        /* Offset 11 – ohne packed käme hier Padding */
    uint8_t  reserved[20];
    uint16_t cluster_lo;  /* Offset 32                       */
    uint32_t size;        /* Offset 34 – schief! (siehe Falle) */
};   /* sizeof == genau 32+... Byte, 1:1 wie auf der SD-Karte */
```

⚠️ **Falle beim Packen.** `packed` erzwingt das exakte Layout — aber dadurch können
Felder **nicht mehr ausgerichtet** liegen (`size` oben auf Offset 34, nicht durch 4
teilbar). Ein direkter Zugriff `entry->size` ist dann ein unaligned Zugriff (CP1.8) und
kann auf diesem Kern faulten. Sicherer: die Bytes einzeln einlesen und mit `le32()`
(CP1.7) zusammensetzen. Genau das macht der echte FAT-Code, statt blind auf gepackte
Felder zu greifen.

## CP1.10 Das Speicherlayout: text, data, bss, stack, heap

Ein laufendes bare-metal-Programm teilt den Speicher in feste Bereiche. Woher sie
kommen und wer sie füllt, ist entscheidend — und wird vom Linker-Skript (siehe
[CP2](CP2-c-compilieren-toolchain.md) und [G8](G8-compiler-linker.md)) festgelegt:

| Bereich    | Inhalt                                   | Wer füllt ihn?                    |
|------------|------------------------------------------|-----------------------------------|
| **.text**  | der Maschinencode (`main`, `putc`, …)    | im Image (`firmware.hex`)         |
| **.rodata**| Konstanten, String-Literale (`"Hallo"`)  | im Image                          |
| **.data**  | initialisierte Globals (`int x = 42;`)   | im Image                          |
| **.bss**   | uninit. Globals (`int zustand;`)         | **Startcode nullt sie** (NOLOAD)  |
| **Stack**  | lokale Variablen, Rücksprungadressen     | wächst von `_stack_top` nach unten|
| **Heap**   | `malloc`-Speicher                        | **existiert bare-metal nicht**    |

```mermaid
flowchart TB
    T[".text — Code ab 0x0"]
    RO[".rodata — Konstanten, Strings"]
    D[".data — init. Globals"]
    BSS[".bss — _sbss .. _ebss, vom Startcode genullt"]
    FREI["... freier RAM (kein Heap) ..."]
    STK["Stack — waechst nach unten, _stack_top oben"]
    T --> RO
    RO --> D
    D --> BSS
    BSS --> FREI
    FREI --> STK
```

Zwei Punkte sind bare-metal überlebenswichtig und wurden in [G8.9](G8-compiler-linker.md)
und [S12.2](S12-bare-metal-workflow.md) schon hergeleitet — hier nur die Konsequenz für
*deinen C-Code*:

- **`.bss` ist beim Start nur dann 0, wenn der Startcode es nullt.** Der C-Standard
  *verspricht* dir `static int zaehler;` == 0 — aber dieses Versprechen hält bare-metal
  allein der Startcode `start_main.S`. Verlässt du dich im C-Code auf genullte Globals,
  verlässt du dich auf den Startcode.
- **Der Stack hat eine feste Obergrenze** (`_stack_top`, oberes RAM-Ende) und wächst
  nach unten in Richtung `.bss`. Zu große lokale Arrays oder zu tiefe Rekursion lassen
  ihn in die Daten hineinwachsen — ein **Stack-Overflow** ohne jede Fehlermeldung (mehr
  dazu in [CP3](CP3-c-debuggen.md)).

## CP1.11 Die „kein-malloc"-Welt

Mit `-nostdlib` (siehe [CP2](CP2-c-compilieren-toolchain.md)) gibt es **kein `malloc`,
kein `free`, keinen Heap**. `malloc` bräuchte einen `sbrk`-Systemaufruf an ein
Betriebssystem — das es nicht gibt. Rufst du `malloc` auf, bricht schon das **Linken**
mit `undefined reference to malloc` ab.

Stattdessen arbeitet bare-metal-Code mit **festen Puffern**:

```c
/* FALSCH bare-metal: */
char *buf = malloc(512);          /* undefined reference beim Linken          */

/* RICHTIG: fester Puffer als globales oder lokales Array */
static uint8_t sektor[512];       /* 512 Byte, einmal fest reserviert (.bss)  */
uint8_t  kurz[16];                /* kleiner Puffer auf dem Stack (lokal)      */
```

Faustregeln für die malloc-freie Welt:

- **Größe im Voraus kennen.** Statt dynamisch zu wachsen, dimensioniert man den Puffer
  auf das bekannte Maximum (ein SD-Sektor = 512 Byte, eine UART-Zeile = z. B. 128
  Byte).
- **Große Puffer global/`static`** (landen in `.bss`, kosten keinen Stack). Kleine,
  kurzlebige Puffer lokal (auf dem Stack).
- **Wer Speicherverwaltung braucht**, baut einen winzigen eigenen „Bump-Allocator": ein
  Zeiger, der durch einen festen Block wandert — aber nie zurückgibt. Das reicht für
  z. B. Seitentabellen, die bis zum Reset leben.

## CP1.12 Inline-Assembler: `__asm__ volatile`

Manches geht in reinem C nicht — vor allem der Zugriff auf **CSRs**
(Control-and-Status-Register wie `mstatus`, `mie`, `mtvec`, `mcause`). Dafür bettet man
einzelne Assembler-Befehle direkt in C ein: **inline-Assembler**. Die echte Firmware
`board_boot.c` nutzt ihn für genau diese CSR-Zugriffe:

```c
#define CSRS(csr,v) __asm__ volatile("csrs "#csr",%0"::"r"(v))  /* Bits setzen   */
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))  /* ganz schreiben*/

CSRW(mtvec, (unsigned)&m_isr);   /* Trap-Vektor auf die ISR setzen              */
CSRS(mstatus, (1u<<3));          /* mstatus-Bit 3 (MIE) setzen                  */
```

Und zum **Lesen** eines CSR (hier `mcause` in der Interrupt-Routine):

```c
unsigned c;
__asm__ volatile("csrr %0, mcause" : "=r"(c));   /* mcause -> C-Variable c */
```

Der Aufbau eines `__asm__`-Blocks hat **vier durch `:` getrennte Teile**:

```c
__asm__ volatile( "befehl %0, %1"   /* 1. der Assembler-Text, %0/%1 = Operanden */
                : "=r"(ausgabe)      /* 2. Ausgänge  ("=r" = Ergebnis in Register) */
                : "r"(eingabe)       /* 3. Eingänge  ("r"  = Wert in ein Register)  */
                : "memory" );        /* 4. Clobbers  (was sonst noch verändert wird)*/
```

- **`%0`, `%1`** sind Platzhalter, die der Compiler durch echte Register ersetzt.
- **`"=r"`** (mit `=`) ist ein **Ausgabe**-Operand, **`"r"`** (ohne `=`) ein
  **Eingabe**-Operand. `r` heißt „leg den Wert in irgendein Register".
- **`#csr`** im Makro ist der Präprozessor-Operator „als Text einsetzen" (Stringify):
  `CSRW(mtvec, …)` wird zu `"csrw mtvec,%0"`.

⚠️ **Warum `volatile` am `__asm__`?** Wie bei MMIO (CP1.3) sagt `volatile` auch hier:
„Diesen Befehl **nicht wegoptimieren und nicht verschieben**." Ein `csrw mtvec` hat
keinen sichtbaren Rückgabewert, den der Compiler „braucht" — ohne `volatile` dürfte er
ihn für überflüssig halten und streichen. Fast jeder inline-Assembler mit Nebenwirkung
ist deshalb `volatile`.

🔧 **Ganze Befehle einbetten.** Für Barrieren oder Spezialbefehle ohne Operanden reicht
die kurze Form:

```c
__asm__ volatile("fence");    /* Speicherbarriere                     */
__asm__ volatile("wfi");      /* wait-for-interrupt: CPU bis IRQ anhalten */
__asm__ volatile("ecall");    /* Supervisor-Call (Trap nach M-Mode)   */
```

## CP1.13 Zusammenfassung

- **Feste Breiten** (`uint32_t`, `uint8_t`, `<stdint.h>`): ein Register ist exakt 32
  Bit — der C-Typ muss passen. `unsigned` ist auf diesem ILP32-ABI 32 Bit, deshalb
  benutzt die Projekt-Firmware es gleichbedeutend.
- **`volatile`** ist bare-metal das wichtigste Schlüsselwort: Es verbietet dem Compiler,
  Register-Zugriffe wegzuoptimieren. **Jeder MMIO-Zugriff ist `volatile`** — ohne das
  hängt oder stolpert die Firmware erst unter `-O1`.
- **Zeiger** sind der Zugriff auf feste Adressen; **Zeigerarithmetik** rechnet in
  Typ-Einheiten (`uint32_t* + 1` = +4 Byte). `SDRAM[i]` = Wort `i` ab Basis.
- **Bitmanipulation**: `& (1u<<n)` prüft, `|= (1u<<n)` setzt, `&= ~(1u<<n)` löscht,
  `& 0x3Fu` maskiert ein Feld. Read-Modify-Write erhält die anderen Bits.
- **MMIO-Idiom**: `#define REG (*(volatile unsigned*)0x…)` — Adresse → `volatile`-Zeiger
  → dereferenzieren → wie eine Variable benutzen.
- **Endianness** little-endian (Byte 0 unten), sichtbar in `bin2hex.py`. **Alignment**:
  32-Bit-Zugriffe auf durch 4 teilbare Adressen; `ALIGN(4)`/`aligned(…)` erzwingen es.
- **Structs**: der Compiler fügt **Padding** ein; `__attribute__((packed))` schaltet es
  für Dateiformate ab — handelt sich dabei aber unaligned Zugriffe ein.
- **Speicherlayout**: text/rodata/data im Image, **`.bss` nullt der Startcode**, Stack
  wächst von oben nach unten, **kein Heap / kein `malloc`** → feste Puffer.
- **Inline-Assembler** (`__asm__ volatile`) für CSRs und Spezialbefehle; vier Teile
  (Text, Ausgänge, Eingänge, Clobbers), `volatile` schützt vor Wegoptimieren.

Damit kennst du die Sprach-Bausteine. Im nächsten Teil wird daraus ein echtes Programm:
**[CP2 — Compilieren und Toolchain](CP2-c-compilieren-toolchain.md).**

---

*Siehe auch: [G8 – Compiler & Linker](G8-compiler-linker.md),
[G10 – MMIO und Busse](G10-mmio-busse.md),
[S12 – Bare-Metal-Workflow](S12-bare-metal-workflow.md),
[B – Speicherkarte](B-speicherkarte.md).*
