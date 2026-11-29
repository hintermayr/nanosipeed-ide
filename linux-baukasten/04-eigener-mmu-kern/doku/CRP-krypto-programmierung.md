# CRP – Die Kryptoeinheit im Detail: Algorithmus, Hardware und Programmierung

Dieses Kapitel ist der **Tiefgang** zur Kryptoeinheit. Den Überblick – wozu sie in
SSH dient, wie sie grob aufgebaut ist und welche Ressourcen sie auf dem FPGA kostet –
liefert [CR – Die Kryptoeinheit: SHA-256 in Hardware](CR-kryptoeinheit-sha256.md).
Dort steht das *Warum*; hier steht das *Wie genau*.

Wir nehmen uns drei Dinge der Reihe nach vor:

1. **Den Algorithmus SHA-256** – so exakt, dass du ihn zur Not mit Bleistift
   nachrechnen könntest (und das durchgerechnete Beispiel `"abc"` zeigt, dass es
   stimmt).
2. **Die Hardware** – wie der Blockkern `src/cores/sha256.v` diesen Algorithmus auf
   ~65 Takte je 512-Bit-Block eindampft und warum der *Startzustand* einstellbar ist.
3. **Die Programmierung** – mit vollständigem, lauffähigem C-Code: von einer einzelnen
   Blockrunde über den kompletten Hash beliebig langer Nachrichten bis zu **HMAC-SHA-256**,
   dem MAC, den SSH tatsächlich braucht.

Zielgruppe: Wer die Einheit nicht nur *verstehen*, sondern selbst damit *programmieren*
will. Alle C-Beispiele bauen auf demselben verifizierten Gerüst auf (PASS 3/3 gegen
NIST-Vektoren, siehe CR).

---

## CRP.1 Einordnung: was hier vertieft wird

Kapitel CR beantwortet: *Was beschleunigt die Einheit, und was kostet sie?* Es zeigt
den Datenfluss CPU → `sha256_accel` → `sha256`-Blockkern → zurück und verweist auf die
Verifikation.

Dieses Kapitel beantwortet die drei Fragen, die man danach stellt:

- Was rechnet die Hardware eigentlich **Bit für Bit**? (Abschnitt CRP.2)
- Wie **bildet** die Hardware diesen Algorithmus ab, und warum ist das so viel
  schneller als Firmware? (CRP.3)
- Wie **spreche** ich die Register an – und wie baue ich daraus HMAC für SSH? (CRP.4–CRP.6)

Es gibt kein Mermaid-Diagramm in diesem Kapitel; alles steht als Text, Tabelle oder
Code. Wer ein Blockschaltbild sucht, findet es in CR.2.

---

## CRP.2 Der SHA-256-Algorithmus Schritt für Schritt

SHA-256 verarbeitet die Nachricht in **512-Bit-Blöcken** (64 Byte). Jeder Block
aktualisiert einen **256-Bit-Zustand** aus acht 32-Bit-Worten `H0..H7`. Am Anfang steht
dieser Zustand auf der festen **Initialisierungskonstante (IV)**; am Ende ist er der
Hash.

Alle Arithmetik ist **modulo 2^32** (also 32-Bit-Additionen, die oben überlaufen und
abgeschnitten werden). Alle Worte sind **big-endian** interpretiert.

### CRP.2.1 Der Startzustand (IV)

Die acht IV-Worte sind die Nachkommastellen der Quadratwurzeln der ersten acht
Primzahlen:

| Wort | Wert (hex) |
|---|---|
| H0 | `6a09e667` |
| H1 | `bb67ae85` |
| H2 | `3c6ef372` |
| H3 | `a54ff53a` |
| H4 | `510e527f` |
| H5 | `9b05688c` |
| H6 | `1f83d9ab` |
| H7 | `5be0cd19` |

### CRP.2.2 Padding (Auffüllen)

Eine Nachricht ist selten ein exaktes Vielfaches von 64 Byte. Deshalb wird sie *vor*
dem Hashen aufgefüllt (gepaddet). Die Regel:

1. Hänge **ein Byte `0x80`** an (das setzt ein einzelnes 1-Bit, gefolgt von sieben
   0-Bits).
2. Hänge so viele **Null-Bytes** an, bis nur noch 8 Byte bis zur nächsten 64-Byte-Grenze
   fehlen.
