# PS2 – Die PS/2-Schnittstelle (Tastatur)

## 1. Einleitung: wozu PS/2?

Ein Prozessor, der rechnen kann, aber keine Eingabe entgegennimmt, bleibt für einen
Menschen eine Blackbox. Sobald das Projekt eine Tastatur (oder eine Maus) anschließen
will, braucht es eine Schnittstelle, die Tastendrücke in Bytes verwandelt, die die CPU
lesen kann. Genau das leistet die hier beschriebene, selbstgebaute und verifizierte
**PS/2-Schnittstelle** – ein Empfänger, der von einer Standardtastatur gesendete
*Scancodes* einsammelt und über wenige speicher-gemappte Register bereitstellt.

PS/2 ist dafür ein idealer Einstieg. Der Bus ist bewusst einfach: Er kommt mit
**zwei Leitungen** aus (Takt und Daten), läuft langsam genug, um ihn ohne spezielle
Hochgeschwindigkeits-Logik abzutasten, und das angeschlossene Gerät erzeugt den Takt
selbst – der Prozessor muss nur zuhören. Im Vergleich zu USB (einem komplexen,
paketorientierten Protokoll mit Enumeration, Endpunkten und differenziellen Leitungen)
lässt sich PS/2 mit einem knappen Stück Verilog vollständig verstehen und nachbauen.
Wer PS/2 begriffen hat, hat das Grundmuster jeder getakteten seriellen Eingabe
verstanden: synchronisieren, Flanken erkennen, Bits sammeln, prüfen.

Dieses Kapitel baut von unten nach oben auf. Zuerst das Protokoll auf dem Draht
(Abschnitt 2), dann der Hardware-Empfänger `ps2_rx.v` (Abschnitt 3) und seine
Register (Abschnitt 4), danach die Programmierung in C inklusive Übersetzung von
Scancodes in Zeichen (Abschnitt 5), die Verifikation (Abschnitt 6) und zum Schluss –
ehrlich – die Grenzen der jetzigen Implementierung (Abschnitt 7).

---

## 2. Das PS/2-Protokoll

### 2.1 Zwei Drähte, vom Gerät getaktet

Der PS/2-Bus ist ein **serieller 2-Draht-Bus**. Die beiden Signalleitungen sind:

| Leitung    | Richtung (hier) | Funktion                                        |
|------------|-----------------|-------------------------------------------------|
| `ps2_clk`  | Gerät → Host    | Taktsignal, erzeugt von der Tastatur            |
| `ps2_data` | Gerät → Host    | serielle Datenleitung, ein Bit pro Taktschritt  |

Entscheidend ist: **Das Gerät taktet, nicht der Host.** Die Tastatur gibt den Takt
vor (typisch **~10–16 kHz**), und der Host (unser Core) tastet die Datenleitung passend
dazu ab. Das vereinfacht die Host-Seite erheblich – es gibt keine Baudrate einzustellen
wie bei UART; man folgt einfach dem fremden Takt.

Beide Leitungen sind **Open-Collector** (offener Kollektor): Jeder Teilnehmer kann die
Leitung nur aktiv nach *low* ziehen; nach *high* zieht sie ein Pull-up-Widerstand. Der
**Ruhezustand (Idle) ist daher high** auf beiden Leitungen. Diese Eigenschaft erlaubt
es später auch dem Host, die Leitung zu belegen (für Host-zu-Gerät-Kommandos) – in
unserer Implementierung nutzen wir sie aber nur passiv: Wir hören zu.

### 2.2 Der 11-Bit-Frame (Gerät → Host)

Jedes Byte, das die Tastatur sendet, wird in einen festen Rahmen aus **11 Bit**
verpackt. Die Reihenfolge und Bedeutung:

| Bitposition | Name        | Wert / Bedeutung                              |
|-------------|-------------|-----------------------------------------------|
| 1           | Startbit    | immer `0` (zeigt Beginn an, Idle war `1`)     |
| 2           | Datenbit 0  | Nutzdaten, **LSB zuerst**                     |
| 3           | Datenbit 1  | Nutzdaten                                     |
| 4           | Datenbit 2  | Nutzdaten                                     |
| 5           | Datenbit 3  | Nutzdaten                                     |
| 6           | Datenbit 4  | Nutzdaten                                     |
| 7           | Datenbit 5  | Nutzdaten                                     |
| 8           | Datenbit 6  | Nutzdaten                                     |
| 9           | Datenbit 7  | Nutzdaten, **MSB zuletzt**                    |
| 10          | Paritätsbit | Odd-Parity über die 8 Datenbits               |
| 11          | Stopbit     | immer `1`                                     |

Die 8 Nutzdatenbits kommen also **LSB zuerst**: Zuerst das niederwertigste Bit des
Scancodes, zuletzt das höchstwertige. Wer Bits in der falschen Reihenfolge einsammelt,
bekommt am Ende den Scancode bitverdreht – eine klassische Fehlerquelle.

### 2.3 Odd-Parity

Das Paritätsbit dient der einfachen Fehlererkennung. PS/2 verwendet **Odd-Parity
(ungerade Parität)**: Die Anzahl der Einsen unter den **8 Datenbits plus dem
Paritätsbit** ist stets **ungerade**. Das Gerät setzt das Paritätsbit entsprechend; der
Host prüft es.

Rechnerisch ist das ein XOR: Verknüpft man alle 8 Datenbits und das Paritätsbit per
XOR (`^`), muss bei korrekter Übertragung `1` herauskommen. Kommt `0` heraus, ist ein
Bit gekippt – ein **Paritätsfehler**. Zwei Beispiele:

| Scancode | Binär (8 Datenbits) | Anzahl Einsen in Daten | Paritätsbit | Einsen gesamt |
|----------|---------------------|------------------------|-------------|---------------|
| `0x1C` (A) | `0001 1100`       | 3 (ungerade)           | `0`         | 3 (ungerade)  |
| `0x32` (B) | `0011 0010`       | 3 (ungerade)           | `0`         | 3 (ungerade)  |
| `0x10`     | `0001 0000`       | 1 (ungerade)           | `0`         | 1 (ungerade)  |
| `0x03`     | `0000 0011`       | 2 (gerade)             | `1`         | 3 (ungerade)  |

Immer wenn die Datenbits schon eine ungerade Anzahl Einsen haben, ist das Paritätsbit
`0`; bei gerader Anzahl ist es `1`, um die Gesamtzahl ungerade zu machen.

### 2.4 Abtastung an der fallenden Flanke

Das Gerät legt jedes Bit stabil an `ps2_data` an, während `ps2_clk` high ist, und zieht
dann `ps2_clk` nach low. Der **Host tastet `ps2_data` an der FALLENDEN Clock-Flanke ab**
– also im Moment des high→low-Übergangs von `ps2_clk`. Zu diesem Zeitpunkt ist das
Datenbit garantiert gültig. Das ist die zentrale Regel der Host-Seite: *fallende
Flanke erkennen, Datenbit übernehmen.* Alles Weitere ist Buchhaltung.

---

## 3. Der Hardware-Empfänger `ps2_rx.v`

Der Empfänger `src/cores/ps2_rx.v` setzt genau die Regeln aus Abschnitt 2 um. Seine
Schnittstelle:

```verilog
module ps2_rx (
    input  wire       clk,       // schneller Systemtakt
    input  wire       resetn,
    input  wire       ps2_clk,   // vom Geraet (Idle = 1), langsam & asynchron
    input  wire       ps2_data,  // vom Geraet (Idle = 1)
    output reg  [7:0] scancode,  // zuletzt empfangenes Byte
    output reg        valid,     // 1 Takt high bei vollstaendigem, korrektem Frame
    output reg        perr       // Paritaetsfehler (gueltig zusammen mit valid)
);
```

Das Modul arbeitet komplett im schnellen **Systemtakt** `clk` und beobachtet die
langsamen PS/2-Leitungen. Es besteht aus vier Teilen.

### 3.1 Synchronisierer und Flankenerkennung

`ps2_clk` ist asynchron zum Systemtakt und langsam. Würde man es direkt als Takt oder
in Vergleichen verwenden, drohen *metastabile* Zustände. Deshalb schiebt der Core das
Signal zunächst durch ein Schieberegister in die Systemtaktdomäne:

```verilog
reg [2:0] clk_sync;
clk_sync <= {clk_sync[1:0], ps2_clk};              // jeden Systemtakt nachschieben
wire falling = (clk_sync[2] && !clk_sync[1]);      // high gefolgt von low = fallende Flanke
```

`clk_sync` hält die letzten drei abgetasteten Werte von `ps2_clk`. War der ältere Wert
`1` und der neuere `0`, liegt eine **fallende Flanke** vor – `falling` wird genau einen
Systemtakt lang high. So wird aus dem fremden Takt ein sauberes, ein Takt breites
Ereignis im eigenen Taktbereich.

### 3.2 Bitsammler

Bei jeder fallenden Flanke übernimmt der Core das aktuelle Datenbit in ein
11-Bit-Schieberegister `sh` und zählt mit `bitcnt`:

```verilog
end else if (falling) begin
    if (bitcnt == 4'd10) begin
        ...                      // 11. Bit erreicht -> auswerten (siehe 3.3)
    end else begin
        sh[bitcnt] <= ps2_data;  // Bit an Position bitcnt ablegen
        bitcnt <= bitcnt + 4'd1;
    end
end
```

`sh[0]` nimmt das Startbit auf, `sh[1]` bis `sh[8]` die acht Datenbits (LSB in `sh[1]`),
`sh[9]` das Paritätsbit. Beim elften abgetasteten Bit (Stopbit) ist der Frame komplett.

### 3.3 Paritätsprüfung und Ausgabe

Ist `bitcnt` bei 10 angekommen, wird der Frame ausgewertet. Die acht Datenbits liegen in
`sh[8:1]`, das Paritätsbit in `sh[9]`:

```verilog
if (bitcnt == 4'd10) begin
    scancode <= sh[8:1];        // Datenbits als Byte
    perr     <= ~(^sh[9:1]);    // Odd-Parity: XOR ueber Daten+Paritaet muss 1 sein
    valid    <= 1'b1;           // genau einen Takt lang
    bitcnt   <= 4'd0;           // bereit fuer das naechste Frame
end
```

`^sh[9:1]` ist die XOR-Reduktion über die acht Datenbits **und** das Paritätsbit. Bei
korrekter Odd-Parity ergibt das `1`; die Negation `~` macht daraus `perr = 0` (kein
Fehler). Ist ein Bit gekippt, wird das XOR `0` und `perr = 1`.

Der Ausgang `valid` ist ein **Ein-Takt-Puls**: Er ist genau einen Systemtakt lang high,
sobald ein vollständiger Frame vorliegt. Gleichzeitig stehen `scancode` und `perr`
bereit. Der umgebende SoC muss diesen Puls auffangen und speichern – siehe Abschnitt 4.

### 3.4 Zusammenspiel

| Baustein           | Signale                 | Aufgabe                                        |
|--------------------|-------------------------|------------------------------------------------|
| Synchronisierer    | `clk_sync`              | `ps2_clk` sicher in die Systemtaktdomäne holen |
| Flankenerkennung   | `falling`               | high→low-Übergang als Ein-Takt-Puls melden     |
| Bitsammler         | `sh`, `bitcnt`          | 11 Bit an der fallenden Flanke einsammeln      |
| Paritätsprüfung    | `perr`                  | Odd-Parity per XOR kontrollieren               |
| Ausgabe            | `scancode`, `valid`     | fertiges Byte + Ein-Takt-Gültigpuls            |

---

## 4. MMIO-Registerkarte

Der Puls `valid` ist flüchtig – die CPU kann ihn nicht rechtzeitig „erwischen“. Deshalb
fängt der Test-SoC `soc_ps2_top.v` den Scancode in einem Register ab und setzt ein
**avail**-Flag, das gesetzt bleibt, bis die Software es quittiert. Die Logik dahinter:

```verilog
if (ps2_valid) begin code_r<=ps2_code; perr_r<=ps2_perr; avail<=1'b1; end  // Frame merken
if (is_ps2 && access && is_write && poff==8'h08) avail<=1'b0;              // ACK loescht avail
```

