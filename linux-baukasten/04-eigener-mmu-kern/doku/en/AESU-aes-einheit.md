# AESU – The AES-128 Crypto Unit: Algorithm, Hardware and Programming

## 1. Introduction: why AES?

In the CR/CRP chapter the project already got a hardware hash function: the
memory-mapped **SHA-256 unit**. A hash proves that data is *unchanged* (integrity) and
is the basis for HMAC and signatures. What a hash *cannot* do, however: make data
confidential. No one should be able to read along with the contents of an SSH session –
for that you need a **cipher** that turns plaintext into ciphertext and back.

This gap is filled precisely by the new, self-built and verified **AES-128 unit**. AES
(Advanced Encryption Standard, FIPS-197) is the world's standard block cipher and, in
every SSH connection, the actual *bulk cipher*: after the key exchange, all payload data
is encrypted with AES, typically in the modes **AES-CTR** or **AES-GCM**. SHA ensures
authenticity (via HMAC, see CRP), AES ensures secrecy – together they form the
cryptographic half of an SSH transport.

One peculiarity up front, honest and important: our core can **only encrypt**
(encrypt-only). That sounds like half a cipher, but it is fully sufficient for SSH. The
reason is in sections 3 and 5: the modes AES-CTR and AES-GCM use **the AES encryption
function exclusively, even when decrypting**. So we do not have to cast the decryption
direction of AES into hardware at all.

This chapter is structured so that you first *understand* AES (section 2), then follow
the hardware mapping (sections 3-4) and finally *program* the unit itself (section 5),
including worked test vectors.

---

## 2. The AES-128 algorithm

AES-128 is a **block cipher**: it processes data in fixed blocks of **128 bits (16
bytes)** with a **128-bit key** and goes through **10 rounds** in the process. Longer
messages are split into 16-byte blocks and chained with a *mode of operation* (here
CTR) – see section 5.

### 2.1 The state: a 4x4 byte matrix

Internally AES does not work on a flat 16-byte vector but on a square **4x4 byte
matrix**, the *state*. The 16 input bytes are filled in **column by column**: input byte
`i` ends up in

- row `i mod 4`
- column `i div 4`

Byte 0 therefore goes to row 0 / column 0, byte 1 to row 1 / column 0, byte 4 to
row 0 / column 1, and so on. The column structure is no accident: two of the four
transformations (ShiftRows, MixColumns) are tailored precisely to it and mix bytes in a
targeted way across rows and columns.

### 2.2 The four transformations

Each round is composed of four elementary transformations. Each one by itself is simple
and reversible; only their repeated chaining produces the desired "avalanche effect" (a
changed input bit affects all output bits after a few rounds).

| Transformation | Acts on | What it does | Purpose |
|---|---|---|---|
| **SubBytes** | each byte individually | Replaces each byte with the value from a fixed table, the **S-box** (nonlinear substitution) | Nonlinearity (confusion) |
| **ShiftRows** | the rows | Row `r` is cyclically rotated `r` positions to the left (row 0 stays, row 1 by 1, row 2 by 2, row 3 by 3) | Distribution across columns (diffusion) |
| **MixColumns** | the columns | Each column is multiplied as a polynomial over GF(2^8) by a fixed polynomial (reduction polynomial `0x11b`); **omitted in the final round** | Mixing within the column (diffusion) |
| **AddRoundKey** | the whole state | Bitwise XOR of the state with the current round key | Introduction of the key |

A few clarifications:

- **SubBytes** is the only nonlinear operation. The S-box is a fixed 256-byte table
  (derived from the multiplicative inverse in GF(2^8) plus an affine mapping). In
  hardware it is either a ROM or – as with us – pure logic.
- **ShiftRows** only shifts, it does not compute. It ensures that the four bytes of a
  column after MixColumns come from four *different* original columns.
- **MixColumns** is the mathematically most demanding step: multiplication in the finite
  field GF(2^8) modulo the irreducible polynomial `x^8 + x^4 + x^3 + x + 1`, whose bit
  pattern is `0x11b`. In practice this comes down to shifts and conditional XORs with
  `0x1b`.