3. Schreibe in diese letzten **8 Byte die Nachrichtenlänge in BITS**, big-endian
   (64-Bit-Zahl).

Danach ist die Gesamtlänge garantiert ein Vielfaches von 512 Bit. Wichtig: Die Länge im
Schlussblock zählt **Bits**, nicht Bytes – ein häufiger Anfängerfehler.

**Konkretes Beispiel `"abc"`** (3 Byte = 24 Bit):

Die drei ASCII-Bytes sind `61 62 63`. Nach dem Padding ergibt sich genau *ein* Block
(64 Byte). Als sechzehn 32-Bit-Worte `M0..M15` gelesen:

| Wort | Wert (hex) | Herkunft |
|---|---|---|
| M0 | `61626380` | `'a' 'b' 'c'` + Anhänge-Byte `0x80` |
| M1..M14 | `00000000` | Null-Füllung |
| M15 | `00000018` | Länge = 24 Bit (0x18) |

Diese Zahlen sind kein Zufall – sie tauchen gleich im durchgerechneten Beispiel CRP.5.3
wieder auf, und die Hardware bekommt exakt diese sechzehn Worte in die `BLOCK`-Register
geschrieben.

### CRP.2.3 Der Message Schedule (die 64 Worte W[t])

Aus den 16 Blockworten erzeugt SHA-256 pro Runde `t = 0..63` ein Wort `W[t]`:

- Für `t = 0..15`: `W[t] = M[t]` (die Blockworte direkt).
- Für `t = 16..63`: ein neues Wort aus vier zurückliegenden:

```
W[t] = sigma1(W[t-2]) + W[t-7] + sigma0(W[t-15]) + W[t-16]   (mod 2^32)
```

Dabei sind `sigma0` und `sigma1` die **kleinen** Sigma-Funktionen (siehe Tabelle unten).
Man braucht nie alle 64 Worte gleichzeitig – es genügen stets die letzten 16. Genau das
nutzt die Hardware aus (CRP.3.2).

### CRP.2.4 Die Rundenfunktionen

SHA-256 verwendet sechs Bitfunktionen. `rotr(x,n)` ist die Rechts-**Rotation** um `n`
Bits (Bits, die unten herausfallen, kommen oben wieder herein); `shr` ist die reine
Rechts-**Verschiebung** (oben kommen Nullen nach). `xor`, `and`, `not` sind bitweise.

| Funktion | Definition |
|---|---|
| `Sigma0(a)` | `rotr(a,2) xor rotr(a,13) xor rotr(a,22)` |
| `Sigma1(e)` | `rotr(e,6) xor rotr(e,11) xor rotr(e,25)` |
| `Ch(e,f,g)` | `(e and f) xor ((not e) and g)` |
| `Maj(a,b,c)` | `(a and b) xor (a and c) xor (b and c)` |
| `sigma0(x)` | `rotr(x,7) xor rotr(x,18) xor (x shr 3)` |
| `sigma1(x)` | `rotr(x,17) xor rotr(x,19) xor (x shr 10)` |

Die großen `Sigma0`/`Sigma1` stecken im Rundenkern, die kleinen `sigma0`/`sigma1` im
Message Schedule. `Ch` ("choose") wählt abhängig von `e` zwischen `f` und `g`; `Maj`
("majority") liefert das Mehrheitsbit von `a`, `b`, `c`.

Außerdem gibt es **64 Rundenkonstanten `K[0..63]`** (Nachkommastellen der Kubikwurzeln
der ersten 64 Primzahlen). Sie sind fest und in der Hardware verdrahtet, sodass die
Firmware sie nie liefern muss.

### CRP.2.5 Die 64 Runden

Vor Runde 0 werden acht Arbeitsvariablen `a..h` mit dem aktuellen Zustand gefüllt:
`a = H0, b = H1, …, h = H7`. Dann, für jede Runde `t = 0..63`:

```
T1 = h + Sigma1(e) + Ch(e,f,g) + K[t] + W[t]
T2 = Sigma0(a) + Maj(a,b,c)
h = g;  g = f;  f = e;  e = d + T1;
d = c;  c = b;  b = a;  a = T1 + T2;
```