Nach außen sind drei Register speicher-gemappt, Basisadresse **`0x0200_B000`**:

| Offset | Adresse       | Zugriff | Name       | Bedeutung                                        |
|--------|---------------|---------|------------|--------------------------------------------------|
| `0x00` | `0x0200_B000` | R       | `PS2_DATA` | letzter empfangener Scancode (Bits 7:0)          |
| `0x04` | `0x0200_B004` | R       | `PS2_STAT` | Bit0 = `avail`, Bit1 = Paritätsfehler (`perr`)   |
| `0x08` | `0x0200_B008` | W       | `PS2_ACK`  | Schreiben quittiert und löscht `avail`           |

Der typische Ablauf aus Software-Sicht:

1. `PS2_STAT` lesen und auf **Bit0 (`avail`)** warten.
2. Ist `avail` gesetzt, den Scancode aus `PS2_DATA` lesen und **Bit1 (`perr`)** aus
   `PS2_STAT` auf einen Paritätsfehler prüfen.
3. `PS2_ACK` beschreiben (irgendein Wert), um `avail` zu löschen und das nächste Byte
   zuzulassen.

---

## 5. Programmierung

### 5.1 Der Treiber `ps2_get()`

Der verifizierte Treiber liest genau nach dem obigen Ablauf ein Byte, meldet einen
etwaigen Paritätsfehler und quittiert:

```c
#define PS2_DATA (*(volatile unsigned int*)0x0200B000u)
#define PS2_STAT (*(volatile unsigned int*)0x0200B004u)   // Bit0=avail, Bit1=perr
#define PS2_ACK  (*(volatile unsigned int*)0x0200B008u)

// Blockiert bis ein Scancode da ist, liefert ihn, quittiert. perr meldet Paritaetsfehler.
static unsigned ps2_get(unsigned* perr){
    while(!(PS2_STAT & 1u)){}        // warten auf avail
    unsigned s = PS2_STAT, code = PS2_DATA & 0xFFu;
    *perr = (s>>1)&1u;
    PS2_ACK = 1u;                    // avail loeschen
    return code;
}
```

Zeile für Zeile:

| Zeile                                   | Was passiert                                                        |
|-----------------------------------------|---------------------------------------------------------------------|
| `while(!(PS2_STAT & 1u)){}`             | Pollt Bit0 (`avail`), bis ein neuer Scancode vorliegt – blockierend. |
| `unsigned s = PS2_STAT, code = PS2_DATA & 0xFFu;` | Status und Scancode in einem Zug lesen; nur die unteren 8 Bit sind Daten. |
| `*perr = (s>>1)&1u;`                    | Bit1 des Status isolieren = Paritätsfehler-Flag an den Aufrufer.    |
| `PS2_ACK = 1u;`                         | Schreibt irgendetwas nach `PS2_ACK`; löscht `avail` in der Hardware. |
| `return code;`                          | Liefert den rohen Scancode zurück.                                  |

Die drei Register sind `volatile` deklariert, weil sich ihr Inhalt außerhalb des
Programmflusses ändert (die Hardware schreibt hinein). Ohne `volatile` dürfte der
Compiler die Pollschleife „wegoptimieren“ – ein klassischer Fehler bei
hardwarenaher Programmierung.

### 5.2 Scancodes verstehen: Make, Break, Erweiterungen

`ps2_get()` liefert **rohe Scancodes**, keine Zeichen. Die Tastatur sendet
**Scancode-Set 2** (den Standard-Satz von PS/2-Tastaturen). Drei Dinge sind zu
beachten:

- **Make-Code:** Jede Taste hat beim *Drücken* einen Make-Code. Beispiele:

  | Taste | Make-Code |
  |-------|-----------|
  | A     | `0x1C`    |
  | B     | `0x32`    |
  | C     | `0x21`    |
  | D     | `0x23`    |
  | E     | `0x24`    |
  | Enter | `0x5A`    |
  | Space | `0x29`    |