- **AddRoundKey** is only XOR – and yet the only step that introduces the key at all.

### 2.3 The round sequence

With these building blocks a complete AES-128 run looks like this:

1. **Initial round:** `AddRoundKey(rk0)` – the plaintext block is XORed with the first
   round key (the original key).
2. **9 main rounds**, each in this order:
   `SubBytes` → `ShiftRows` → `MixColumns` → `AddRoundKey(rk1 .. rk9)`.
3. **Final round (round 10):**
   `SubBytes` → `ShiftRows` → `AddRoundKey(rk10)` – **without MixColumns**.

Omitting MixColumns in the last round is not a cosmetic flaw but makes the (not needed
here) decryption symmetrically constructible.

### 2.4 Key expansion

The 11 required round keys (`rk0` through `rk10`, each 128 bits) do not arise out of
nowhere but are **expanded** from the single 128-bit user key (*key schedule*). The first
round key `rk0` is the original key itself; each further one is derived from the previous.
The auxiliary steps used in the process:

- **RotWord** – cyclic byte rotation of a 32-bit word,
- **SubWord** – application of the S-box to the four bytes of a word,
- **Rcon** – XOR with a round-dependent constant.

Because the same S-box is needed again here, the key expansion also consumes hardware
resources (see section 7).

---

## 3. Hardware mapping: the iterative core `aes128.v`

The actual computation core is in `src/cores/aes128.v`. It is designed **iteratively**:
instead of casting all 10 rounds side by side into logic as a long pipeline (very fast
but huge), the same round logic is reused clock by clock. This saves a lot of area and
is amply sufficient for SSH data rates.

### 3.1 Timing: ~21 clocks per block

The core encrypts **one** 128-bit block in roughly **21 clocks**:

- **10 clocks** for the key expansion (the 11 round keys are written into a round-key
  register),
- **10 clocks** for the 10 encryption rounds,
- plus a few clocks of takeover/control overhead.

After the start, the unit reports via the STATUS register when it is finished
(section 4). At ~53 MHz (see section 7) this gives roughly 2.5 MByte/s per core – more
than enough for a terminal SSH session.

### 3.2 Byte and column ordering (FIPS-197)

The core strictly follows the byte ordering of FIPS-197. The 128-bit block is arranged
such that:

- `block[127:120]` = input byte **0** (the first byte of the block),
- `block[119:112]` = input byte 1, and so on up to
- `block[7:0]` = input byte 15.

The same applies to the key and output. This convention is decisive for programming: the
driver must pack the bytes **big-endian** into the 32-bit registers (see `be32()` in
section 5), otherwise nonsense comes out.

### 3.3 Encrypt-only – and why that is enough for SSH

The core can **encrypt only**. An AES decryption function (inverse S-box, inverse
MixColumns, reversed round order) is **not** implemented. For the naive ECB or CBC mode
this would be a real limitation – there decrypting actually needs the inverse AES
function.

The modes relevant to SSH, however, work differently. **AES-CTR** (and likewise the
encryption part of **AES-GCM**) works on the **keystream principle**:

```
Keystream_Block = AES_verschluesseln(Counter)
Chiffrat        = Klartext XOR Keystream_Block
Klartext        = Chiffrat XOR Keystream_Block
```

Encryption and decryption are **the same** operation here: in both directions the
*counter* is turned into a keystream with the AES **encryption** function, and this is
combined with the data via XOR. Because XOR is its own inverse, the direction is reversed
solely by the data, never by AES. That is why **encrypt-only** is fully sufficient – this
is the actual trick that keeps our core so small.

---

## 4. MMIO register map `aes_accel.v`

So that software can drive the core, a memory-mapped wrapper `aes_accel.v` sits around
`aes128.v`. It lives at base address **`0x0200_9000`** and consists of 32-bit words in
**big-endian** arrangement (matching the FIPS-197 byte ordering).

