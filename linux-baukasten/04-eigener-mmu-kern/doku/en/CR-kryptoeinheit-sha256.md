# CR – The Crypto Unit: SHA-256 in Hardware (for SSH)

SSH is compute-intensive: every packet is secured with a **MAC** (usually HMAC-SHA-256),
the key exchange **hashes** large amounts of data, keys are derived from hashes via a
**KDF**, and host key fingerprints are SHA-256 values. On a ~50 MHz softcore every
SHA-256 compression round costs many clock cycles in pure firmware – and a hash consists
of 64 such rounds per 64-byte block. That slows SSH down noticeably.

The solution: a **crypto unit** that computes exactly these rounds in hardware. It
wraps the already-verified SHA-256 block core (`src/cores/sha256.v`, also used in the
Bitcoin miner) as a memory-mapped peripheral `sha256_accel.v`.

> Context: This chapter extends [E6 – SSH and Security](E6-ssh-sicherheit.md) with
> the **hardware building block** that takes the hash load off the CPU.

---

## CR.1 What the unit speeds up

| SSH building block | Use of SHA-256 |
|---|---|
| **MAC per packet** | HMAC-SHA-256 secures the integrity of every data packet |
| **Key exchange** | The exchange hash (over identifiers, keys, shared secret) is a SHA-256 |
| **Key derivation (KDF)** | Session keys arise from repeated SHA-256 |
| **Host key fingerprint** | The `SHA256:…` fingerprints are exactly this hash |

Everything that hashes becomes faster. (For what the unit does **not** cover, see CR.5.)

---

## CR.2 Structure

```mermaid
flowchart LR
    CPU["RISC-V core"] -->|MMIO 0x02008000| ACC["sha256_accel · register map + control"]
    ACC -->|block 512 bit · init 256 bit · start| CORE["sha256 · block core · 1 round/clock"]
    CORE -->|hash 256 bit · done| ACC
    ACC -->|status and result| CPU
```

The block core computes **one** 512-bit block in ~65 clock cycles. Its start state (`init`)
is configurable – this enables **midstate chaining**: for the first block you take
the SHA-256 constant (IV), for each further block the hash of the previous block. This
produces hashes over arbitrarily long messages.

---

## CR.3 Register map (base 0x0200_8000)

| Offset | Name | Direction | Meaning |
|---|---|---|---|
| 0x00 – 0x3C | `BLOCK[0..15]` | write | message block M0..M15 (512 bit, big-endian) |
| 0x40 – 0x5C | `INIT[0..7]` | write | start state H0..H7 (IV or previous-block hash) |
| 0x60 | `CTRL` | write | writing starts **one** block round |
| 0x64 | `STATUS` | read | bit0 = busy, bit1 = done |
| 0x80 – 0x9C | `HASH[0..7]` | read | result H0..H7 (256 bit) |

---

## CR.4 How software uses it (the SSH pattern)

One block round in hardware – and the full hash over padding + chaining:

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

On top of this sits `sha256_hw(msg, len, out)`: run through full 64-byte blocks, then the
remainder with SHA-256 padding (0x80, zeros, 64-bit length) as one or two final blocks.
For HMAC-SHA-256 you call this hash twice (inner and outer block with
ipad/opad) – exactly what the SSH MAC needs.

---

## CR.5 Verification

`sim_crypto.sh` runs `test_sha.c` on `soc_crypto_top` (core + block RAM + UART +
crypto unit) and checks against known **NIST test vectors**:

```
SHA256("abc")     OK  ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
SHA256("")        OK  e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
SHA256(56B 2Blk)  OK  248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1
PASS 00000003/00000003
```

The third vector (56-byte message) forces **two** blocks and thereby proves the
midstate chaining – that is, exactly the path for arbitrarily long SSH data.

```bash
cd linux-baukasten/04-eigener-mmu-kern
export PATH="$HOME/oss-cad-suite/bin:$PATH"
./sim_crypto.sh        # erwartet: PASS 0x3/0x3 + '$'
```

---

## CR.6 FPGA cost

Synthesis of the crypto unit (wrapper + block core) on the GW2AR-18:

| Resource | Unit alone | Share of the chip |
|---|---:|---:|
| LUT4 (incl. mux LUT) | ~900 | ~4 % |
| Register (DFF) | ~2 060 | ~13 % |
| DSP | 0 | 0 % |
| Block RAM | 0 | 0 % |

The unit is **cheap**: no DSP, no block RAM, just a bit of logic and registers
(the 512-bit message window and the working variables of SHA-256). It fits comfortably
in addition to the single-core **or** dual-core SoC.

---

## CR.7 Honest limit: what is still missing for "SSH fully in hardware"

This unit takes the **hash load** off the CPU (MAC, KEX hash, KDF, fingerprints) –
the most noticeable single item. For consistently fast SSH, the following would still
be needed:

- **Bulk cipher in hardware:** AES-GCM or ChaCha20-Poly1305 encrypt the
  actual payload data. That would be a second unit (its own core).
- **Public-key handshake:** The connection setup computes curve / bignum math
  (e.g. X25519, Ed25519). A modular-arithmetic accelerator would be the crowning touch.
- **Kernel integration:** For Linux/OpenSSH to really use the unit, it needs a
  small crypto driver (`crypto/` API or `/dev` access) that maps HMAC-SHA-256 onto these
  MMIO registers.

The foundation – a verified, software-usable SHA-256 accelerator – is in place and
is the right first building block.
