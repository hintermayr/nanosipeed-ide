# AESU – Die AES-128-Kryptoeinheit: Algorithmus, Hardware und Programmierung

## 1. Einleitung: wozu AES?

Im Kapitel CR/CRP hat das Projekt bereits eine Hardware-Hashfunktion bekommen:
die speicher-gemappte **SHA-256-Einheit**. Ein Hash beweist, dass Daten *unverändert*
sind (Integrität), und ist die Grundlage für HMAC und Signaturen. Was ein Hash aber
*nicht* kann: Daten vertraulich machen. Niemand soll den Inhalt einer SSH-Sitzung
mitlesen können – dafür braucht es eine **Chiffre**, die Klartext in Chiffrat und
zurück verwandelt.

Genau diese Lücke füllt die neue, selbstgebaute und verifizierte **AES-128-Einheit**.
AES (Advanced Encryption Standard, FIPS-197) ist die Standard-Blockchiffre der Welt
und in jeder SSH-Verbindung die eigentliche *Bulk-Chiffre*: Nach dem Schlüsseltausch
werden alle Nutzdaten mit AES verschlüsselt, typischerweise in den Betriebsarten
**AES-CTR** oder **AES-GCM**. SHA sorgt (über HMAC, siehe CRP) für die Echtheit,
AES für die Geheimhaltung – zusammen ergeben sie die kryptographische Hälfte eines
SSH-Transports.

Eine Besonderheit vorweg, ehrlich und wichtig: Unser Core kann **nur
verschlüsseln** (encrypt-only). Das klingt nach einer halben Chiffre, reicht aber
für SSH vollständig aus. Der Grund steht in Abschnitt 3 und 5: Die Modi AES-CTR und
AES-GCM verwenden **auch beim Entschlüsseln ausschließlich die
AES-Verschlüsselungsfunktion**. Wir müssen die Entschlüsselungsrichtung von AES
also gar nicht in Hardware gießen.

Dieses Kapitel ist so aufgebaut, dass man AES zuerst *versteht* (Abschnitt 2),
dann die Hardware-Abbildung nachvollzieht (Abschnitt 3-4) und schließlich die
Einheit selbst *programmiert* (Abschnitt 5), inklusive durchgerechneter Testvektoren.

---

## 2. Der AES-128-Algorithmus

AES-128 ist eine **Blockchiffre**: Sie verarbeitet Daten in festen Blöcken von
**128 Bit (16 Byte)** mit einem **128-Bit-Schlüssel** und durchläuft dabei
**10 Runden**. Längere Nachrichten werden in 16-Byte-Blöcke zerlegt und mit einer
*Betriebsart* (Mode of Operation, hier CTR) verkettet – dazu Abschnitt 5.

### 2.1 Der State: eine 4x4-Byte-Matrix

Intern arbeitet AES nicht auf einem flachen 16-Byte-Vektor, sondern auf einer
quadratischen **4x4-Byte-Matrix**, dem *State*. Die 16 Eingangsbytes werden
**spaltenweise** eingefüllt: Eingangsbyte `i` landet in

- Zeile `i mod 4`
- Spalte `i div 4`

Byte 0 kommt also nach Zeile 0 / Spalte 0, Byte 1 nach Zeile 1 / Spalte 0, Byte 4
nach Zeile 0 / Spalte 1 und so weiter. Die Spaltenstruktur ist kein Zufall: Zwei
der vier Transformationen (ShiftRows, MixColumns) sind genau darauf zugeschnitten
und mischen Bytes gezielt über Zeilen und Spalten hinweg.

### 2.2 Die vier Transformationen

Jede Runde ist aus vier elementaren Transformationen zusammengesetzt. Jede für sich
ist einfach und umkehrbar; erst ihr vielfaches Hintereinanderschalten erzeugt die
gewünschte „Lawinenwirkung“ (ein geändertes Eingangsbit beeinflusst nach wenigen
Runden alle Ausgangsbits).