| Offset | Register | Access | Meaning |
|---|---|---|---|
| `0x00 .. 0x0C` | KEY[0..3] | write | 128-bit key, where `KEY0 = key[127:96]` (first key word first) |
| `0x10 .. 0x1C` | BLOCK[0..3] | write | 128-bit input block (plaintext or counter) |
| `0x20` | CTRL | write | start of a block encryption |
| `0x24` | STATUS | read | bit0 = busy, bit1 = done |
| `0x30 .. 0x3C` | OUT[0..3] | read | 128-bit result (ciphertext or keystream) |

The typical sequence from the software's point of view: write key, write block, trigger
CTRL, poll for `busy = 0`, read the result from OUT. That is exactly what the function
`aes_ecb()` in the next section encapsulates.

---

## 5. Programming

### 5.1 Register macros and helper functions

First the address arithmetic as macros plus two small byte helpers. `be32()` assembles
four bytes **big-endian** into a 32-bit word, `wr32()` splits it back apart – this is
exactly the byte ordering from section 3.2.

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

The `volatile` is important: the registers are hardware, not normal memory. Without
`volatile` the compiler would, for example, optimize away the polling or reorder write
accesses.

### 5.2 The ECB primitive `aes_ecb()`

This function encrypts **exactly one** 128-bit block – the bare AES block encryption (in
crypto jargon the ECB "primitive", which we use only as a building block for CTR, never
directly for payload).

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

Line by line:

1. **Load key:** the 16 key bytes are written big-endian in four words into
   `KEY[0..3]`. `be32(key+0)` fills `KEY0 = key[127:96]`, exactly as the register map
   requires.
2. **Load block:** the same procedure for the input block into `BLOCK[0..3]`.
3. **Start:** a write access `AES_CTRL = 1` triggers the encryption. Now the core
   computes its ~21 clocks (key expansion + 10 rounds).
4. **Polling:** `while (AES_STAT & 1u){}` waits until **bit0 (busy)** is 0 again.
   Alternatively one could wait for **bit1 (done)**; busy polling is the simplest and
   safe variant here.
5. **Fetch result:** the four result words from `OUT[0..3]` are written back byte by byte
   big-endian into the output buffer with `wr32()`.

### 5.3 The CTR mode `ctr_crypt()`

For real payload we **never** use ECB directly (the same plaintext block would yield the
same ciphertext – a classic mistake). Instead the **counter mode (CTR)**. Here we
continuously encrypt an incremented **counter** and XOR the resulting keystream onto the
data:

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

What happens here:

- **`aes_ecb(key, ctr, ks)`** encrypts the current counter into the keystream block `ks`
  – this is the *only* place where AES computes.
- **`out = in ^ ks`** combines 16 bytes of keystream via XOR with 16 bytes of data.
- **Counter++**: the 128-bit counter is treated as a **big-endian** number and
  incremented by 1. The loop `for (i=15;i>=0;i--)` counts up from the least significant
  byte (index 15) and breaks at the first byte that does *not* overflow (`++ctr[i]`
  yields != 0) – this is clean carry handling over 16 bytes.

**Why decrypting = encrypting?** If you call `ctr_crypt()` with the same key and the same
start counter once on plaintext and once on the result, you get the plaintext back again.
Because in both runs exactly the same keystream is produced, and `(K ^ ks) ^ ks = K`.
That is why there is no separate decryption function in the code – and that is why the
encrypt-only core is enough.

### 5.4 Worked examples

**ECB against FIPS-197, Appendix B.** The classic textbook vector:

| Quantity | Value (hex) |
|---|---|
| Key | `000102030405060708090a0b0c0d0e0f` |
| Plaintext | `00112233445566778899aabbccddeeff` |
| expected ciphertext | `69c4e0d86a7b0430d8cdb78070b4c55a` |

A single `aes_ecb(key, in, out)` call with these values delivers exactly the stated
ciphertext. This proves the core's pure block encryption.

**CTR against NIST SP800-38A, F.5.1 (first block).** This is what the first step of
`ctr_crypt()` looks like when run against the official CTR test vector:

| Quantity | Value (hex) |
|---|---|
| Key | `2b7e151628aed2a6abf7158809cf4f3c` |
| Init counter | `f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff` |
| Plaintext (block 1) | `6bc1bee22e409f96e93d7e117393172a` |
| expected ciphertext (block 1) | `874d6191b620e3261bef6864990db6ce` |

Here `aes_ecb()` first encrypts the init counter into the keystream, which then meets the
plaintext via XOR – result as above. Afterward the counter loop increments the value for
the next block.

---

## 6. Verification (PASS 3/3)

The unit was tested with the harness `sim_aes.sh` / `test_aes.c` / `tb_aes.v`. All three
checks pass – **PASS 3/3**:

| # | Check | Reference | Result |
|---|---|---|---|
| 1 | ECB single block | FIPS-197 Appendix B (key `000102..0f`, plaintext `001122..ff` → `69c4e0..55a`) | PASS |
| 2 | CTR block 1 | NIST SP800-38A F.5.1 (key `2b7e..3c`, counter `f0f1..ff`, plaintext `6bc1..2a` → `874d..ce`) | PASS |
| 3 | CTR round-trip over 4 blocks (64 bytes) | encrypt then decrypt == original | PASS |

Check 1 confirms the core mathematics against the textbook standard, check 2 the CTR mode
against the official NIST vector, and check 3 closes the loop: a 64-byte message is
encrypted and the ciphertext is sent through `ctr_crypt()` again with the same key and
start counter – out comes bit-exactly the original. This also practically demonstrates
the keystream principle (decrypting = encrypting).

---

## 7. Resources (synthesis / PnR, GW2AR-18)

The AES unit is strikingly **LUT-heavy**:

| Resource | AES unit | Crypto SoC total (core + SHA-256 + AES-128) |
|---|---|---|
| LUT4 | ~7000 | 14345 / 20736 (69 %) |
| DFF | – | 4777 (30 %) |
| DSP | 0 | 0 |
| BSRAM | 0 | 16 / 46 |
| Fmax | – | ~53 MHz |

**Why so many LUTs?** The iterative core computes a whole round combinationally per
clock – and the most expensive ingredient of a round is the **S-box**. In each round
**16 S-box instances** must work in parallel (SubBytes over all 16 state bytes), and in
addition the key expansion needs **4 more** (SubWord). Built as pure logic (instead of a
ROM), each S-box costs plenty of LUT4 – hence the ~7000 LUT4 for the one unit. In return
it consumes **0 DSP** (AES computes in GF(2^8), not with multipliers) and **0 BSRAM**
(the S-box lives in logic, not in block RAM). Despite the size, the complete crypto SoC
fits comfortably onto the FPGA at 69 % LUT utilization.

---

## 8. Honest limits and outlook

The unit is deliberately kept lean. What it **cannot** (yet) do:

- **Only AES-128.** AES-192 and AES-256 need 12 and 14 rounds respectively *and* a
  different key expansion (longer key, additional SubWord steps). Neither is provided for
  in this core.
- **No GCM authentication tag.** For AES-GCM the GHASH function (multiplication in
  GF(2^128)), which generates the authentication tag, is missing. The core delivers only
  the encryption part (CTR-like keystream); the integrity protection of GCM would have to
  be added or solved separately via HMAC (see CRP) or Poly1305.
- **Encrypt-only.** There is no AES decryption (no ECB/CBC decryption). For CTR and GCM
  this is – as shown in section 3.3 – no shortcoming, because these modes use only the
  encryption function when decrypting anyway.
- **Not yet a complete SSH cipher.** For a real SSH transport, AES always still needs an
  integrity/authentication mechanism: either HMAC (based on the SHA-256 unit from chapter
  CRP) or, with modern suites, Poly1305 or the built-in GCM tag. AES provides the
  confidentiality; the authenticity comes from the hash.

The next build-out stages are therefore: GHASH for complete AES-GCM, an inverse direction
for CBC compatibility, or a ROM-based S-box to reduce the LUT load. For the current
purpose – AES-CTR as the SSH bulk cipher, flanked by SHA-256/HMAC – the unit is,
however, complete and verified ready for use.