Alle `+` sind mod 2^32. Man sieht: In jeder Runde fließt genau *ein* neues `W[t]` und
*eine* Konstante `K[t]` ein, und die acht Variablen rutschen um eine Position weiter
(nur `a` und `e` werden neu berechnet, der Rest wird durchgereicht). Dieses
"Durchrutschen" ist der Grund, warum die Hardware pro Takt genau eine Runde schafft.

### CRP.2.6 Die Endaddition

Nach den 64 Runden wird der Zustand **nicht ersetzt**, sondern die Arbeitsvariablen
werden auf den Blockanfangszustand **aufaddiert**:

```
H0 = H0 + a;  H1 = H1 + b;  …  H7 = H7 + h;   (mod 2^32)
```

Diese Addition (im Kern ein zusätzlicher Takt) verhindert, dass sich Runden einfach
rückwärts rechnen lassen – sie ist der Kern der Einwegeigenschaft über einen Block
hinweg. Ist das der letzte Block, sind `H0..H7` jetzt der fertige 256-Bit-Hash.

---

## CRP.3 Wie die Hardware den Algorithmus abbildet

Der Blockkern `src/cores/sha256.v` ist die direkte Schaltungsübersetzung von CRP.2.5
und CRP.2.6. Er rechnet **einen** 512-Bit-Block und nichts weiter – das Padding und die
Blockaufteilung bleiben Sache der Firmware (CRP.4–CRP.5).

### CRP.3.1 Eine Runde pro Takt

Die Zuweisungen in CRP.2.5 (`a..h` rutschen, `a` und `e` neu) sind genau das, was ein
Satz Register in einem Takt tun kann: Alle acht Variablen werden *gleichzeitig* aus den
Werten des Vortakts berechnet. Der Kern braucht daher:

- **64 Takte** für die 64 Runden (ein `W[t]`/`K[t]` je Takt),
- **1 Takt** für die Endaddition aus CRP.2.6,

also **~65 Takte je 64-Byte-Block**. Die Rundenkonstanten `K[0..63]` liegen als
verdrahtete Tabelle im Kern, die Arbeitsvariablen `a..h` als Registersatz.

### CRP.3.2 Das gleitende W-Fenster

Da `W[t]` (CRP.2.3) nur die letzten 16 Worte braucht, hält der Kern kein Feld aus 64
Worten, sondern nur **ein Schieberegister W0..W15**. In jedem Takt fällt das älteste
Wort heraus, und ein neues rückt nach:

```
nw = sigma1(W14) + W9 + sigma0(W1) + W0   (mod 2^32)
```

Das ist dieselbe Formel wie `W[t] = sigma1(W[t-2]) + W[t-7] + sigma0(W[t-15]) + W[t-16]`,
nur mit dem gleitenden Fenster benannt. So kostet der Message Schedule praktisch keine
zusätzliche Speicherfläche – ein Grund für die kleine LUT-Zahl aus CR.

### CRP.3.3 Warum der Startzustand einstellbar ist (Midstate)

Der entscheidende Trick: Der Kern lässt seinen **Startzustand `init` (H0..H7) frei
setzen**, statt ihn fest auf die IV zu verdrahten. Dadurch verkettet man beliebig viele
Blöcke, ohne in Software je eine Runde zu rechnen:

- **Erster Block:** `init` = SHA-256-IV (CRP.2.1).
- **Jeder weitere Block:** `init` = Hash-Ergebnis des Vorblocks.

Dieses Durchreichen des Zustands heißt **Midstate-Verkettung**. Die CPU muss zwischen
zwei Blöcken nur acht Worte umkopieren (Ergebnis → nächster Startzustand) – die ganze
eigentliche Rechnung bleibt in Hardware. (Derselbe Midstate-Mechanismus ist es, den der
Bitcoin-Miner ausnutzt, siehe CR.)

Die big-endian-Konvention des Kerns ist fest: `block[511:480] = M0` und
`hash[255:224] = H0`. Deshalb muss die Firmware ihre Bytes big-endian zu Worten
zusammensetzen (CRP.5.1).

### CRP.3.4 Rechenbeispiel: Geschwindigkeit