| Transformation | Wirkt auf | Was sie tut | Zweck |
|---|---|---|---|
| **SubBytes** | jedes Byte einzeln | Ersetzt jedes Byte durch den Wert aus einer festen Tabelle, der **S-Box** (nichtlineare Substitution) | Nichtlinearität (Konfusion) |
| **ShiftRows** | die Zeilen | Zeile `r` wird zyklisch um `r` Stellen nach links rotiert (Zeile 0 bleibt, Zeile 1 um 1, Zeile 2 um 2, Zeile 3 um 3) | Verteilung über Spalten (Diffusion) |
| **MixColumns** | die Spalten | Jede Spalte wird als Polynom über GF(2^8) mit einem festen Polynom multipliziert (Reduktionspolynom `0x11b`); **entfällt in der Schlussrunde** | Durchmischung innerhalb der Spalte (Diffusion) |
| **AddRoundKey** | den ganzen State | Bitweises XOR des States mit dem aktuellen Rundenschlüssel | Einbringung des Schlüssels |

Ein paar Erläuterungen:

- **SubBytes** ist die einzige nichtlineare Operation. Die S-Box ist eine feste
  256-Byte-Tabelle (abgeleitet aus dem multiplikativen Inversen in GF(2^8) plus
  einer affinen Abbildung). In Hardware ist sie entweder ein ROM oder – wie bei uns –
  reine Logik.
- **ShiftRows** verschiebt nur, rechnet nicht. Es sorgt dafür, dass die vier Bytes
  einer Spalte nach MixColumns aus vier *verschiedenen* ursprünglichen Spalten stammen.
- **MixColumns** ist der mathematisch anspruchsvollste Schritt: Multiplikation im
  endlichen Körper GF(2^8) modulo dem irreduziblen Polynom `x^8 + x^4 + x^3 + x + 1`,
  dessen Bitmuster `0x11b` ist. Praktisch läuft das auf Verschiebungen und bedingte
  XORs mit `0x1b` hinaus.
- **AddRoundKey** ist nur XOR – und doch der einzige Schritt, der überhaupt den
  Schlüssel einbringt.

### 2.3 Der Rundenablauf

Mit diesen Bausteinen sieht ein kompletter AES-128-Durchlauf so aus:

1. **Vorrunde:** `AddRoundKey(rk0)` – der Klartextblock wird mit dem ersten
   Rundenschlüssel (dem Originalschlüssel) ge-XOR-t.
2. **9 Hauptrunden**, jeweils in dieser Reihenfolge:
   `SubBytes` → `ShiftRows` → `MixColumns` → `AddRoundKey(rk1 .. rk9)`.
3. **Schlussrunde (Runde 10):**
   `SubBytes` → `ShiftRows` → `AddRoundKey(rk10)` – **ohne MixColumns**.

Das Weglassen von MixColumns in der letzten Runde ist kein Schönheitsfehler, sondern
macht die (hier nicht benötigte) Entschlüsselung symmetrisch aufbaubar.

### 2.4 Schlüsselexpansion

Die 11 benötigten Rundenschlüssel (`rk0` bis `rk10`, je 128 Bit) entstehen nicht aus
dem Nichts, sondern werden aus dem einen 128-Bit-Anwenderschlüssel **expandiert**
(*Key Schedule*). Der erste Rundenschlüssel `rk0` ist der Originalschlüssel selbst;
jeder weitere wird aus dem vorherigen abgeleitet. Die dabei verwendeten Hilfsschritte:

- **RotWord** – zyklische Byte-Rotation eines 32-Bit-Worts,
- **SubWord** – Anwendung der S-Box auf die vier Bytes eines Worts,
- **Rcon** – XOR mit einer rundenabhängigen Konstanten.

Weil dieselbe S-Box hier erneut gebraucht wird, verschlingt auch die
Schlüsselexpansion Hardware-Ressourcen (siehe Abschnitt 7).

---

## 3. Hardware-Abbildung: der iterative Core `aes128.v`

Der eigentliche Rechenkern liegt in `src/cores/aes128.v`. Er ist **iterativ**
ausgelegt: Statt alle 10 Runden als lange Pipeline nebeneinander in Logik zu gießen
(sehr schnell, aber riesig), wird dieselbe Rundenlogik Takt für Takt wiederverwendet.
Das spart viel Fläche und genügt für SSH-Datenraten vollauf.

