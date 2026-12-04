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

## SSHK.6 Der ehrliche Fahrplan zum SSH-Login

Was jetzt steht, ist das Fundament; was noch fehlt, ist viel – und wird erst gebaut,
wenn das Netz am Board (W5500, [Kapitel WIZL](#chap-WIZL-w5500-unter-linux)) real
läuft, damit jeder Schritt prüfbar ist:

| Baustein | Stand | Bemerkung |
|----------|-------|-----------|
| SHA-256 | ✅ fertig, getestet | Software + Hardware-Core vorhanden |
| HMAC-SHA256 | ✅ fertig, getestet | Paket-Integrität |
| ChaCha20 + Poly1305 (AEAD) | ✅ fertig, getestet | Record-Layer-Chiffre, RFC 8439 (siehe SSHK.5) |
| Zufallszahlen | offen | echte Entropie nötig (Jitter/Hardware) |
| Curve25519 / DH | offen | Schlüsselaustausch, Big-Integer-Mathematik |
| AES-CTR (Alternative) | teils | AES-Core vorhanden ([AESU](#chap-AESU-aes-einheit)) |
| SSH-Binärpaket-Protokoll | offen | Rahmen, Sequenznummern, KEX-Austausch |
| Authentifizierung + Kanal | offen | Passwort/Key, dann Shell wie bei `telnetd` |

Der Zwischenschritt dahin ist bereits da: [`telnetd`](#chap-WIZL-w5500-unter-linux)
bietet die Fern-Shell **unverschlüsselt** über TCP. SSH ist im Kern „dasselbe, aber
mit einer verschlüsselten und integritätsgesicherten Transportschicht darunter" – und
die erste, wichtigste Zutat dieser Schicht ist ab jetzt gebaut und bewiesen.