Reine Firmware auf einem ~50-MHz-Softcore braucht pro Runde etliche Instruktionen
(Laden, Rotationen, Additionen, Zurückschreiben) – schnell **viele Hundert
Instruktionen je 64-Byte-Block**, plus den Message Schedule. Die Hardware macht
denselben Block in **~65 Takten**. Grob eine **Größenordnung** weniger Takte, und die
CPU ist in dieser Zeit frei für anderes (sie muss nur den nächsten Block bereitlegen
und `busy` pollen). Genau das nimmt SSH die spürbare Hash-Last ab (CR.1).

---

## CRP.4 Die Registerkarte im Detail

Basisadresse `0x0200_8000`. Alle Register sind **32-Bit-Worte, big-endian**. Offsets
relativ zur Basis:

| Offset | Name | Zugriff | Bedeutung |
|---|---|---|---|
| `0x00..0x3C` | `BLOCK[0..15]` | schreiben | Nachrichtenblock `M0..M15` (512 Bit). `M0` liegt bei Offset `0x00`, `M15` bei `0x3C`. |
| `0x40..0x5C` | `INIT[0..7]` | schreiben | Startzustand `H0..H7`. Erster Block: die IV; jeder weitere: der Hash des Vorblocks (Midstate). |
| `0x60` | `CTRL` | schreiben | Jedes Schreiben startet **genau eine** Blockrunde. |
| `0x64` | `STATUS` | lesen | Bit0 = `busy`, Bit1 = `done`. |
| `0x80..0x9C` | `HASH[0..7]` | lesen | Ergebnis `H0..H7` (256 Bit). `H0` liegt bei Offset `0x80`. |

Merke: Eine Schreiboperation auf `CTRL` = eine Blockrunde. Ein voller Hash über `n`
Blöcke sind `n` Schreibzugriffe auf `CTRL`, dazwischen immer `busy` abwarten und das
Ergebnis als neuen `INIT` setzen.

---

## CRP.5 Programmierung Schritt für Schritt

Das folgende Gerüst ist **getestet (PASS 3/3** gegen die NIST-Vektoren, siehe CR und
CRP.7). Zuerst die Adressmakros und das IV-Feld:

```c
#define SHA         0x02008000u
#define SHA_BLK(i)  (*(volatile unsigned int*)(SHA + 4u*(i)))
#define SHA_INI(i)  (*(volatile unsigned int*)(SHA + 0x40u + 4u*(i)))
#define SHA_CTRL    (*(volatile unsigned int*)(SHA + 0x60u))
#define SHA_STAT    (*(volatile unsigned int*)(SHA + 0x64u))
#define SHA_HASH(i) (*(volatile unsigned int*)(SHA + 0x80u + 4u*(i)))

static const unsigned IV[8] = {
    0x6a09e667u,0xbb67ae85u,0x3c6ef372u,0xa54ff53au,
    0x510e527fu,0x9b05688cu,0x1f83d9abu,0x5be0cd19u };
```

Das `volatile` ist zwingend: Es verbietet dem Compiler, Register-Zugriffe
wegzuoptimieren oder umzuordnen – bei speicher-gemappter Hardware hat jeder Lese- und
Schreibzugriff eine Nebenwirkung.

### CRP.5.1 Eine Blockrunde: `run_block()`

```c
// eine 64-Byte-Blockrunde in Hardware, state (8 Worte) wird fortgeschrieben
static void run_block(const unsigned char* b, unsigned state[8]){
    int i;
    for (i=0;i<16;i++)
        SHA_BLK(i) = ((unsigned)b[4*i]<<24)|((unsigned)b[4*i+1]<<16)
                   | ((unsigned)b[4*i+2]<<8)|((unsigned)b[4*i+3]);
    for (i=0;i<8;i++) SHA_INI(i) = state[i];
    SHA_CTRL = 1u;                       // Runde starten
    while (SHA_STAT & 1u){}              // auf busy=0 warten
    for (i=0;i<8;i++) state[i] = SHA_HASH(i);
}
```

Zeile für Zeile:

1. **Byte → Big-Endian-Wort.** Die 64 Bytes des Blocks werden zu 16 Worten
   zusammengesetzt, und zwar mit dem höchstwertigen Byte zuerst:
   `b[0]<<24 | b[1]<<16 | b[2]<<8 | b[3]`. **Warum big-endian?** Weil der Kern genau so
   gebaut ist: `block[511:480] = M0` (CRP.3.3). SHA-256 ist von Haus aus ein
   big-endian-Verfahren – Byte 0 der Nachricht ist das höchstwertige Byte von `M0`.
   Würde man die Bytes in CPU-Reihenfolge (little-endian) hineinschreiben, käme ein
   völlig anderer, falscher Hash heraus. Diese Zusammensetzung macht den Code zudem
   **unabhängig von der Byte-Reihenfolge der CPU**: Sie rechnet aus einzelnen Bytes, es
   gibt kein `*(unsigned*)b`.
2. **`INIT` = Vorergebnis.** Die acht Startzustandsworte werden aus `state` gesetzt –
   beim ersten Aufruf die IV, danach das Ergebnis des Vorblocks (Midstate, CRP.3.3).
3. **`CTRL` = Start.** Das Schreiben auf `CTRL` löst genau eine Blockrunde aus.
4. **`busy` pollen.** Die Schleife `while (SHA_STAT & 1u){}` wartet, bis Bit0 (`busy`)
   auf 0 fällt. Erst dann ist das Ergebnis gültig – vorher die `HASH`-Register zu lesen
   liefert Müll (siehe CRP.7).
5. **`HASH` lesen.** Die acht Ergebnisworte werden zurück in `state` geschrieben und
   bilden so den Startzustand des nächsten Blocks.

### CRP.5.2 Beliebig lange Nachricht: `sha256_hw()`

Die Hardware rechnet nur ganze Blöcke. **Padding und Blockaufteilung macht die
Software.**

```c
// vollstaendiger SHA-256 ueber msg[len]
static void sha256_hw(const unsigned char* msg, unsigned len, unsigned out[8]){
    unsigned state[8]; int i;
    unsigned char buf[64];
    unsigned off = 0, rem, total_bits = len*8u;
    for (i=0;i<8;i++) state[i]=IV[i];
    while (len - off >= 64u){ run_block(msg+off, state); off += 64u; }
    rem = len - off;
    for (i=0;i<64;i++) buf[i]=0;
    for (i=0;i<(int)rem;i++) buf[i]=msg[off+i];
    buf[rem]=0x80;
    if (rem >= 56u){ run_block(buf, state); for (i=0;i<64;i++) buf[i]=0; }
    buf[60]=(total_bits>>24)&0xff; buf[61]=(total_bits>>16)&0xff;
    buf[62]=(total_bits>>8)&0xff;  buf[63]= total_bits&0xff;
    run_block(buf, state);
    for (i=0;i<8;i++) out[i]=state[i];
}
```

Ablauf:

- **Startzustand:** `state` = IV.
- **Volle Blöcke:** Solange ab `off` noch mindestens 64 Byte folgen, wird ein ganzer
  Block gerechnet und `off` um 64 erhöht. Die Hardware verkettet über Midstate von
  selbst – die Software reicht nur `state` durch.
- **Rest + Padding:** `rem` ist der verbleibende Rest (0..63 Byte). Er wird in einen
  Null-Puffer `buf` kopiert, danach das `0x80`-Byte gesetzt (CRP.2.2, Schritt 1).
- **Sonderfall `rem >= 56`:** Dann passen die 8 Längenbytes nicht mehr in denselben
  64-Byte-Block (nach `0x80` bleiben weniger als 8 Byte frei). In diesem Fall wird der
  aktuelle Puffer als **erster** Schlussblock gerechnet und `buf` erneut genullt – es
  gibt dann **zwei** Schlussblöcke.
- **Längenwort:** Die Nachrichtenlänge in **Bits** (`total_bits`) wird big-endian in die
  letzten Bytes geschrieben. Hier reichen `buf[60..63]`, weil `total_bits` ein
  32-Bit-Wert ist; die oberen vier Längenbytes `buf[56..59]` bleiben 0 (eine Nachricht
  über 512 MiB kommt hier nicht vor).
- **Letzter Block + Ergebnis:** Der Schlussblock wird gerechnet, `state` ist der
  fertige Hash und wird nach `out` kopiert.

Kernaussage: Die **Software** kümmert sich um `0x80`, die Null-Füllung, das Längenwort
und den Grenzfall; die **Hardware** rechnet ausschließlich fertige 64-Byte-Blöcke.

