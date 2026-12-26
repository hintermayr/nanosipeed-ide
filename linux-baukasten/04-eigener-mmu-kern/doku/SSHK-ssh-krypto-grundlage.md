# SSHK – Die erste SSH-Grundlage: SHA-256 und HMAC in Software

[Kapitel E6](#chap-E6-ssh-sicherheit) hat ehrlich eingeordnet, was ein echter
SSH-Zugang alles braucht – und dass das ein großes Projekt ist. Dieses Kapitel macht
den **ersten konkreten, geprüften Schritt** hinein: die kryptografischen Primitive,
die *jede* SSH-Sitzung braucht, als kleine, testbare C-Bausteine. Wichtig ist das
Vorgehen: Wir bauen nicht blind einen halben SSH-Server, sondern **zuerst das
Fundament, das man sofort gegen offizielle Testvektoren beweisen kann** – und erst
später, wenn das Netz am Board läuft, das Protokoll darüber.

## SSHK.1 Warum mit SHA-256 und HMAC anfangen?

Ein SSH-Transport (RFC 4253) besteht grob aus drei Krypto-Schichten:

```mermaid
flowchart TD
  A["Schluesselaustausch (z.B. Curve25519 / Diffie-Hellman)"] --> B["abgeleitete Sitzungsschluessel"]
  B --> C["Chiffre (AES-CTR / ChaCha20): Vertraulichkeit"]
  B --> D["MAC (HMAC-SHA256): Integritaet jedes Pakets"]
  A -.->|nutzt| H["Hash SHA-256"]
  D -.->|nutzt| H
```

Durch alle drei zieht sich **SHA-256**: Der Schlüsselaustausch hasht damit das
Austausch-Protokoll zum Sitzungsschlüssel, und die Paket-Integrität sichert
**HMAC-SHA256**. Ohne eine *korrekte* SHA-256 ist jeder weitere Schritt wertlos –
also ist sie der richtige Anfang. Sie hat zwei weitere Vorzüge: Sie ist **ohne
Netz testbar** (reine Rechnung, Eingabe → Hash, gegen bekannte Sollwerte), und das
Board hat sie bereits **in Hardware** (Bitcoin-Miner / [Kapitel CR](#chap-CR-kryptoeinheit-sha256)).
Unsere Software-Fassung ist der portable Referenzweg, den der SSH-Code später nutzt
und bei Bedarf gegen den Hardware-Core austauschen kann.

## SSHK.2 SHA-256 in 90 Zeilen

Die Datei [`sha256.c`](../linux/sha256.c) ist freistehend (keine libc) und damit
sowohl unter Linux (in der `nsh`) als auch bare-metal einsetzbar. Der Kern ist die
Kompressionsfunktion nach FIPS 180-4: Aus einem 64-Byte-Block werden 64
*Message-Schedule*-Wörter `w[0..63]` berechnet und in 64 Runden mit acht
Arbeitsvariablen `a..h` und den Konstanten `K[]` verrührt.

```c
for(i=0;i<64;i++){
    u32 S1 = ror(e,6) ^ ror(e,11) ^ ror(e,25);
    u32 ch = (e&f) ^ ((~e)&g);
    u32 t1 = h + S1 + ch + K[i] + w[i];
    u32 S0 = ror(a,2) ^ ror(a,13) ^ ror(a,22);
    u32 maj= (a&b) ^ (a&cc) ^ (b&cc);
    u32 t2 = S0 + maj;
    h=g; g=f; f=e; e=d+t1; d=cc; cc=b; b=a; a=t1+t2;
}
```

Drumherum liegt die übliche Streaming-Schnittstelle `sha256_init / _update / _final`:
`update` sammelt Bytes blockweise, `final` hängt das `0x80`-Padding und die
64-Bit-Längenangabe an und spült den letzten Block durch. Der mehrteilige Aufbau ist
kein Luxus – SSH hasht Datenstücke, die nacheinander kommen, nicht einen fertigen
Puffer.

## SSHK.3 HMAC: aus einem Hash wird ein Schlüssel-gebundener Prüfwert

Ein nackter Hash sichert *Integrität*, aber nicht *Authentizität* – jeder kann einen
Hash neu bilden. HMAC (RFC 2104) bindet den Hash an einen geheimen Schlüssel, indem es
zweimal hasht, mit dem Schlüssel verkämmt (`ipad`/`opad`):

```c
HMAC(K,m) = SHA256( (K⊕opad) ∥ SHA256( (K⊕ipad) ∥ m ) )
```

Ist der Schlüssel länger als die Blocklänge (64 Byte), wird er zuerst gehasht. Das
sind in C keine 15 Zeilen – aber genau das, womit SSH später jedes empfangene Paket
auf Unversehrtheit prüft.

## SSHK.4 Der Beweis: Testvektoren statt Vertrauen

Krypto, die man nicht gegen offizielle Vektoren geprüft hat, ist Zierrat. Darum liegt
neben dem Modul ein Host-Selbsttest [`sha256_test.c`](../linux/sha256_test.c), der
gegen die Standard-Vektoren prüft – SHA-256 aus FIPS 180-4, HMAC aus RFC 4231:

```
$ cc -O2 -o sha256_test sha256_test.c && ./sha256_test
  [OK] SHA256("")
  [OK] SHA256("abc")
  [OK] SHA256(56-Byte-Meldung)
  [OK] HMAC Testfall 1
  [OK] HMAC Testfall 2
ALLE 5/5 Tests bestanden
```

Zum Beispiel muss `SHA256("abc")` exakt
`ba7816bf…f20015ad` ergeben und `HMAC(key=0x0b×20, "Hi There")` exakt
`b0344c61…2e32cff7`. Stimmt ein Bit nicht, schlägt der Test fehl. Damit ist das
Fundament **bewiesen korrekt** – unabhängig vom Board, unabhängig vom Netz. Dieselbe
Quelle baut auch als `rv32ima`-freistehendes Objekt (≈ 800 Byte), läuft also später
unverändert auf dem eigenen Kern.

## SSHK.5 Die Record-Chiffre: ChaCha20-Poly1305 (AEAD)

SHA-256 und HMAC sichern *Integrität*; die eigentliche *Vertraulichkeit* braucht eine
Chiffre. Moderne SSH-Server (OpenSSH) bevorzugen `chacha20-poly1305@openssh.com`, und
der zugrunde liegende Baustein ist RFC 8439: **ChaCha20** als Stromchiffre plus
**Poly1305** als Einweg-Authentikator, zusammengefasst zu einem **AEAD** (Authenticated
Encryption with Associated Data). Genau diese Kombination ist jetzt als freistehender
C-Baustein [`chacha20poly1305.c`](../linux/chacha20poly1305.c) gebaut und geprüft.

**Warum ChaCha20 und nicht AES?** Ein AES-Core liegt zwar in Hardware vor
([AESU](#chap-AESU-aes-einheit)), aber ChaCha20 ist reine **ARX-Arithmetik** – nur
Addition, Rotation und XOR auf 32-Bit-Wörtern. Das läuft ohne Tabellen, ohne
Spezialbefehle und **seitenkanalarm** direkt auf dem RV32-Kern. Der Zustand ist eine
4×4-Matrix aus Konstante („expand 32-byte k"), 256-Bit-Schlüssel, Blockzähler und
96-Bit-Nonce; 20 Runden `quarter_round` erzeugen pro Aufruf 64 Byte Schlüsselstrom,
der mit dem Klartext ge-XOR-t wird.

```c
#define QR(a,b,c,d) \
  a+=b; d^=a; d=rotl(d,16); c+=d; b^=c; b=rotl(b,12); \
  a+=b; d^=a; d=rotl(d, 8); c+=d; b^=c; b=rotl(b, 7);
```

**Poly1305** ist der Authentikator: eine Polynom-Auswertung modulo des Primzahlkörpers
2¹³⁰−5. Weil 130-Bit-Zahlen auf einem 32-Bit-Kern sonst nicht darstellbar sind, nutzt
die Implementierung die bewährte **5×26-Bit-Limb-Darstellung** (donna32-Stil); die
Multiplikation `h·r mod p` braucht 64-Bit-Produkte (also `__muldi3` aus libgcc). Der
Einmal-Schlüssel kommt aus dem ChaCha20-Block 0 mit Zähler 0; der Nutzdatenstrom wird
ab Zähler 1 chiffriert. Der **AEAD-Tag** deckt `AAD ∥ pad ∥ Ciphertext ∥ pad ∥ len(AAD)
∥ len(CT)` ab – so sind auch die unverschlüsselten Zusatzdaten mitgesichert.

Der Beweis läuft wie bei SHA-256 gegen **offizielle Vektoren** – RFC 8439 §2.5.2
(Poly1305) und §2.8.2 (die komplette AEAD-Beispielmeldung „Ladies and Gentlemen…").
Der Host-Selbsttest [`chacha20poly1305_test.c`](../linux/chacha20poly1305_test.c)
prüft fünf Dinge: den Poly1305-Tag, Ciphertext und Tag der AEAD-Verschlüsselung, das
verlustfreie Entschlüsseln bei gültigem Tag und – besonders wichtig – dass ein einziges
gekipptes Ciphertext-Byte die Prüfung **abweist** (konstantzeitiger Vergleich):

```
$ cc -O2 -o ccp chacha20poly1305_test.c && ./ccp
  [OK]     Poly1305 (RFC 8439 2.5.2)
  [OK]     AEAD verschluesseln: Ciphertext (2.8.2)
  [OK]     AEAD verschluesseln: Tag (2.8.2)
  [OK]     AEAD entschluesseln akzeptiert gueltigen Tag
  [OK]     AEAD entschluesseln weist manipulierten Ciphertext ab
ALLE 5/5 Tests bestanden
```

Beide Krypto-Bausteine laufen gebündelt über das Skript
[`test-ssh-crypto.sh`](../linux/test-ssh-crypto.sh), das am Ende
„SSH-KRYPTO: alle Selbsttests bestanden." meldet. Damit stehen jetzt **zwei** der drei
SSH-Krypto-Schichten bewiesen bereit: Integrität (HMAC) *und* Vertraulichkeit
(ChaCha20-Poly1305). Es fehlt nur noch der Schlüsselaustausch (Curve25519), um sie
sicher mit frischen Sitzungsschlüsseln zu füttern.

## SSHK.6 Der Schlüsselaustausch: X25519 (Curve25519)

Chiffre und MAC brauchen einen **gemeinsamen geheimen Sitzungsschlüssel** – aber
über eine abgehörte Leitung. Das löst ein **Diffie-Hellman-Schlüsselaustausch**:
Beide Seiten würfeln einen privaten Skalar, schicken sich den daraus berechneten
öffentlichen Punkt, und aus *eigenem privaten × fremdem öffentlichen* fällt auf beiden
Seiten derselbe Wert – den ein Lauscher aus den beiden öffentlichen Punkten nicht
berechnen kann. Modernes SSH nutzt dafür **X25519** (RFC 7748), die Skalarmultiplikation
auf der Montgomery-Kurve *Curve25519* über dem Primkörper GF(2²⁵⁵−19). Das ist jetzt als
[`curve25519.c`](../linux/curve25519.c) gebaut und gegen die RFC-Vektoren bewiesen.

**Die Mathematik in einem Satz:** Ein Punkt ist durch seine *u*-Koordinate gegeben; die
Skalarmultiplikation `k·P` wird über die **Montgomery-Leiter** berechnet – pro Skalarbit
ein kombinierter Verdopplungs-/Additionsschritt, dessen Zweige durch einen
**konstantzeitigen Tausch** (`fe_cswap`) vertauscht werden, damit das geheime Bit keine
Zeit-Seitenspur hinterlässt. Die eigentliche Arbeit steckt in der Feldarithmetik modulo
2²⁵⁵−19.

**Die bewusste Design-Entscheidung:** Feldelemente sind hier schlicht **8×32-Bit-Zahlen**
(256 Bit, little-endian), und die Reduktion modulo p nutzt die hübsche Identität
**2²⁵⁶ ≡ 38 (mod p)**: Nach einer Schulbuch-Multiplikation zu 512 Bit wird die obere
Hälfte einfach mit 38 multipliziert und auf die untere addiert (`cc_reduce_carry`),
analog 2²⁵⁵ ≡ 19 beim finalen Normalisieren (`fe_freeze`). Das ist langsamer als die
übliche 10-Glieder-Radix-2²⁵·⁵-Darstellung, aber viel leichter nachzuvollziehen – und
für *einen* Schlüsselaustausch pro Sitzung schnell genug. Die 64-Bit-Produkte laufen auf
dem RV32-Kern über dieselbe libgcc-Routine (`__muldi3`) wie schon bei Poly1305. Die
Inverse (für die Division `x2/z2` am Ende) kommt aus dem kleinen Satz von Fermat als
`z^(p−2)` über eine feste Additionskette (254 Quadrierungen + 11 Multiplikationen).

Der Beweis läuft gegen **RFC 7748** direkt: die beiden Einzelvektoren aus §5.2 *und*
der komplette Diffie-Hellman aus §6.1 – also Alices und Bobs öffentliche Schlüssel aus
dem Basispunkt *u=9* und das auf beiden Seiten identische gemeinsame Geheimnis. Der
Host-Selbsttest [`curve25519_test.c`](../linux/curve25519_test.c):

```
$ cc -O2 -o x25519 curve25519_test.c && ./x25519
  [OK]     5.2 Vektor 1
  [OK]     5.2 Vektor 2
  [OK]     6.1 oeffentl. Schluessel A
  [OK]     6.1 oeffentl. Schluessel B
  [OK]     6.1 gemeinsames Geheimnis A==B
  [OK]     6.1 gemeinsames Geheimnis == Soll
ALLE 6/6 Tests bestanden
```

Als freistehendes rv32ima-Objekt sind das nur **≈ 2,9 KB** Code, komplett ohne
`.data`/`.bss` (alle Zwischenwerte auf dem Stack). Damit stehen jetzt **alle drei**
kryptografischen Kern-Primitive von SSH bewiesen bereit: Schlüsselaustausch (X25519),
Vertraulichkeit (ChaCha20-Poly1305) und Integrität (HMAC-SHA256). Was noch fehlt, ist
kein Krypto-Baustein mehr, sondern das **Protokoll**, das sie verdrahtet – und eine
Quelle echter Zufallszahlen für die privaten Skalare.

## SSHK.7 Zufallszahlen: der Generator (HMAC-DRBG) und die Entropie

Der private X25519-Skalar, die SSH-Cookies, die Nonces – all das muss **nicht
vorhersagbar** sein. Ein Angreifer, der den Zufall erraten kann, bricht die ganze
Sitzung, egal wie gut die Mathematik ist. Zufall hat **zwei Zutaten**, die man sauber
trennen muss:

1. **Entropie** – echte, physikalische Unvorhersagbarkeit. Die kann Software *nicht*
   erzeugen; sie muss aus der Hardware kommen (Takt-Jitter, Ring-Oszillator,
   Rauschen). Das ist der noch offene Hardware-Teil.
2. **Der Generator (DRBG)** – eine kryptografische Funktion, die aus einem *einmaligen*
   Entropie-Keim (dem „Seed") einen praktisch unbegrenzten Strom nicht vorhersagbarer
   Bytes macht. Das ist reine, prüfbare Software – und ab jetzt gebaut.

Gebaut ist **HMAC-DRBG** nach NIST SP 800-90A mit SHA-256
([`hmac_drbg.c`](../linux/hmac_drbg.c)). Der Zustand sind zwei 32-Byte-Register `K`
(der HMAC-Schlüssel) und `V` (der „laufende Wert"). Jede Ausgabe entsteht als
`V = HMAC(K, V)`, und die `update`-Funktion verrührt bei jedem Schritt Schlüssel und
Wert neu – optional mit frischem Eingabematerial. Drei Operationen:

- **instantiate**(entropy ∥ nonce ∥ personalization) – setzt `K=0…0`, `V=1…1` und rührt
  den Seed ein.
- **generate**(n) – liefert *n* Bytes (blockweise je 32), danach ein `update`, damit ein
  späterer Angreifer aus bekannten Ausgaben **nicht rückwärts** auf frühere schließen
  kann (Vorwärtssicherheit).
- **reseed**(neue_entropy) – mischt frische Entropie ein, ohne den Generator neu
  aufzusetzen.

Das Entscheidende ist wieder der **Beweis gegen einen autoritativen Vektor**: OpenSSLs
`HMAC-DRBG-KDF`-Testwert für SHA-256 (aus RFC-6979-Zwischenwerten abgeleitet, von
OpenSSLs Testsuite gegengeprüft). Reproduziert der eigene Code diesen Wert bitgenau,
stimmen Instanziierung, `update` und `generate`. Die weiteren Fälle (Mehrblock,
Personalization + AdditionalInput, Reseed) kommen aus einer spec-treuen Referenz, die
zuvor exakt denselben autoritativen Vektor erzeugt hat:

```
$ cc -O2 -o drbg hmac_drbg_test.c && ./drbg
  [OK]     OpenSSL/RFC-6979-Vektor (SHA-256, 1 Block)
  [OK]     Mehrblock 128 Byte (1. generate)
  [OK]     Mehrblock 128 Byte (2. generate, Zustand fortgefuehrt)
  [OK]     Personalization + AdditionalInput (1. generate)
  [OK]     Personalization + AdditionalInput (2. generate)
  [OK]     Reseed + generate 64 Byte
ALLE 6/6 Tests bestanden
```

Freistehend sind das nur ≈ 2,5 KB auf **reinem RV32I** – ganz ohne libgcc, weil
SHA-256/HMAC nur Addition, XOR und Schieben brauchen. Was bleibt, ist die
**Entropiequelle**: Am Board wird der Seed aus physikalischem Jitter gewonnen
(z. B. ein freilaufender Ring-Oszillator, gegen den stabilen 27-MHz-Quarz abgetastet,
von-Neumann-entzerrt). Dieser Hardware-Baustein lässt sich – anders als die obigen
Primitive – **nicht im Simulator gegen einen Sollwert prüfen** (echter Zufall hat
keinen Sollwert); er ist erst am echten Silizium statistisch bewertbar und daher der
nächste, noch offene Schritt.

## SSHK.8 Signaturen: Ed25519 (Host- und Nutzerschlüssel)

Schlüsselaustausch, Chiffre, MAC und Zufall sichern die *Leitung* – aber woher weiß der
Client, dass er mit dem **richtigen** Server spricht und nicht mit einem Angreifer in der
Mitte? Dafür hat der Server einen **Host-Schlüssel**, mit dem er den Handschlag
*signiert*; der Client prüft die Signatur gegen den bekannten öffentlichen Host-Schlüssel
(das ist die berühmte Zeile „The authenticity of host … can't be established" beim ersten
Verbinden). Modernes OpenSSH nutzt dafür **Ed25519** (RFC 8032) – und genau das ist jetzt
als [`ed25519.c`](../linux/ed25519.c) gebaut.

Ed25519 ist ein **Signaturverfahren** auf derselben Kurve wie X25519, nur in der
*verdrehten Edwards-Form*. Es wiederverwendet darum unsere komplette GF(2²⁵⁵−19)-
Feldarithmetik aus [SSHK.6](#chap-SSHK-ssh-krypto-grundlage) und braucht zusätzlich nur
zwei Bausteine: **SHA-512** (die große Schwester von SHA-256, mit 64-Bit-Wörtern und 80
Runden) und die **Punktarithmetik** der Edwards-Gruppe. Die Punkte liegen in *erweiterten
Koordinaten* (X,Y,Z,T); die Additionsformel ist **vollständig** (bei Ed25519 ist a=−1 ein
Quadrat und d ein Nicht-Quadrat, darum gibt es keine Sonderfälle) – eine einzige Formel
rechnet Verdoppeln *und* Addieren.

Drei Operationen bilden das Verfahren:

- **Schlüssel**: Aus dem 32-Byte-Seed wird per SHA-512 ein Skalar `a` abgeleitet; der
  öffentliche Schlüssel ist der Kurvenpunkt `A = a·B` (B = fester Basispunkt),
  komprimiert auf 32 Byte (y-Koordinate + Vorzeichenbit von x).
- **Signieren**: `r = H(prefix ∥ m) mod L`, `R = r·B`, dann
  `S = (r + H(R ∥ A ∥ m)·a) mod L`. Signatur = `(R, S)`, 64 Byte. `L` ist die
  Gruppenordnung; die Rechnung modulo `L` erledigt eine kleine Bignum-Division.
- **Prüfen**: akzeptiere genau dann, wenn `S·B = R + H(R ∥ A ∥ m)·A`. Dazu müssen die
  komprimierten Punkte `A` und `R` *dekomprimiert* werden – inklusive Quadratwurzel im
  Körper (`x` aus `y` zurückrechnen).

Der Beweis gegen **RFC 8032** ist streng: für drei Vektoren (Fall 2 und 3 sind die
Original-RFC-Keys) wird der öffentliche Schlüssel nachgebildet, die Signatur **bitgenau**
reproduziert, die gültige Signatur akzeptiert und eine um ein Bit verfälschte abgewiesen
– dazu SHA-512 gegen den FIPS-Vektor:

```
$ cc -O2 -o ed25519 ed25519_test.c && ./ed25519
  [OK]     SHA512("abc")
  [OK]     Fall 1: oeffentlicher Schluessel
  [OK]     Fall 1: Signatur == Soll
  [OK]     Fall 1: Verifikation akzeptiert
  [OK]     Fall 1: verfaelschte Signatur abgewiesen
  …
ALLE 13/13 Tests bestanden
```

Freistehend sind das ≈ 11,6 KB auf rv32ima (die 64-Bit-Multiplikationen der Feld- und
Skalararithmetik laufen über dieselbe libgcc-Routine wie bei X25519/Poly1305). Damit ist
die **Authentifizierungs-Seite** von SSH abgedeckt: Host-Schlüssel-Signatur und
Public-Key-Nutzer-Anmeldung (`ssh-ed25519`) stehen kryptografisch bereit.

## SSHK.9 Die Transportschicht: Pakete, Schlüsselaustausch, Sitzungsschlüssel

Jetzt werden die Einzelteile zur **SSH-Transportschicht** (RFC 4253 + RFC 8731)
verdrahtet – der Schicht, die aus den Primitiven eine echte, verschlüsselte Sitzung
macht. Das steht als [`ssh_proto.c`](../linux/ssh_proto.c) und besteht aus vier Teilen:

**1. Die Wire-Typen.** SSH kodiert alles in wenigen Grundformen: `uint32`
(4 Byte big-endian), `string` (4-Byte-Länge + Bytes) und `mpint` (eine große Zahl,
führende Nullen gestrichen, ein `0x00` davor falls das oberste Bit gesetzt ist – sonst
sähe die positive Zahl negativ aus). Alles Weitere baut darauf auf.

**2. Die Paketchiffre `chacha20-poly1305@openssh.com`.** Sie hat eine Besonderheit:
Die **Paketlänge wird separat verschlüsselt** (mit einem eigenen ChaCha20-Schlüssel
`K_len`), damit ein Angreifer nicht einmal die Längen der Pakete mitlesen kann, bevor
der MAC geprüft ist. Die Nutzdaten verschlüsselt der Hauptschlüssel `K_main`, und der
Poly1305-Tag (Schlüssel aus ChaCha20-Block 0) deckt *beide* verschlüsselten Teile ab.
Die Sequenznummer des Pakets dient als Nonce – so ist jedes Paket anders verschlüsselt,
auch bei gleichem Inhalt, und Umsortieren/Wiedereinspielen fliegt auf. (Technisch ist das
die klassische ChaCha20-Variante mit 64-Bit-Nonce; unsere RFC-8439-Routine erzeugt sie
mit der Nonce `0…0 ∥ Sequenznummer`.)

**3. Der Schlüsselaustausch `curve25519-sha256`.** Client und Server tauschen ihre
X25519-Punkte `Q_C`, `Q_S` und errechnen das gemeinsame Geheimnis `K`. Der **Exchange-
Hash** `H = SHA256(V_C ∥ V_S ∥ I_C ∥ I_S ∥ K_S ∥ Q_C ∥ Q_S ∥ K)` bindet *den gesamten
Handschlag* – Versionskennungen, Algorithmenlisten, Hostschlüssel, beide Punkte und das
Geheimnis – in eine einzige Prüfsumme. Diese signiert der Server mit seinem
Ed25519-Hostschlüssel; stimmt die Signatur, weiß der Client, dass niemand dazwischensaß.

**4. Die Schlüsselableitung (KDF, RFC 4253 §7.2).** Aus `K` und `H` werden per
wiederholtem Hashen sechs unabhängige Werte abgeleitet: zwei IVs, zwei
Verschlüsselungs- und zwei MAC-Schlüssel (Buchstaben `A`–`F`), jeder Richtung die
eigenen. `H` der ersten Runde ist zugleich die bleibende **Session-ID**.

Der Beweis läuft dreifach: Die Paketchiffre, der Exchange-Hash und die KDF werden gegen
eine spec-treue Referenz geprüft (bitgenau), und darüber hinaus läuft ein
**vollständiger Handschlag in einem Programm** – Client und Server erzeugen ephemere
X25519-Schlüssel, einigen sich auf `K`, bilden beide dasselbe `H`, der Server signiert
es mit Ed25519, der Client verifiziert, beide leiten denselben Sitzungsschlüssel ab, und
schließlich versiegelt die eine Seite ein Paket, das die andere fehlerfrei öffnet:

```
$ cc -O2 -o sshproto ssh_proto_test.c && ./sshproto
  [OK]     chacha20-poly1305@openssh.com Versiegeln == Referenz
  [OK]     openssh-Chiffre Round-Trip (open == Klartext)
  [OK]     openssh-Chiffre weist manipuliertes Paket ab
  [OK]     curve25519-sha256 Exchange-Hash == Referenz
  [OK]     RFC-4253-KDF (A/C/E, 64 Byte) == Referenz
  [OK]     Handshake: gemeinsames X25519-Geheimnis identisch
  [OK]     Handshake: Exchange-Hash beidseitig identisch
  [OK]     Handshake: Client verifiziert Server-Signatur ueber H
  [OK]     Handshake: abgeleiteter Sitzungsschluessel beidseitig gleich
  [OK]     Handshake: Paket-Round-Trip ueber abgeleiteten Schluessel
ALLE 10/10 Tests bestanden
```

Damit ist die **kryptografische Transportschicht vollständig und in sich bewiesen**.
Der eigentliche Nachrichtenaustausch (`SSH_MSG_KEXINIT`, `NEWKEYS`, `SERVICE_REQUEST`,
Auth- und Kanal-Nachrichten), die Benutzer-Authentifizierung und das Anhängen einer Shell
folgen in den nächsten Abschnitten – bis hin zur **bewiesenen Interoperabilität mit echtem
OpenSSH** (SSHK.13). Was danach zum Board-Login bleibt, ist kein Krypto mehr, sondern allein
die **Verdrahtung mit der Außenwelt** (UART/W5500).

## SSHK.10 Die Entropiequelle: ein Hardware-TRNG (und ein ehrlicher Befund)

Der HMAC-DRBG aus [SSHK.7](#chap-SSHK-ssh-krypto-grundlage) macht aus einem Keim einen
Strom – aber der **Keim selbst** muss echt zufällig sein. Und hier stößt man an eine
harte Grenze: Der ganze Chip wird von *einem* 27-MHz-Quarz getaktet, und alle
rPLL-Takte sind daran phasenstarr gekoppelt. Zwischen zwei abgeleiteten Takten gibt es
darum **keine** Entropie – ihre Differenz ist deterministisch. Die einzige echte
On-Chip-Quelle ist ein **freilaufender Ring-Oszillator**: eine ungerade Inverterkette,
die als geschlossene Schleife schwingt, mit einer Frequenz, die mit Temperatur und
Rauschen driftet. Ihr *Jitter* gegen den Systemtakt ist physikalisch unvorhersagbar.

Der Entwurf [`trng.v`](../trng.v) setzt das klassisch um: mehrere Ring-Oszillatoren
werden mit dem Systemtakt abgetastet und ver-XOR-t (roher Zufallsbit), ein
**Von-Neumann-Entzerrer** entfernt die Verzerrung (aus den Paaren `01→0`, `10→1`, `00`
und `11` werden verworfen – so werden aus leicht unfairen Bits faire), und je 32
entzerrte Bits bilden ein Entropiewort. Dieses Wort speist als Keim den HMAC-DRBG, der
die kryptografische Verwischung übernimmt.

**Der ehrliche Befund.** Dieser Baustein lässt sich – anders als alle vorigen – *nicht*
sauber fertigstellen und abnehmen, und zwar aus zwei Gründen:

1. **Der Oszillator überlebt die offene Synthese nicht.** Ein Ring-Oszillator ist eine
   *kombinatorische Schleife*. `yosys synth_gowin` meldet „Couldn't topologically sort
   cells", schneidet die Schleife auf und optimiert die gesamte Folgelogik weg – übrig
   bleiben nur I/O-Buffer. Ein `(* keep *)` am Draht genügt nicht; für echtes Silizium
   müsste der Ring aus **harten LUT1-Primitiven** instanziiert werden, und
   nextpnr-himbaechel müsste die Schleife überhaupt routen. Das ist Vendor-Flow-Arbeit,
   die erst am Board abschließbar ist.
2. **Entropie hat keinen Sollwert.** Selbst wenn der Oszillator schwingt: *dass* sein
   Jitter als Zufall taugt, lässt sich nur am echten Silizium **statistisch** messen
   (Bias, Autokorrelation, min-entropy), nicht im Simulator gegen einen erwarteten Wert
   prüfen.

Was deshalb *geprüft* ist: das gesamte **Rundherum** – Entzerrer und Sammel-FSM. Mit
einem LFSR-Ersatz (`` `define SIM ``) statt des Oszillators läuft
[`sim_trng.sh`](../sim_trng.sh) grün (8/8: Wörter werden fertig, unterscheiden sich, die
`take`-Abholung arbeitet), und `synth_gowin` bildet daraus echte Logik (≈ 83 Flipflops).
So ist die Logik um die Entropie herum bewiesen; die Jitter-Physik und die
Entropie-Qualität bleiben als einzige Punkte dem Board vorbehalten. Das ist die ehrliche
Grenze des Simulator-Weges – und genau deshalb hier klar benannt, statt sie zu übergehen.

## SSHK.11 Die Nachrichtenschicht: ein kompletter Handschlag

Die Transport-*Krypto* aus [SSHK.9](#chap-SSHK-ssh-krypto-grundlage) wird jetzt zu
echten **SSH-Nachrichten** zusammengesetzt – dem Protokoll-Ablauf, den auch OpenSSH
spricht. Das steht als [`ssh_msg.c`](../linux/ssh_msg.c) und besteht aus der
**Paketschicht** (gerahmter Versand/Empfang mit Sequenznummern über der
openssh-Chiffre) und den **KEX-Nachrichten**:

- `SSH_MSG_KEXINIT` (20): beide Seiten schicken ihre unterstützten Algorithmen als
  *name-lists* (hier: `curve25519-sha256`, `ssh-ed25519`,
  `chacha20-poly1305@openssh.com`). Die kompletten KEXINIT-Payloads gehen als `I_C`/`I_S`
  in den Exchange-Hash – so ist auch die Algorithmen-Aushandlung signaturgeschützt.
- `SSH_MSG_KEX_ECDH_INIT` (30): der Client schickt seinen X25519-Punkt `Q_C`.
- `SSH_MSG_KEX_ECDH_REPLY` (31): der Server antwortet mit dem Hostschlüssel-Blob
  (`string("ssh-ed25519") ∥ string(pub)`), seinem Punkt `Q_S` und der Ed25519-Signatur
  über den Exchange-Hash `H`.

Der Beweis ist ein **vollständiger Handschlag in einem Programm** – Client und Server
tauschen echte Byte-Nachrichten (nur ohne Sockets): Der Client baut KEXINIT und
KEX_ECDH_INIT, der Server parst `Q_C`, bildet `K`, `H` und die Signatur und baut
KEX_ECDH_REPLY; der Client parst Hostschlüssel, `Q_S` und Signatur *aus den Byte-Puffern*,
rechnet dasselbe `K` und `H`, **verifiziert die Hostschlüssel-Signatur**, und danach
leiten beide dieselben Richtungsschlüssel ab und schicken sich **verschlüsselte Pakete**:

```
$ cc -O2 -o sshmsg ssh_msg_test.c && ./sshmsg
  [OK]     KEXINIT gebaut (Client+Server)
  [OK]     Server parst KEX_ECDH_INIT (Q_C korrekt)
  [OK]     Client parst KEX_ECDH_REPLY (Hostkey/Q_S/Signatur)
  [OK]     Client: K stimmt beidseitig
  [OK]     Client: Exchange-Hash stimmt beidseitig
  [OK]     Client verifiziert Hostschluessel-Signatur ueber H
  [OK]     Sitzungsschluessel c->s beidseitig gleich
  [OK]     Sitzungsschluessel s->c beidseitig gleich
  [OK]     verschluesseltes Paket Client->Server
  [OK]     verschluesseltes Paket Server->Client
  [OK]     manipuliertes Paket wird abgewiesen
  [OK]     Server akzeptiert gueltige Public-Key-Authentifizierung
  [OK]     Server weist verfaelschte Authentifizierung ab
  [OK]     Server weist Authentifizierung mit falscher Session-ID ab
  [OK]     Kanal: Server empfaengt CHANNEL_OPEN session
  [OK]     Kanal: Client empfaengt OPEN_CONFIRMATION
  [OK]     Kanal: Shell angefordert + CHANNEL_SUCCESS
  [OK]     Kanal: CHANNEL_DATA Eingabe Client->Server
  [OK]     Kanal: CHANNEL_DATA Shell-Ausgabe Server->Client
ALLE 19/19 Tests bestanden
```

Damit läuft der **gesamte SSH-Schlüsselaustausch als echter Nachrichtenfluss** –
exakt die Bytes, die über die Leitung gingen, nur dass die Leitung hier ein Puffer ist.

**Auch die Anmeldung ist dabei.** Die Public-Key-Authentifizierung (RFC 4252 §7) ist
mitgebaut: Der Client signiert mit seinem Ed25519-Nutzerschlüssel einen Block, der die
**Session-ID** (den ersten Exchange-Hash `H`), den Benutzernamen und den öffentlichen
Schlüssel enthält, und schickt ihn als `SSH_MSG_USERAUTH_REQUEST`. Der Server baut
denselben Block nach und prüft die Signatur. Weil die Session-ID eingebunden ist, lässt
sich eine abgefangene Anmeldung **nicht in einer anderen Sitzung wiederverwenden** – der
Test weist genau das (verfälschte Signatur *und* falsche Session-ID) ab.

**Und auch die interaktive Sitzung läuft schon.** Auf der verschlüsselten Paketschicht
sitzt das **Kanal-/Shell-Multiplexing** (RFC 4254): Der Client öffnet mit
`SSH_MSG_CHANNEL_OPEN` einen `session`-Kanal, der Server bestätigt mit
`CHANNEL_OPEN_CONFIRMATION`, der Client fordert per `CHANNEL_REQUEST "shell"` eine Shell
an, der Server antwortet `CHANNEL_SUCCESS`, und dann fließen Eingabe und Ausgabe als
`CHANNEL_DATA` in beide Richtungen – im Test eine echte Kommandozeile (`uname -a\n`) hin
und die Shell-Antwort zurück, alles durch `ssh_packet_send`/`ssh_packet_recv`
verschlüsselt und integritätsgesichert. Das ist **reines Rahmen-Protokoll ohne neue
Krypto** und reitet vollständig auf den bereits bewiesenen Schichten.

## SSHK.12 Der zusammengesetzte Server: eine Sitzung über eine echte Leitung

Die einzelnen Schichten zu Testzwecken nacheinander aufzurufen ist das eine – sie zu
*einer durchlaufenden Server-Zustandsmaschine* zusammenzusetzen, die von der ersten bis
zur letzten Zeile über **einen Byte-Kanal** spricht, das andere. Genau das ist
[`ssh_server.c`](../linux/ssh_server.c): `ssh_server_run()` und der Gegen-Client
`ssh_client_run()` fahren eine komplette Sitzung über eine **abstrakte Byte-Schnittstelle**
(`ssh_io` mit zwei Callbacks `recv`/`send`):

1. **Versionszeilen-Begrüßung** (RFC 4253 §4.2): beide Seiten senden `SSH-2.0-…\r\n` und
   lesen die Gegenzeile – diese Kennungen gehen (ohne CRLF) als `V_C`/`V_S` in den
   Exchange-Hash.
2. **KEX-Phase in Klartextpaketen**: KEXINIT austauschen, `KEX_ECDH_INIT`/`REPLY`,
   Hostschlüssel-Signatur – noch *unverschlüsselt*, denn die Sitzungsschlüssel stehen erst
   danach fest.
3. **`NEWKEYS`** schaltet beide Seiten auf die **verschlüsselte Paketschicht** um. Die
   laufenden Sequenznummern je Richtung zählen über den Phasenübergang hinweg weiter –
   genau wie es das Protokoll verlangt.
4. **`ssh-userauth`**-Dienst + Public-Key-Authentifizierung, der Server prüft den
   Nutzerschlüssel gegen seine Freigabeliste.
5. **Kanal öffnen, Shell anfordern**, dann `CHANNEL_DATA` hin und her bis `exit`.

Der einzige *neue* Baustein gegenüber SSHK.11 ist die **Ablaufsteuerung** selbst
(Begrüßung, Klartext-Paketrahmen, Sequenznummern-Buchführung, der Umschaltpunkt bei
`NEWKEYS`) – keine neue Krypto. Bewiesen wird das mit echten Bytes durch den Kernel: der
Test [`ssh_server_test.c`](../linux/ssh_server_test.c) spannt ein `socketpair`, startet den
**Server in einem Kindprozess** und den **Client im Elternprozess**, und lässt eine ganze
Sitzung durchlaufen:

```
$ cc -O2 ssh_server_test.c && ./a.out
== SSH-Server Ende-zu-Ende ueber socketpair ==
  [OK]     Client beendet Sitzung sauber (rc=0)
  [OK]     Server beendet Sitzung sauber (rc=0)
  [OK]     Serverantwort stimmt (Shell-Echo)
  [OK]     Fremder Nutzerschluessel: Client scheitert
  [OK]     Server weist Authentifizierung ab
  [OK]     Falscher Hostschluessel: Client bricht ab
ALLE 6/6 Tests bestanden
```

Damit läuft die **gesamte SSH-Sitzung als ein Programm über einen echten Byte-Strom** –
und genau das ist die Form, die später aufs Board wandert: `ssh_io` bekommt dort statt der
Socket-`read`/`write` die **UART-** oder **W5500-Bytes**, die Zustandsmaschine bleibt
Zeile für Zeile dieselbe. Die Negativfälle zeigen, dass die Sicherheit trägt: ein fremder
Nutzerschlüssel wird abgewiesen, und ein nicht erwarteter Hostschlüssel (known-hosts-
Mismatch) lässt den Client sofort abbrechen.

Dass die eigene Gegenstelle sich versteht, ist das eine – ob ein **echter, fremder
SSH-Client** mit dem Server redet, das andere. Genau das ist der nächste Abschnitt.

## SSHK.13 Der Härtetest: Interoperabilität mit echtem OpenSSH

Bis hierher sprachen immer *zwei Stücke desselben Codes* miteinander. Der eigentliche
Beweis, dass hier wirklich **SSH** gebaut wurde und nicht nur ein selbstkonsistentes
Protokoll-Double, ist der Dialog mit einem fremden, ausgereiften Gegenüber: dem
installierten **OpenSSH-Client**. Dafür bekommt `ssh_server_run()` statt des `socketpair`
einen echten **TCP-Socket** ([`ssh_tcpd.c`](../linux/ssh_tcpd.c): bindet `127.0.0.1:<port>`,
nimmt eine Verbindung an, fährt den Server darüber), und dann verbindet sich der echte
`ssh` dagegen:

```
$ ssh-keygen -t ed25519 -f userkey -N ""
$ ./ssh_tcpd 2222 userkey.pub &
$ ssh -p 2222 -i userkey -o StrictHostKeyChecking=no \
      -o UserKnownHostsFile=/dev/null testuser@127.0.0.1 'hallo'
nanosipeed ssh bereit
```

Damit der echte Client zufrieden ist, mussten drei Dinge **auf das Bit genau** stimmen,
die der eigene Client großzügiger gehandhabt hatte:

- **Klartext-Polsterung der KEX-Pakete** (RFC 4253 §6): vor `NEWKEYS` – also noch
  unverschlüsselt – verlangt OpenSSH, dass `(4 + 1 + Nutzlast + Polster)` ein Vielfaches
  von 8 ist, das **Längenfeld mitgezählt**. (Erst die AEAD-Chiffre
  `chacha20-poly1305@openssh.com` lässt das Längenfeld außen vor, weil sie es separat
  verschlüsselt.) Dieser Unterschied war der eine echte Fehler, den der Interop-Test
  aufdeckte.
- **Der Userauth-Ablauf**: OpenSSH probiert zuerst `none` (→ `USERAUTH_FAILURE` mit der
  Methodenliste `publickey`), schickt dann eine **Schlüssel-Probe** ohne Signatur
  (→ `USERAUTH_PK_OK`) und erst danach die **signierte** Anfrage (→ `USERAUTH_SUCCESS`).
  Der Server muss diesen Dreischritt mitspielen.
- **Die Kanal-Phase**: `pty-req`/`env` höflich beantworten, `shell` **und** `exec`
  akzeptieren, am Ende `exit-status`, `CHANNEL_EOF` und `CHANNEL_CLOSE` senden; ein
  zwischendurch eintreffender `GLOBAL_REQUEST` wird übersprungen.

Dass Chiffre, Exchange-Hash, KDF und die Ed25519-Signaturen stimmten, bestätigte sich dabei
*implizit und streng*: liefe auch nur ein Bit davon anders, käme die Authentifizierung nie
zustande. Der Interop-Test [`test-ssh-interop.sh`](../linux/test-ssh-interop.sh) prüft
gegen den echten Client und besteht alle acht Prüfungen:

```
== SSH-Interop mit echtem OpenSSH (OpenSSH_10.2p1 …) ==
  [OK]     autorisiert: ssh-Client Exit 0
  [OK]     autorisiert: Server rc 0
  [OK]     autorisiert: Server-Begruessung empfangen
  [OK]     fremder Schluessel: ssh-Client scheitert
  [OK]     fremder Schluessel: Server weist ab
  [OK]     interaktive Shell: Server-Echo empfangen
  [OK]     sshd_nano ueber Byte-Strom (ProxyCommand)
  [OK]     Eigencode-Client gegen eigenen Server (TCP)
```

**Und die Gegenrichtung.** Symmetrisch dazu gibt es einen Eigencode-*Client*
[`ssh_nano_client.c`](../linux/ssh_nano_client.c), der sich wie `ssh` verhält: verbinden,
Handschlag, Hostschlüssel prüfen, per Ed25519 anmelden, ein Kommando per `exec` ausführen,
dessen Ausgabe drucken. Er besteht sowohl gegen den eigenen Server über echtes TCP (Prüfung
in `test-ssh-interop.sh`) als auch – das ist der eigentliche Beweis – gegen einen **echten
OpenSSH-`sshd`**. Letzteres ganz ohne Systemänderung und ohne root: der `sshd` wird nur
*heruntergeladen* (kein Install) und läuft in einem unprivilegierten User-Namespace; das
kapselt [`test-ssh-client-openssh.sh`](../linux/test-ssh-client-openssh.sh) (überspringt
sich sauber, wenn die Voraussetzungen fehlen):

```
$ ./test-ssh-client-openssh.sh
== Eigencode-SSH-Client gegen ECHTEN OpenSSH-sshd ==
  [OK]     Eigencode-Client fuehrt Kommando auf echtem sshd aus (exit 0, Ausgabe stimmt)
           Ausgabe: nano-interop-ok Linux
```

Im Server-Log des echten `sshd` liest man dabei die eigene Handschrift wieder: *„kex:
algorithm: curve25519-sha256 … host key algorithm: ssh-ed25519 … cipher:
chacha20-poly1305@openssh.com … KEX done … userauth-request … method publickey“* – und am
Ende läuft das Kommando und liefert `exit 0`.

Damit ist der Kreis **in beide Richtungen** geschlossen: der komplett aus Eigencode gebaute
SSH-Stack – von SHA-256 bis zur Kanal-Shell – **spricht mit echtem OpenSSH, als Server wie
als Client**, jeweils eine vollständige, verschlüsselte, authentifizierte Sitzung. Was zum
Board-Login jetzt noch bleibt, ist keine Krypto und kein Protokoll mehr, sondern allein die
Anbindung an die physische Leitung – und die hat schon eine ganz konkrete Form, siehe
nächster Abschnitt.

## SSHK.14 Der deploybare Server: ein Byte-Strom genügt

Der Server braucht kein Betriebssystem-Socket und keinen TCP-Stack – er braucht nur einen
**bidirektionalen Byte-Strom**. Das macht [`sshd_nano.c`](../linux/sshd_nano.c) sichtbar:
ein kleines Programm, das `ssh_server_run()` über **stdin/stdout** fährt (oder über ein
serielles Gerät, wenn man ihm eines als zweites Argument gibt). Genau diese Form wandert
aufs Board – dort ist der Byte-Strom die **UART** (und später der W5500-TCP-Socket).

Dass das keine Theorie ist, zeigt der Test host-seitig: der echte `ssh`-Client wird per
**`ProxyCommand`** direkt an `sshd_nano` gekoppelt, sodass seine Verbindung *die Pipe zu
unserem Server* ist – ohne jedes Netzwerk:

```
$ ssh -o ProxyCommand="./sshd_nano userkey.pub" \
      -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
      -i userkey testuser@nano 'hallo'
nanosipeed ssh bereit
```

Das ist **bitgenau derselbe Server-Code**, der aufs Board kommt; nur die Herkunft der Bytes
unterscheidet sich (Pipe im Test ↔ serielle Leitung am Board). Am Board liefe stattdessen
`sshd_nano authorized_key.pub /dev/ttyS1`, und der Host-Client verbände sich über eine
`ProxyCommand`, die diese serielle Leitung öffnet. (OpenSSH 10 warnt bei
`curve25519-sha256` übrigens, der Austausch sei nicht *post-quantum* – für ein
FPGA-Lernsystem eine bewusst in Kauf genommene, ehrlich dokumentierte Einschränkung; die
Sitzung kommt normal zustande.)

Offen bleibt damit allein die **UART-Validierung am echten Board** (eine reale serielle
Leitung ist, anders als ein Host-Pseudo-Terminal, 8-bit-sauber) – kein Krypto- und kein
Protokollschritt mehr.

## SSHK.15 Der ehrliche Fahrplan zum SSH-Login

Was jetzt steht, ist das Fundament; was noch fehlt, ist viel – und wird erst gebaut,
wenn das Netz am Board (W5500, [Kapitel WIZL](#chap-WIZL-w5500-unter-linux)) real
läuft, damit jeder Schritt prüfbar ist:

| Baustein | Stand | Bemerkung |
|----------|-------|-----------|
| SHA-256 | ✅ fertig, getestet | Software + Hardware-Core vorhanden |
| HMAC-SHA256 | ✅ fertig, getestet | Paket-Integrität |
| ChaCha20 + Poly1305 (AEAD) | ✅ fertig, getestet | Record-Layer-Chiffre, RFC 8439 (siehe SSHK.5) |
| X25519 (Curve25519) / DH | ✅ fertig, getestet | Schlüsselaustausch, RFC 7748 (siehe SSHK.6) |
| Zufallsgenerator (HMAC-DRBG) | ✅ fertig, getestet | CSPRNG, NIST SP 800-90A (siehe SSHK.7) |
| Ed25519-Signatur (SHA-512) | ✅ fertig, getestet | Host-/Nutzerschlüssel, RFC 8032 (siehe SSHK.8) |
| SSH-Transport-Krypto | ✅ fertig, getestet | openssh-Chiffre + KEX-Hash + KDF + Handshake (siehe SSHK.9) |
| Entropiequelle (Hardware-TRNG) | teils | Entzerrer+FSM fertig/sim (SSHK.10); Ring-Oszillator board-/vendor-flow-pendent |
| AES-CTR (Alternative) | teils | AES-Core vorhanden ([AESU](#chap-AESU-aes-einheit)) |
| SSH-Nachrichtenschicht (KEX) | ✅ fertig, getestet | KEXINIT/ECDH, voller In-Memory-Handschlag (siehe SSHK.11) |
| Public-Key-Authentifizierung | ✅ fertig, getestet | USERAUTH publickey, ssh-ed25519, session-gebunden (SSHK.11) |
| Kanal + Shell (Rahmen) | ✅ fertig, getestet | `SSH_MSG_CHANNEL_*`: open/confirm/shell/data, In-Memory Ende-zu-Ende (SSHK.11) |
| Zusammengesetzter Server + Client | ✅ fertig, getestet | ganze Sitzung über `ssh_io`-Byte-Kanal, Ende-zu-Ende über `socketpair` (SSHK.12) |
| **OpenSSH-Interop (Server-Richtung)** | ✅ **fertig, host-verifiziert** | echter `ssh`-Client (OpenSSH 10.2) fährt volle Sitzung gegen den Eigencode-Server über TCP (SSHK.13) |
| **OpenSSH-Interop (Client-Richtung)** | ✅ **fertig, host-verifiziert** | Eigencode-Client (`ssh_nano_client`) fährt volle Sitzung gegen echten OpenSSH-`sshd` (SSHK.13) |
| Deploybarer Server (`sshd_nano`) | ✅ fertig, host-verifiziert | Server über reinen Byte-Strom (stdin/stdout bzw. serielles Gerät), via `ProxyCommand` gegen echten `ssh` geprüft (SSHK.14) |
| SSH über echte Leitung (UART/W5500) | offen (nur Board) | `sshd_nano` am Board an die reale UART hängen; W5500-Weg sobald das Modul da ist |

Der Zwischenschritt dahin ist bereits da: [`telnetd`](#chap-WIZL-w5500-unter-linux)
bietet die Fern-Shell **unverschlüsselt** über TCP. SSH ist im Kern „dasselbe, aber
mit einer verschlüsselten und integritätsgesicherten Transportschicht darunter" – und
deren kryptografische Schichten sind ab jetzt alle gebaut und bewiesen – die einzelnen
Primitive gegen offizielle Vektoren, die Transportschicht (Pakete, Schlüsselaustausch,
Sitzungsschlüssel) gegen eine Referenz und als vollständiger In-Process-Handschlag.
Offen ist nun kein Krypto-Baustein und kein Protokollschritt mehr: die komplette Sitzung –
von der Begrüßung über Auth bis zur Kanal-Shell – läuft als eine Zustandsmaschine über
einen echten Byte-Strom (SSHK.12) und **versteht sich mit einem echten OpenSSH-Client**
(SSHK.13). Es bleibt allein die Verdrahtung mit der Außenwelt: eine Hardware-Entropiequelle
für die privaten Skalare und das Füllen der zwei `ssh_io`-Callbacks mit echten UART- bzw.
W5500-Bytes am Board.
