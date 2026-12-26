# CR – Die Kryptoeinheit: SHA-256 in Hardware (für SSH)

SSH ist rechenintensiv: Jedes Paket wird mit einem **MAC** (meist HMAC-SHA-256)
gesichert, der Schlüsselaustausch **hasht** große Datenmengen, Schlüssel werden per
**KDF** aus Hashes abgeleitet, und Host-Key-Fingerprints sind SHA-256-Werte. Auf einem
~50-MHz-Softcore kostet jede SHA-256-Kompressionsrunde in reiner Firmware viele Takte –
und ein Hash besteht aus 64 solchen Runden pro 64-Byte-Block. Das bremst SSH spürbar.

Die Lösung: eine **Kryptoeinheit**, die genau diese Runden in Hardware rechnet. Sie
kapselt den bereits verifizierten SHA-256-Blockkern (`src/cores/sha256.v`, auch im
Bitcoin-Miner genutzt) als speicher-gemappte Peripherie `sha256_accel.v`.

> Einordnung: Dieses Kapitel ergänzt [E6 – SSH und Sicherheit](E6-ssh-sicherheit.md) um
> den **Hardware-Baustein**, der die Hash-Last von der CPU nimmt.

---

## CR.1 Was die Einheit beschleunigt

| SSH-Baustein | Nutzung von SHA-256 |
|---|---|
| **MAC je Paket** | HMAC-SHA-256 sichert Integrität jedes Datenpakets |
| **Schlüsselaustausch** | Der Exchange-Hash (über Kennungen, Keys, Shared Secret) ist ein SHA-256 |
| **Schlüsselableitung (KDF)** | Session-Keys entstehen aus wiederholtem SHA-256 |
| **Host-Key-Fingerprint** | Die `SHA256:…`-Fingerprints sind genau dieser Hash |

Alles, was hasht, wird schneller. (Was die Einheit **nicht** abdeckt, siehe CR.5.)

---

## CR.2 Aufbau

```mermaid
flowchart LR
    CPU["RISC-V-Kern"] -->|MMIO 0x02008000| ACC["sha256_accel · Registerkarte + Steuerung"]
    ACC -->|block 512 Bit · init 256 Bit · start| CORE["sha256 · Blockkern · 1 Runde/Takt"]
    CORE -->|hash 256 Bit · done| ACC
    ACC -->|Status und Ergebnis| CPU
```

Der Blockkern rechnet **einen** 512-Bit-Block in ~65 Takten. Sein Startzustand (`init`)
ist einstellbar – das erlaubt die **Midstate-Verkettung**: Für den ersten Block nimmt
man die SHA-256-Konstante (IV), für jeden weiteren den Hash des Vorblocks. So entstehen
Hashes über beliebig lange Nachrichten.

---

## CR.3 Registerkarte (Basis 0x0200_8000)

| Offset | Name | Richtung | Bedeutung |
|---|---|---|---|
| 0x00 – 0x3C | `BLOCK[0..15]` | schreiben | Nachrichtenblock M0..M15 (512 Bit, big-endian) |
| 0x40 – 0x5C | `INIT[0..7]` | schreiben | Startzustand H0..H7 (IV oder Vorblock-Hash) |
| 0x60 | `CTRL` | schreiben | Schreiben startet **eine** Blockrunde |
| 0x64 | `STATUS` | lesen | Bit0 = busy, Bit1 = done |
| 0x80 – 0x9C | `HASH[0..7]` | lesen | Ergebnis H0..H7 (256 Bit) |

---

## CR.4 So nutzt Software sie (das SSH-Muster)

Eine Blockrunde in Hardware – und der vollständige Hash über Padding + Verkettung:

```c
#define SHA 0x02008000u
#define SHA_BLK(i)  (*(volatile unsigned*)(SHA + 4u*(i)))
#define SHA_INI(i)  (*(volatile unsigned*)(SHA + 0x40u + 4u*(i)))
#define SHA_CTRL    (*(volatile unsigned*)(SHA + 0x60u))
#define SHA_STAT    (*(volatile unsigned*)(SHA + 0x64u))
#define SHA_HASH(i) (*(volatile unsigned*)(SHA + 0x80u + 4u*(i)))

void run_block(const unsigned char* b, unsigned state[8]){
    for (int i=0;i<16;i++)
        SHA_BLK(i) = (b[4*i]<<24)|(b[4*i+1]<<16)|(b[4*i+2]<<8)|b[4*i+3];
    for (int i=0;i<8;i++) SHA_INI(i) = state[i];   // Vorergebnis als Startzustand
    SHA_CTRL = 1;                                  // Runde starten
    while (SHA_STAT & 1u) { }                      // auf busy=0 warten
    for (int i=0;i<8;i++) state[i] = SHA_HASH(i);  // neues Vorergebnis
}
```

Darüber liegt `sha256_hw(msg, len, out)`: volle 64-Byte-Blöcke durchfahren, dann den
Rest mit SHA-256-Padding (0x80, Nullen, 64-Bit-Länge) als ein oder zwei Schlussblöcke.
Für HMAC-SHA-256 ruft man diesen Hash zweimal auf (innerer und äußerer Block mit
ipad/opad) – genau das, was der SSH-MAC braucht.

---

## CR.5 Verifikation

`sim_crypto.sh` fährt `test_sha.c` auf `soc_crypto_top` (Kern + Block-RAM + UART +
Kryptoeinheit) und prüft gegen bekannte **NIST-Testvektoren**:

```
SHA256("abc")     OK  ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
SHA256("")        OK  e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
SHA256(56B 2Blk)  OK  248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1
PASS 00000003/00000003
```

Der dritte Vektor (56-Byte-Nachricht) erzwingt **zwei** Blöcke und beweist damit die
Midstate-Verkettung – also genau den Weg für beliebig lange SSH-Daten.

```bash
cd linux-baukasten/04-eigener-mmu-kern
export PATH="$HOME/oss-cad-suite/bin:$PATH"
./sim_crypto.sh        # erwartet: PASS 0x3/0x3 + '$'
```

---

## CR.6 FPGA-Kosten

Synthese der Kryptoeinheit (Wrapper + Blockkern) auf dem GW2AR-18:

| Ressource | Einheit allein | Anteil am Chip |
|---|---:|---:|
| LUT4 (inkl. Mux-LUT) | ~900 | ~4 % |
| Register (DFF) | ~2 060 | ~13 % |
| DSP | 0 | 0 % |
| Block-RAM | 0 | 0 % |

Die Einheit ist **günstig**: kein DSP, kein Block-RAM, nur etwas Logik und Register
(die 512-Bit-Nachrichtenfenster und die Arbeitsvariablen des SHA-256). Sie passt bequem
zusätzlich zum Einzelkern- **oder** Dual-Core-SoC.

---

## CR.7 Ehrliche Grenze: was für „SSH voll in Hardware" noch fehlt

Diese Einheit nimmt der CPU die **Hash-Last** ab (MAC, KEX-Hash, KDF, Fingerprints) –
der spürbarste Einzelposten. Für durchgehend schnelles SSH kämen noch dazu:

- **Bulk-Chiffre in Hardware:** AES-GCM oder ChaCha20-Poly1305 verschlüsseln die
  eigentlichen Nutzdaten. Das wäre eine zweite Einheit (eigener Core).
- **Public-Key-Handshake:** Der Verbindungsaufbau rechnet Kurven-/Bignum-Mathematik
  (z. B. X25519, Ed25519). Ein Modular-Arithmetik-Beschleuniger wäre die Kür.
- **Kernel-Anbindung:** Damit Linux/OpenSSH die Einheit wirklich nutzt, braucht es einen
  kleinen Krypto-Treiber (`crypto/`-API bzw. `/dev`-Zugang), der HMAC-SHA-256 auf diese
  MMIO-Register abbildet.

Das Fundament – ein verifizierter, software-nutzbarer SHA-256-Beschleuniger – steht und
ist der richtige erste Baustein.