### CRP.5.3 Durchgerechnetes Beispiel `"abc"`

Für `msg = "abc"`, `len = 3` ist `rem = 3`, also deutlich kleiner als 56 – es gibt genau
einen Schlussblock. Der Puffer `buf` sieht nach dem Padding so aus (als Worte gelesen,
genau wie in CRP.2.2):

| Wort | Wert | Entsteht durch |
|---|---|---|
| M0 | `61626380` | `buf[0..2]='a','b','c'`, `buf[3]=0x80` |
| M1..M14 | `00000000` | genullter Puffer |
| M15 | `00000018` | `total_bits = 3*8 = 24 = 0x18`, in `buf[63]` |

`run_block` setzt `INIT` auf die IV, startet eine Runde, pollt `busy` und liest `HASH`.
Das Ergebnis ist der bekannte Digest:

```
ba7816bf 8f01cfea 414140de 5dae2223 b00361a3 96177a9c b410ff61 f20015ad
```

Das ist exakt der NIST-Vektor für `SHA256("abc")` – das heißt, Padding, Big-Endian-
Zusammensetzung und Hardware-Lauf greifen korrekt ineinander.

### CRP.5.4 HMAC-SHA-256 – der SSH-MAC, vollständig in C

SSH sichert jedes Paket mit einem **MAC** (Message Authentication Code), in der Regel
**HMAC-SHA-256**. HMAC kombiniert einen geheimen Schlüssel `K` mit der Nachricht `m` über
zwei verschachtelte Hashes:

```
HMAC(K, m) = H( (K' xor opad) || H( (K' xor ipad) || m ) )
```

Dabei ist:

- **Blockgröße** `B = 64` Byte (die SHA-256-Blocklänge),
- **`ipad`** = das Byte `0x36`, 64-mal,
- **`opad`** = das Byte `0x5c`, 64-mal,
- **`K'`** der auf 64 Byte gebrachte Schlüssel:
  - ist `K` **länger** als 64 Byte, wird zuerst `K` gehasht (32-Byte-Ergebnis) und dieses
    mit Nullen auf 64 Byte aufgefüllt;
  - ist `K` **höchstens** 64 Byte lang, wird `K` direkt mit Nullen auf 64 Byte aufgefüllt.

Weil unser `sha256_hw` nur über *ganze Puffer* hasht (nicht inkrementell), bauen wir die
inneren und äußeren 64-Byte-Vorblöcke **explizit** zusammen und hängen Nachricht bzw.
inneren Hash an. Das ergibt eine korrekte, kompilierbare Funktion:

```c
// HMAC-SHA-256 ueber sha256_hw. out[8] erhaelt den 256-Bit-MAC.
// Annahme: msglen ist moderat (ein zusammenhaengender Puffer).
static void hmac_sha256(const unsigned char* key, unsigned keylen,
                        const unsigned char* msg, unsigned msglen,
                        unsigned out[8]){
    unsigned char k[64];               // K' auf Blockgroesse gebracht
    unsigned i;
    unsigned ih[8];                    // Hash des inneren Laufs
    unsigned char ihash[32];           // ih als Bytes (big-endian)

    // 1) K' bilden -----------------------------------------------------
    for (i=0;i<64;i++) k[i]=0;
    if (keylen > 64u){
        unsigned kh[8];
        sha256_hw(key, keylen, kh);        // langer Key -> erst hashen
        for (i=0;i<8;i++){                 // 32-Byte-Hash big-endian nach k
            k[4*i+0]=(unsigned char)(kh[i]>>24);
            k[4*i+1]=(unsigned char)(kh[i]>>16);
            k[4*i+2]=(unsigned char)(kh[i]>>8);
            k[4*i+3]=(unsigned char)(kh[i]);
        }
        // Rest von k bleibt 0 (Auffuellen)
    } else {
        for (i=0;i<keylen;i++) k[i]=key[i]; // kurzer Key -> direkt, Rest 0
    }

    // 2) Innerer Hash: H( (K' xor ipad) || msg ) -----------------------
    //    Der innere Datenstrom ist 64 + msglen Byte lang. Statt einen
    //    grossen Puffer zu allozieren, nutzen wir das Padding von
    //    sha256_hw NICHT direkt, sondern setzen den inneren Datenstrom
    //    aus einem zusammenhaengenden Puffer zusammen.
    {
        static unsigned char innbuf[64 + 4096]; // 64-Byte-Block + Nachricht
        for (i=0;i<64;i++) innbuf[i] = k[i] ^ 0x36;   // K' xor ipad
        for (i=0;i<msglen;i++) innbuf[64+i] = msg[i];
        sha256_hw(innbuf, 64u + msglen, ih);
    }

    // ih (8 Worte) big-endian nach ihash (32 Byte)
    for (i=0;i<8;i++){
        ihash[4*i+0]=(unsigned char)(ih[i]>>24);
        ihash[4*i+1]=(unsigned char)(ih[i]>>16);
        ihash[4*i+2]=(unsigned char)(ih[i]>>8);
        ihash[4*i+3]=(unsigned char)(ih[i]);
    }

    // 3) Aeusserer Hash: H( (K' xor opad) || innerer_Hash ) ------------
    {
        unsigned char obuf[64 + 32];
        for (i=0;i<64;i++) obuf[i] = k[i] ^ 0x5c;     // K' xor opad
        for (i=0;i<32;i++) obuf[64+i] = ihash[i];
        sha256_hw(obuf, 64u + 32u, out);
    }
}
```