### 3.1 Zeitverhalten: ~21 Takte pro Block

Der Core verschlüsselt **einen** 128-Bit-Block in rund **21 Takten**:

- **10 Takte** für die Schlüsselexpansion (die 11 Rundenschlüssel werden in ein
  Rundenschlüsselregister geschrieben),
- **10 Takte** für die 10 Verschlüsselungsrunden,
- plus wenige Takte Übernahme/Steuer-Overhead.

Nach dem Start meldet die Einheit über das STATUS-Register, wann sie fertig ist
(Abschnitt 4). Bei ~53 MHz (siehe Abschnitt 7) ergibt das grob 2,5 MByte/s pro Kern –
für eine Terminal-SSH-Sitzung mehr als genug.

### 3.2 Byte- und Spaltenordnung (FIPS-197)

Der Core folgt strikt der Byte-Ordnung von FIPS-197. Der 128-Bit-Block ist so
angeordnet, dass gilt:

- `block[127:120]` = Eingangsbyte **0** (das erste Byte des Blocks),
- `block[119:112]` = Eingangsbyte 1, und so weiter bis
- `block[7:0]` = Eingangsbyte 15.

Dasselbe gilt für Schlüssel und Ausgabe. Diese Festlegung ist für die Programmierung
entscheidend: Der Treiber muss die Bytes **big-endian** in die 32-Bit-Register packen
(siehe `be32()` in Abschnitt 5), sonst kommt Unsinn heraus.

### 3.3 Encrypt-only – und warum das für SSH genügt

Der Core kann **ausschließlich verschlüsseln**. Eine AES-Entschlüsselungsfunktion
(inverse S-Box, inverse MixColumns, umgekehrte Rundenreihenfolge) ist **nicht**
implementiert. Für den naiven ECB- oder CBC-Modus wäre das eine echte Einschränkung –
dort braucht das Entschlüsseln tatsächlich die inverse AES-Funktion.

Die für SSH relevanten Modi funktionieren jedoch anders. **AES-CTR** (und ebenso der
Verschlüsselungsteil von **AES-GCM**) arbeitet nach dem **Keystream-Prinzip**:

```
Keystream_Block = AES_verschluesseln(Counter)
Chiffrat        = Klartext XOR Keystream_Block
Klartext        = Chiffrat XOR Keystream_Block
```

Verschlüsseln und Entschlüsseln sind hier **dieselbe** Operation: In beiden
Richtungen wird der *Counter* mit der AES-**Verschlüsselungs**funktion in einen
Keystream verwandelt und dieser per XOR mit den Daten verrechnet. Weil XOR seine
eigene Umkehrung ist, dreht sich die Richtung allein durch die Daten, nie durch AES.
Deshalb reicht **encrypt-only** vollständig aus – das ist der eigentliche Trick,
der unseren Core so klein hält.

---

## 4. MMIO-Registerkarte `aes_accel.v`

Damit Software den Core ansteuern kann, sitzt um `aes128.v` ein speicher-gemappter
Wrapper `aes_accel.v`. Er liegt auf der Basisadresse **`0x0200_9000`** und besteht aus
32-Bit-Worten in **Big-Endian**-Anordnung (passend zur FIPS-197-Byte-Ordnung).

| Offset | Register | Zugriff | Bedeutung |
|---|---|---|---|
| `0x00 .. 0x0C` | KEY[0..3] | schreiben | 128-Bit-Schlüssel, wobei `KEY0 = key[127:96]` (erstes Schlüsselwort zuerst) |
| `0x10 .. 0x1C` | BLOCK[0..3] | schreiben | 128-Bit-Eingangsblock (Klartext bzw. Counter) |
| `0x20` | CTRL | schreiben | Start einer Blockverschlüsselung |
| `0x24` | STATUS | lesen | Bit0 = busy, Bit1 = done |
| `0x30 .. 0x3C` | OUT[0..3] | lesen | 128-Bit-Ergebnis (Chiffrat bzw. Keystream) |