- **Break-Code (Loslassen):** Wird eine Taste *losgelassen*, sendet die Tastatur den
  Präfix **`0xF0`** gefolgt vom Make-Code dieser Taste. Beispiel: A loslassen ergibt die
  Folge `0xF0, 0x1C`.

- **Erweiterte Tasten:** Pfeiltasten, rechte Strg/Alt u. a. kommen mit dem Präfix
  **`0xE0`** vor dem eigentlichen Code (beim Loslassen entsprechend `0xE0, 0xF0, …`).

Ein kleiner Zustandsautomat genügt, um diese Präfixe zu behandeln und nur beim *Drücken*
gewöhnlicher Tasten ein Zeichen auszugeben.

### 5.3 Beispiel: Scancodes in Zeichen übersetzen

Das folgende Programm liest fortlaufend Scancodes, überspringt Break-Sequenzen und
erweiterte Tasten und gibt für ein paar bekannte Tasten das zugehörige Zeichen aus.
Es ist mit demselben freistehenden RISC-V-Toolflow übersetzbar wie `test_ps2.c`
(siehe Abschnitt 6) und nutzt dessen UART-Ausgabe.

```c
#define UART_TX    (*(volatile unsigned int*)0x02000008u)
#define UART_STAT  (*(volatile unsigned int*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }

#define PS2_DATA (*(volatile unsigned int*)0x0200B000u)
#define PS2_STAT (*(volatile unsigned int*)0x0200B004u)   // Bit0=avail, Bit1=perr
#define PS2_ACK  (*(volatile unsigned int*)0x0200B008u)

static unsigned ps2_get(unsigned* perr){
    while(!(PS2_STAT & 1u)){}
    unsigned s = PS2_STAT, code = PS2_DATA & 0xFFu;
    *perr = (s>>1)&1u;
    PS2_ACK = 1u;
    return code;
}

// Kleine Scancode-Set-2-Tabelle (Make-Code -> Zeichen). 0 = unbekannt/ignorieren.
static char scancode_to_ascii(unsigned code){
    switch(code){
        case 0x1C: return 'a';   case 0x32: return 'b';   case 0x21: return 'c';
        case 0x23: return 'd';   case 0x24: return 'e';   case 0x2B: return 'f';
        case 0x1B: return 's';   case 0x1D: return 'w';
        case 0x29: return ' ';   case 0x5A: return '\n';
        default:   return 0;
    }
}

int main(void){
    unsigned perr, code;
    int brk = 0;      // naechster Code ist ein Break (Loslassen)?
    int ext = 0;      // naechster Code gehoert zu einer erweiterten Taste?
    ps("Tippe los (Set-2-Scancodes):\r\n");
    for(;;){
        code = ps2_get(&perr);
        if(perr) continue;              // defektes Byte verwerfen
        if(code == 0xE0){ ext = 1; continue; }   // Praefix erweiterte Taste
        if(code == 0xF0){ brk = 1; continue; }   // Praefix Loslassen
        if(brk){ brk = 0; ext = 0; continue; }   // Loslassen ignorieren wir hier
        if(ext){ ext = 0; continue; }            // erweiterte Tasten hier ignorieren
        char ch = scancode_to_ascii(code);       // nur echtes Druecken bleibt uebrig
        if(ch) pc(ch);
    }
    return 0;
}
```

Die Idee des Automaten: Trifft `0xE0` oder `0xF0` ein, wird nur ein Merker gesetzt und
der nächste Durchlauf abgewartet. Ein gesetzter `brk`-Merker lässt das folgende Byte
(den losgelassenen Make-Code) verfallen; ein gesetzter `ext`-Merker verwirft das
folgende Byte einer erweiterten Taste. Erst ein Byte ohne vorangehenden Präfix ist ein
echtes **Drücken** und wird über die kleine Tabelle in ein Zeichen übersetzt. So
entsteht aus dem rohen Scancode-Strom eine brauchbare Zeicheneingabe.

---

## 6. Verifikation

Die Schnittstelle ist nicht nur gedacht, sondern **simuliert und bestanden**. Das Skript
`sim_ps2.sh` übersetzt `test_ps2.c` für den RISC-V-Kern, baut den Test-SoC
`soc_ps2_top` zusammen mit dem Empfänger `ps2_rx.v` und einem **Tastatur-Verhaltensmodell**
`ps2_kbd_model.v` und lässt alles unter Icarus Verilog laufen.