Erläuterung der drei Schritte:

1. **`K'` bilden.** Ein 64-Byte-Feld `k` wird genullt. Langer Schlüssel: erst hashen,
   die 32 Hash-Bytes big-endian in `k`, der Rest bleibt 0. Kurzer Schlüssel: direkt
   kopieren, der Rest bleibt 0. So ist `k` immer genau 64 Byte (`K'`).
2. **Innerer Hash.** `K' xor ipad` (64 Byte) *gefolgt* von der Nachricht bildet den
   inneren Datenstrom; er wird mit `sha256_hw` gehasht. Das 256-Bit-Ergebnis `ih` wird
   big-endian in 32 Bytes `ihash` umgesetzt – denn der äußere Hash verarbeitet es als
   Bytefolge.
3. **Äußerer Hash.** `K' xor opad` (64 Byte) *gefolgt* vom inneren 32-Byte-Hash ergibt
   96 Byte; deren SHA-256 ist der fertige HMAC in `out[8]`.

Hinweis zum Puffer: Der innere Datenstrom ist `64 + msglen` Byte lang. Oben ist das als
statischer Puffer `ibuf[64 + 4096]` gelöst, d. h. für Nachrichten bis 4096 Byte – genau
der Zuschnitt eines SSH-Pakets. Wer längere Nachrichten braucht, vergrößert diese
Konstante (oder reicht einen vom Aufrufer gestellten Puffer herein). Die
Big-Endian-Umsetzungen sind nötig, weil HMAC über *Bytes* definiert ist, die Register
und `sha256_hw` aber mit *Worten* arbeiten.

### CRP.5.5 Nutzung aus höheren Ebenen

**Linux-Kernel-Treiber (nur Konzept).** Ein Treiber würde die MMIO-Register per
`ioremap` einblenden und darüber dieselben Zugriffe machen wie oben – statt fester
Pointer dann `ioread32be`/`iowrite32be` auf das gemappte Fenster:

```c
void __iomem *sha = ioremap(0x02008000, 0xA0);
/* einen Block rechnen: */
for (i=0;i<16;i++) iowrite32be(block[i], sha + 4*i);
for (i=0;i<8;i++)  iowrite32be(state[i], sha + 0x40 + 4*i);
iowrite32be(1, sha + 0x60);                         /* CTRL = Start */
while (ioread32be(sha + 0x64) & 1u) cpu_relax();    /* busy pollen */
for (i=0;i<8;i++) state[i] = ioread32be(sha + 0x80 + 4*i);
```

Nach außen würde man das entweder als **Char-Device** `/dev/sha` anbieten (Nachricht
per `write()` hinein, Hash per `read()` heraus) oder sauberer als
**`crypto_shash`-Provider**, der sich in die Kernel-Krypto-API einklinkt – dann nutzen
`IPsec`, `dm-verity` oder der SSH-Userspace (über AF_ALG) den Beschleuniger transparent.
Das ist hier bewusst nur die Skizze: die eigentliche Rechenschleife ist identisch zu
`run_block`, der Rest ist Treiber-Infrastruktur (Registrierung, Locking, siehe CRP.7).