Der typische Ablauf aus Software-Sicht: Schlüssel schreiben, Block schreiben, CTRL
anstoßen, auf `busy = 0` pollen, Ergebnis aus OUT lesen. Genau das kapselt die
Funktion `aes_ecb()` im nächsten Abschnitt.

---

## 5. Programmierung

### 5.1 Register-Makros und Hilfsfunktionen

Zuerst die Adressarithmetik als Makros plus zwei kleine Byte-Helfer. `be32()` setzt
vier Bytes **big-endian** zu einem 32-Bit-Wort zusammen, `wr32()` zerlegt es wieder –
das ist exakt die Byte-Ordnung aus Abschnitt 3.2.

```c
#define AES        0x02009000u
#define AES_KEY(i) (*(volatile unsigned int*)(AES + 4u*(i)))
#define AES_BLK(i) (*(volatile unsigned int*)(AES + 0x10u + 4u*(i)))
#define AES_CTRL   (*(volatile unsigned int*)(AES + 0x20u))
#define AES_STAT   (*(volatile unsigned int*)(AES + 0x24u))
#define AES_OUT(i) (*(volatile unsigned int*)(AES + 0x30u + 4u*(i)))

static unsigned be32(const unsigned char*b){ return ((unsigned)b[0]<<24)|((unsigned)b[1]<<16)|((unsigned)b[2]<<8)|b[3]; }
static void wr32(unsigned char*b, unsigned w){ b[0]=w>>24; b[1]=w>>16; b[2]=w>>8; b[3]=w; }
```

Wichtig ist das `volatile`: Die Register sind Hardware, kein normaler Speicher. Ohne
`volatile` würde der Compiler z. B. das Polling wegoptimieren oder Schreibzugriffe
umordnen.

### 5.2 Die ECB-Primitive `aes_ecb()`

Diese Funktion verschlüsselt **genau einen** 128-Bit-Block – die nackte
AES-Blockverschlüsselung (im Krypto-Jargon der ECB-„Primitive“, die wir aber nur als
Baustein für CTR verwenden, nie direkt für Nutzdaten).

```c
// eine 128-Bit-Blockverschluesselung (AES-ECB-Primitive)
static void aes_ecb(const unsigned char key[16], const unsigned char in[16], unsigned char out[16]){
    int i;
    for (i=0;i<4;i++) AES_KEY(i) = be32(key+4*i);
    for (i=0;i<4;i++) AES_BLK(i) = be32(in +4*i);
    AES_CTRL = 1u;
    while (AES_STAT & 1u){}            // auf busy=0 warten
    for (i=0;i<4;i++) wr32(out+4*i, AES_OUT(i));
}
```

Zeile für Zeile:

1. **Schlüssel laden:** Die 16 Schlüsselbytes werden in vier Worten
   big-endian in `KEY[0..3]` geschrieben. `be32(key+0)` füllt `KEY0 = key[127:96]`,
   genau wie die Registerkarte es verlangt.
2. **Block laden:** Dieselbe Prozedur für den Eingangsblock in `BLOCK[0..3]`.
3. **Start:** Ein Schreibzugriff `AES_CTRL = 1` stößt die Verschlüsselung an. Jetzt
   rechnet der Core seine ~21 Takte (Schlüsselexpansion + 10 Runden).
4. **Polling:** `while (AES_STAT & 1u){}` wartet, bis **Bit0 (busy)** wieder 0 ist.
   Alternativ könnte man auf **Bit1 (done)** warten; busy-Polling ist hier die
   einfachste und sichere Variante.
5. **Ergebnis holen:** Die vier Ergebnisworte aus `OUT[0..3]` werden mit `wr32()`
   wieder byteweise big-endian in den Ausgabepuffer geschrieben.

### 5.3 Der CTR-Modus `ctr_crypt()`

Für echte Nutzdaten verwenden wir **nie** ECB direkt (gleicher Klartextblock ergäbe
gleiches Chiffrat – ein klassischer Fehler). Stattdessen der **Counter-Modus (CTR)**.
Hier verschlüsseln wir fortlaufend einen hochgezählten **Counter** und XOR-en den so
entstehenden Keystream auf die Daten:

```c
// AES-CTR: Keystream = AES(counter); Chiffrat = Klartext xor Keystream; Counter 128-bit big-endian ++
static void ctr_crypt(const unsigned char key[16], unsigned char ctr[16],
                      const unsigned char* in, unsigned char* out, int nblk){
    int b,i; unsigned char ks[16];
    for (b=0;b<nblk;b++){
        aes_ecb(key, ctr, ks);
        for (i=0;i<16;i++) out[b*16+i] = in[b*16+i] ^ ks[i];
        for (i=15;i>=0;i--){ if (++ctr[i]) break; }   // Counter++
    }
}
```

Was hier passiert:

- **`aes_ecb(key, ctr, ks)`** verschlüsselt den aktuellen Counter zum Keystreamblock
  `ks` – das ist die *einzige* Stelle, an der AES rechnet.
- **`out = in ^ ks`** verrechnet 16 Byte Keystream per XOR mit 16 Byte Daten.
- **Counter++**: Der 128-Bit-Counter wird als **big-endian**-Zahl behandelt und um 1
  erhöht. Die Schleife `for (i=15;i>=0;i--)` zählt vom niederwertigsten Byte (Index 15)
  aufwärts und bricht beim ersten Byte ab, das *nicht* überläuft (`++ctr[i]` ergibt
  != 0) – das ist eine saubere Carry-Behandlung über 16 Byte.

**Warum Entschlüsseln = Verschlüsseln?** Ruft man `ctr_crypt()` mit demselben
Schlüssel und demselben Start-Counter einmal auf Klartext und einmal auf das Ergebnis
auf, erhält man wieder den Klartext. Denn in beiden Durchläufen entsteht exakt
derselbe Keystream, und `(K ^ ks) ^ ks = K`. Deshalb gibt es im Code keine getrennte
Entschlüsselungsfunktion – und deshalb reicht der encrypt-only-Core.

### 5.4 Durchgerechnete Beispiele

**ECB gegen FIPS-197, Appendix B.** Der klassische Lehrbuch-Vektor:

| Größe | Wert (hex) |
|---|---|
| Schlüssel | `000102030405060708090a0b0c0d0e0f` |
| Klartext | `00112233445566778899aabbccddeeff` |
| erwartetes Chiffrat | `69c4e0d86a7b0430d8cdb78070b4c55a` |

Ein einzelner `aes_ecb(key, in, out)`-Aufruf mit diesen Werten liefert exakt das
angegebene Chiffrat. Damit ist die reine Blockverschlüsselung des Cores bewiesen.

**CTR gegen NIST SP800-38A, F.5.1 (erster Block).** So sieht der erste Schritt von
`ctr_crypt()` aus, wenn man ihn gegen den offiziellen CTR-Testvektor laufen lässt:

| Größe | Wert (hex) |
|---|---|
| Schlüssel | `2b7e151628aed2a6abf7158809cf4f3c` |
| Init-Counter | `f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff` |
| Klartext (Block 1) | `6bc1bee22e409f96e93d7e117393172a` |
| erwartetes Chiffrat (Block 1) | `874d6191b620e3261bef6864990db6ce` |

Hier verschlüsselt `aes_ecb()` zuerst den Init-Counter zum Keystream, der dann per
XOR auf den Klartext trifft – Ergebnis wie oben. Anschließend inkrementiert die
Counter-Schleife den Wert für den nächsten Block.

---

## 6. Verifikation (PASS 3/3)

Die Einheit wurde mit dem Harness `sim_aes.sh` / `test_aes.c` / `tb_aes.v` getestet.
Alle drei Prüfungen bestehen – **PASS 3/3**:

| # | Prüfung | Referenz | Ergebnis |
|---|---|---|---|
| 1 | ECB-Einzelblock | FIPS-197 Appendix B (Key `000102..0f`, Klartext `001122..ff` → `69c4e0..55a`) | PASS |
| 2 | CTR-Block 1 | NIST SP800-38A F.5.1 (Key `2b7e..3c`, Counter `f0f1..ff`, Klartext `6bc1..2a` → `874d..ce`) | PASS |
| 3 | CTR-Round-Trip über 4 Blöcke (64 Byte) | ver- dann entschlüsseln == Original | PASS |