Das Modell `ps2_kbd_model.v` spielt eine echte Tastatur nach: Es erzeugt selbst den
`ps2_clk`-Takt, legt die Datenbits an und sendet nach dem Reset autonom drei korrekt
geformte 11-Bit-Frames – die Make-Codes für **A, B, C**:

| Gesendetes Byte | Taste | Frame-Aufbau                                   |
|-----------------|-------|------------------------------------------------|
| `0x1C`          | A     | Start `0`, 8 Daten LSB-first, Odd-Parity, Stop `1` |
| `0x32`          | B     | wie oben                                       |
| `0x21`          | C     | wie oben                                       |

Das Modell legt die Bits bei high-Takt an und zieht den Takt dann nach low, sodass der
Empfänger – protokollgerecht – an der **fallenden Flanke** abtastet. `test_ps2.c` liest
die drei Scancodes über die MMIO-Register, vergleicht sie mit der Erwartung
`{0x1C, 0x32, 0x21}` und prüft, dass **kein Paritätsfehler** aufgetreten ist.

Ergebnis: **PASS 3/3** – alle drei Scancodes wurden bitgenau und paritätsrichtig
empfangen. Damit ist die gesamte Kette verifiziert: Frame-Erzeugung durch das Modell,
Synchronisierung und Flankenerkennung im Empfänger, Bitsammlung in korrekter
LSB-Reihenfolge, Odd-Parity-Prüfung und der Weg über `avail`/`PS2_ACK` bis in die
Software.

---

## 7. Ehrliche Grenze und Ausblick

So sauber die Kette funktioniert – die jetzige Implementierung ist bewusst minimal, und
das muss man kennen, bevor man sie „für echt“ einsetzt:

- **Kein FIFO.** Es gibt genau *einen* Puffer (`code_r` + `avail`). Trifft ein neuer
  Frame ein, bevor die CPU den vorigen Scancode gelesen und per `PS2_ACK` quittiert hat,
  überschreibt der neue den alten. Bei **schnellem Tippen** – schneller, als die Software
  pollt – **gehen Scancodes verloren**. Für ernsthaften Betrieb gehört ein kleiner
  **FIFO** (Ringpuffer) zwischen Empfänger und Register.

- **Kein Interrupt.** Die Software muss `PS2_STAT` aktiv pollen (`while(!(PS2_STAT&1))`).
  Das bindet die CPU und verschärft das Verlustproblem. Ein **Interrupt** (eine Leitung
  zum PLIC, ausgelöst bei `valid`) würde die CPU entlasten und sie nur dann wecken, wenn
  wirklich ein Byte da ist.

- **Nur Empfang (Device → Host).** Die Richtung **Host → Gerät** ist nicht implementiert.
  Damit lassen sich keine Kommandos an die Tastatur senden – etwa die **LEDs** (Caps/Num/
  Scroll Lock) setzen, die Wiederholrate einstellen oder eine Maus initialisieren. Dafür
  müsste der Host die (Open-Collector-)Leitungen selbst aktiv treiben und das etwas
  aufwändigere Host-zu-Gerät-Protokoll implementieren.

- **Maus.** Eine PS/2-Maus spricht dasselbe elektrische Protokoll, liefert aber
  mehrbyteige Bewegungspakete und benötigt eine Initialisierungssequenz (also
  Host-zu-Gerät). Der Empfänger `ps2_rx.v` könnte die Bytes bereits einsammeln; es fehlt
  die Paket- und Kommandologik darüber.

Als nächste Ausbaustufen bieten sich damit in natürlicher Reihenfolge an: **FIFO**
einziehen, **Interrupt** anbinden, **Host-zu-Gerät** ergänzen (LEDs, Init) und darauf
aufbauend **Maus-Unterstützung**. Das vorliegende Kapitel liefert dafür das verstandene
und verifizierte Fundament: ein Empfänger, der PS/2-Frames korrekt und paritätsgeprüft
in Scancodes verwandelt.