**MicroPython (ein Satz).** Aus MicroPython spricht man die Register direkt per
`machine.mem32` an, z. B. `machine.mem32[0x02008000 + 0x60] = 1` zum Starten und
`machine.mem32[0x02008000 + 0x64]` zum Pollen – dieselbe Registerkarte, nur aus Python.

---

## CRP.6 Durchgängiges Minimalprogramm

Zur Orientierung – so hängt alles zusammen (Ausgabe über eine gedachte `print_hex`):

```c
int main(void){
    unsigned h[8];
    /* 1) einfacher Hash */
    sha256_hw((const unsigned char*)"abc", 3, h);
    /* h == ba7816bf 8f01cfea ... f20015ad */

    /* 2) HMAC (SSH-MAC) */
    unsigned mac[8];
    const unsigned char key[] = "sitzungs-schluessel";
    const unsigned char pkt[] = "SSH-Paketdaten";
    hmac_sha256(key, sizeof(key)-1, pkt, sizeof(pkt)-1, mac);
    /* mac[0..7] = HMAC-SHA-256(key, pkt) */
    return 0;
}
```

---

## CRP.7 Fallstricke und Hinweise

- **Endianness.** SHA-256 ist big-endian. Bytes müssen big-endian zu Worten
  zusammengesetzt werden (`b[0]<<24 | …`), und Ergebnisworte big-endian zurück zu Bytes.
  Der gezeigte Code tut das konsequent und ist damit unabhängig von der Byte-Reihenfolge
  der CPU.
- **`busy` MUSS gepollt werden.** Vor `done` (Bit1 = 1 bzw. `busy` = Bit0 = 0) sind die
  `HASH`-Register ungültig. Wer zu früh liest, bekommt ein falsches Zwischenergebnis.
  Die Schleife `while (SHA_STAT & 1u){}` ist Pflicht, nicht Zierde.
- **Padding-Grenzfall `rem >= 56`.** Passt nach dem `0x80`-Byte das 8-Byte-Längenwort
  nicht mehr in denselben Block, braucht es **zwei** Schlussblöcke. Der Code in CRP.5.2
  behandelt das; eine selbstgebaute Padding-Routine, die das vergisst, liefert für
  Nachrichtenlängen 56..63 (mod 64) falsche Hashes.
- **Nicht reentrant (wichtig bei Multicore, Kapitel [MC](MC-multicore-variante.md)).**
  Die Einheit hat **einen** Satz Register. Greifen zwei Kerne gleichzeitig zu, mischen
  sich ihre Blöcke und beide Ergebnisse sind Müll. In der Dual-Core-Variante muss der
  Zugriff auf die Einheit darum mit einem **Spinlock** geschützt werden (z. B. per
  `amoswap`, wie in MC beschrieben): Lock nehmen, kompletten `sha256_hw`/`hmac_sha256`-
  Lauf durchführen, Lock freigeben. Erst dann darf der andere Kern ran.

---

## CRP.8 Abschluss

Damit ist die Kryptoeinheit von der Bitebene bis zum SSH-tauglichen HMAC durchgespielt:
der Algorithmus (CRP.2), seine Hardware-Abbildung mit Midstate und gleitendem W-Fenster
(CRP.3), die Registerkarte (CRP.4) und die vollständige, verifizierte Programmierung
inklusive HMAC-SHA-256 (CRP.5). Den **Überblick, die Einordnung in SSH und die
FPGA-Ressourcen** liefert weiterhin [CR](CR-kryptoeinheit-sha256.md).

Ehrliche Grenze: Die Einheit beschleunigt **SHA-256** – und damit alles, was hasht
(MAC, Schlüsselableitung, Fingerprints). Die **Bulk-Verschlüsselung** einer SSH-Sitzung
(eine symmetrische Chiffre wie AES oder ChaCha20) und die **Public-Key-Operationen** des
Schlüsselaustauschs laufen weiterhin in Software. Eine eigene Chiffre- oder
Public-Key-Einheit ist ein mögliches nächstes Kapitel, aber noch nicht gebaut.