Prüfung 1 bestätigt die Kern-Mathematik gegen den Lehrbuch-Standard, Prüfung 2 den
CTR-Modus gegen den offiziellen NIST-Vektor, und Prüfung 3 schließt den Kreis: Eine
64-Byte-Nachricht wird verschlüsselt und das Chiffrat mit demselben Schlüssel und
Start-Counter wieder durch `ctr_crypt()` geschickt – heraus kommt bitgenau das
Original. Damit ist auch das Keystream-Prinzip (Entschlüsseln = Verschlüsseln)
praktisch nachgewiesen.

---

## 7. Ressourcen (Synthese / PnR, GW2AR-18)

Die AES-Einheit ist auffällig **LUT-lastig**:

| Ressource | AES-Einheit | Krypto-SoC gesamt (Kern + SHA-256 + AES-128) |
|---|---|---|
| LUT4 | ~7000 | 14345 / 20736 (69 %) |
| DFF | – | 4777 (30 %) |
| DSP | 0 | 0 |
| BSRAM | 0 | 16 / 46 |
| Fmax | – | ~53 MHz |

**Warum so viele LUTs?** Der iterative Core rechnet pro Takt eine ganze Runde
kombinatorisch – und die teuerste Zutat einer Runde ist die **S-Box**. In jeder
Runde müssen **16 S-Box-Instanzen** parallel arbeiten (SubBytes über alle 16
State-Bytes), und zusätzlich braucht die Schlüsselexpansion **4 weitere**
(SubWord). Als reine Logik (statt ROM) gebaut, kostet jede S-Box reichlich LUT4 –
daher die ~7000 LUT4 für die eine Einheit. Dafür verbraucht sie **0 DSP** (AES
rechnet in GF(2^8), nicht mit Multiplizierern) und **0 BSRAM** (die S-Box liegt in
Logik, nicht in Blockram). Trotz der Größe passt das vollständige Krypto-SoC mit
69 % LUT-Auslastung komfortabel aufs FPGA.

---

## 8. Ehrliche Grenzen und Ausblick

Die Einheit ist bewusst schlank gehalten. Was sie (noch) **nicht** kann:

- **Nur AES-128.** AES-192 und AES-256 brauchen 12 bzw. 14 Runden *und* eine andere
  Schlüsselexpansion (längerer Schlüssel, zusätzliche SubWord-Schritte). Beides ist
  in diesem Core nicht vorgesehen.
- **Kein GCM-Authentifizierungs-Tag.** Für AES-GCM fehlt die GHASH-Funktion
  (Multiplikation in GF(2^128)), die das Authentifizierungs-Tag erzeugt. Der Core
  liefert nur den Chiffrier-Teil (CTR-artiger Keystream); den Integritätsschutz von
  GCM müsste man ergänzen oder per HMAC (siehe CRP) bzw. Poly1305 separat lösen.
- **Encrypt-only.** Es gibt keine AES-Entschlüsselung (kein ECB-/CBC-Entschlüsseln).
  Für CTR und GCM ist das – wie in Abschnitt 3.3 gezeigt – kein Mangel, weil diese
  Modi beim Entschlüsseln ohnehin nur die Verschlüsselungsfunktion verwenden.
- **Noch keine vollständige SSH-Chiffre.** Für einen echten SSH-Transport gehört zu
  AES immer noch ein Integritäts-/Authentifizierungsmechanismus: entweder HMAC (auf
  Basis der SHA-256-Einheit aus Kapitel CRP) oder, bei modernen Suites, Poly1305 bzw.
  der eingebaute GCM-Tag. AES liefert die Vertraulichkeit; die Echtheit kommt vom
  Hash.

Als nächste Ausbaustufen bieten sich daher an: GHASH für vollständiges AES-GCM, eine
inverse Richtung für CBC-Kompatibilität, oder eine ROM-basierte S-Box, um die
LUT-Last zu senken. Für den aktuellen Zweck – AES-CTR als SSH-Bulk-Chiffre, flankiert
von SHA-256/HMAC – ist die Einheit aber vollständig und verifiziert einsatzbereit.
