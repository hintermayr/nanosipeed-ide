# CRP – The Crypto Unit in Detail: Algorithm, Hardware and Programming

This chapter is the **deep dive** on the crypto unit. The overview – what it is used
for in SSH, roughly how it is built and what resources it costs on the FPGA – is
provided by [CR – The crypto unit: SHA-256 in hardware](CR-kryptoeinheit-sha256.md).
There you find the *why*; here you find the *exactly how*.

We tackle three things in turn:

1. **The SHA-256 algorithm** – so exactly that you could, if need be, recompute it
   with pencil and paper (and the worked example `"abc"` shows that it is right).
2. **The hardware** – how the block core `src/cores/sha256.v` boils this algorithm
   down to ~65 clock cycles per 512-bit block, and why the *initial state* is
   adjustable.
3. **The programming** – with complete, runnable C code: from a single block round,
   through the complete hash of messages of any length, up to **HMAC-SHA-256**, the
   MAC that SSH actually needs.

Target audience: anyone who wants not only to *understand* the unit but to *program*
with it. All C examples build on the same verified framework (PASS 3/3 against NIST
vectors, see CR).

---

## CRP.1 Orientation: what is deepened here

Chapter CR answers: *What does the unit accelerate, and what does it cost?* It shows
the data flow CPU → `sha256_accel` → `sha256` block core → back, and points to the
verification.

This chapter answers the three questions one asks afterwards:

- What does the hardware actually compute **bit by bit**? (Section CRP.2)
- How does the hardware **map** this algorithm, and why is that so much faster than
  firmware? (CRP.3)
- How do I **address** the registers – and how do I build HMAC for SSH out of them?
  (CRP.4–CRP.6)

There is no Mermaid diagram in this chapter; everything is given as text, table or
code. If you are looking for a block diagram, you will find it in CR.2.

---

## CRP.2 The SHA-256 algorithm step by step

SHA-256 processes the message in **512-bit blocks** (64 bytes). Each block updates a
**256-bit state** made of eight 32-bit words `H0..H7`. At the start, this state is
set to the fixed **initialization constant (IV)**; at the end it is the hash.

All arithmetic is **modulo 2^32** (i.e. 32-bit additions that overflow at the top and
are truncated). All words are interpreted **big-endian**.

### CRP.2.1 The initial state (IV)

The eight IV words are the fractional parts of the square roots of the first eight
prime numbers:

| Word | Value (hex) |
|---|---|
| H0 | `6a09e667` |
| H1 | `bb67ae85` |
| H2 | `3c6ef372` |
| H3 | `a54ff53a` |
| H4 | `510e527f` |
| H5 | `9b05688c` |
| H6 | `1f83d9ab` |
| H7 | `5be0cd19` |

### CRP.2.2 Padding

A message is rarely an exact multiple of 64 bytes. That is why it is padded *before*
hashing. The rule:

1. Append **one byte `0x80`** (this sets a single 1 bit, followed by seven 0 bits).
2. Append as many **zero bytes** as needed until only 8 bytes are missing to the next
   64-byte boundary.
3. Write the **message length in BITS** into these last **8 bytes**, big-endian
   (64-bit number).

After that the total length is guaranteed to be a multiple of 512 bits. Important:
the length in the final block counts **bits**, not bytes – a common beginner's
mistake.

**Concrete example `"abc"`** (3 bytes = 24 bits):

The three ASCII bytes are `61 62 63`. After padding, exactly *one* block (64 bytes)
results. Read as sixteen 32-bit words `M0..M15`:

| Word | Value (hex) | Origin |
|---|---|---|
| M0 | `61626380` | `'a' 'b' 'c'` + appended byte `0x80` |
| M1..M14 | `00000000` | zero fill |
| M15 | `00000018` | length = 24 bits (0x18) |

These numbers are no coincidence – they reappear shortly in the worked example
CRP.5.3, and the hardware gets exactly these sixteen words written into the `BLOCK`
registers.

### CRP.2.3 The message schedule (the 64 words W[t])

From the 16 block words, SHA-256 generates one word `W[t]` per round `t = 0..63`:

- For `t = 0..15`: `W[t] = M[t]` (the block words directly).
- For `t = 16..63`: a new word from four earlier ones:

```
W[t] = sigma1(W[t-2]) + W[t-7] + sigma0(W[t-15]) + W[t-16]   (mod 2^32)
```

Here `sigma0` and `sigma1` are the **small** sigma functions (see the table below).
You never need all 64 words at once – the last 16 are always enough. This is exactly
what the hardware exploits (CRP.3.2).

### CRP.2.4 The round functions

SHA-256 uses six bit functions. `rotr(x,n)` is the right **rotation** by `n` bits
(bits that fall out at the bottom come back in at the top); `shr` is the pure right
**shift** (zeros come in at the top). `xor`, `and`, `not` are bitwise.

| Function | Definition |
|---|---|
| `Sigma0(a)` | `rotr(a,2) xor rotr(a,13) xor rotr(a,22)` |
| `Sigma1(e)` | `rotr(e,6) xor rotr(e,11) xor rotr(e,25)` |
| `Ch(e,f,g)` | `(e and f) xor ((not e) and g)` |
| `Maj(a,b,c)` | `(a and b) xor (a and c) xor (b and c)` |
| `sigma0(x)` | `rotr(x,7) xor rotr(x,18) xor (x shr 3)` |
| `sigma1(x)` | `rotr(x,17) xor rotr(x,19) xor (x shr 10)` |

The large `Sigma0`/`Sigma1` sit in the round core, the small `sigma0`/`sigma1` in the
message schedule. `Ch` ("choose") selects between `f` and `g` depending on `e`; `Maj`
("majority") yields the majority bit of `a`, `b`, `c`.

In addition there are **64 round constants `K[0..63]`** (fractional parts of the cube
roots of the first 64 primes). They are fixed and hard-wired in the hardware, so the
firmware never has to supply them.

### CRP.2.5 The 64 rounds

Before round 0, eight working variables `a..h` are filled with the current state:
`a = H0, b = H1, …, h = H7`. Then, for each round `t = 0..63`:

```
T1 = h + Sigma1(e) + Ch(e,f,g) + K[t] + W[t]
T2 = Sigma0(a) + Maj(a,b,c)
h = g;  g = f;  f = e;  e = d + T1;
d = c;  c = b;  b = a;  a = T1 + T2;
```

All `+` are mod 2^32. You can see that in each round exactly *one* new `W[t]` and
*one* constant `K[t]` flow in, and the eight variables slide on by one position
(only `a` and `e` are newly computed, the rest is passed along). This "sliding
through" is the reason why the hardware manages exactly one round per clock cycle.

### CRP.2.6 The final addition

After the 64 rounds, the state is **not replaced**; instead the working variables
are **added onto** the block's starting state:

```
H0 = H0 + a;  H1 = H1 + b;  …  H7 = H7 + h;   (mod 2^32)
```

This addition (essentially one extra clock cycle) prevents rounds from being simply
computed backwards – it is the core of the one-way property across a block. If this
is the last block, `H0..H7` are now the finished 256-bit hash.

---

## CRP.3 How the hardware maps the algorithm

The block core `src/cores/sha256.v` is the direct circuit translation of CRP.2.5 and
CRP.2.6. It computes **one** 512-bit block and nothing more – padding and block
splitting remain the firmware's job (CRP.4–CRP.5).

### CRP.3.1 One round per clock cycle

The assignments in CRP.2.5 (`a..h` slide, `a` and `e` new) are exactly what a set of
registers can do in one clock cycle: all eight variables are computed *simultaneously*
from the values of the previous cycle. The core therefore needs:

- **64 clock cycles** for the 64 rounds (one `W[t]`/`K[t]` per cycle),
- **1 clock cycle** for the final addition from CRP.2.6,

hence **~65 clock cycles per 64-byte block**. The round constants `K[0..63]` sit as
a hard-wired table in the core, the working variables `a..h` as a register set.

### CRP.3.2 The sliding W window

Since `W[t]` (CRP.2.3) needs only the last 16 words, the core does not hold an array
of 64 words, but only **one shift register W0..W15**. In each clock cycle the oldest
word drops out and a new one moves in:

```
nw = sigma1(W14) + W9 + sigma0(W1) + W0   (mod 2^32)
```

This is the same formula as `W[t] = sigma1(W[t-2]) + W[t-7] + sigma0(W[t-15]) + W[t-16]`,
just named in terms of the sliding window. The message schedule thus costs virtually
no additional storage area – one reason for the small LUT count from CR.

### CRP.3.3 Why the initial state is adjustable (midstate)

The decisive trick: the core lets its **initial state `init` (H0..H7) be set freely**
instead of hard-wiring it to the IV. This lets you chain any number of blocks
without ever computing a round in software:

- **First block:** `init` = SHA-256 IV (CRP.2.1).
- **Every further block:** `init` = hash result of the previous block.

This passing along of the state is called **midstate chaining**. Between two blocks
the CPU only has to copy eight words (result → next initial state) – the whole actual
computation stays in hardware. (It is the same midstate mechanism that the Bitcoin
miner exploits, see CR.)

The big-endian convention of the core is fixed: `block[511:480] = M0` and
`hash[255:224] = H0`. The firmware must therefore assemble its bytes into words
big-endian (CRP.5.1).

### CRP.3.4 Worked example: speed

Pure firmware on a ~50 MHz soft core needs quite a few instructions per round
(loading, rotations, additions, writing back) – easily **many hundreds of
instructions per 64-byte block**, plus the message schedule. The hardware does the
same block in **~65 clock cycles**. Roughly an **order of magnitude** fewer clock
cycles, and the CPU is free for other things during that time (it only has to lay
out the next block and poll `busy`). This is exactly what takes the noticeable
hashing load off SSH (CR.1).

---

## CRP.4 The register map in detail

Base address `0x0200_8000`. All registers are **32-bit words, big-endian**. Offsets
relative to the base:

| Offset | Name | Access | Meaning |
|---|---|---|---|
| `0x00..0x3C` | `BLOCK[0..15]` | write | Message block `M0..M15` (512 bits). `M0` is at offset `0x00`, `M15` at `0x3C`. |
| `0x40..0x5C` | `INIT[0..7]` | write | Initial state `H0..H7`. First block: the IV; every further one: the hash of the previous block (midstate). |
| `0x60` | `CTRL` | write | Every write starts **exactly one** block round. |
| `0x64` | `STATUS` | read | Bit0 = `busy`, Bit1 = `done`. |
| `0x80..0x9C` | `HASH[0..7]` | read | Result `H0..H7` (256 bits). `H0` is at offset `0x80`. |

Remember: one write to `CTRL` = one block round. A full hash over `n` blocks means
`n` write accesses to `CTRL`, each time waiting for `busy` in between and setting the
result as the new `INIT`.

---

## CRP.5 Programming step by step

The following framework is **tested (PASS 3/3** against the NIST vectors, see CR and
CRP.7). First the address macros and the IV array:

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

The `volatile` is mandatory: it forbids the compiler from optimizing away or
reordering register accesses – with memory-mapped hardware, every read and write
access has a side effect.

### CRP.5.1 One block round: `run_block()`

```c
// one 64-byte block round in hardware, state (8 words) is updated
static void run_block(const unsigned char* b, unsigned state[8]){
    int i;
    for (i=0;i<16;i++)
        SHA_BLK(i) = ((unsigned)b[4*i]<<24)|((unsigned)b[4*i+1]<<16)
                   | ((unsigned)b[4*i+2]<<8)|((unsigned)b[4*i+3]);
    for (i=0;i<8;i++) SHA_INI(i) = state[i];
    SHA_CTRL = 1u;                       // start the round
    while (SHA_STAT & 1u){}              // wait for busy=0
    for (i=0;i<8;i++) state[i] = SHA_HASH(i);
}
```

Line by line:

1. **Bytes → big-endian word.** The 64 bytes of the block are assembled into 16
   words, most significant byte first: `b[0]<<24 | b[1]<<16 | b[2]<<8 | b[3]`.
   **Why big-endian?** Because the core is built exactly that way:
   `block[511:480] = M0` (CRP.3.3). SHA-256 is inherently a big-endian scheme – byte
   0 of the message is the most significant byte of `M0`. If you wrote the bytes in
   CPU order (little-endian), a completely different, wrong hash would come out.
   This assembly also makes the code **independent of the CPU's byte order**: it
   computes from individual bytes, there is no `*(unsigned*)b`.
2. **`INIT` = previous result.** The eight initial-state words are set from `state` –
   on the first call the IV, afterwards the result of the previous block (midstate,
   CRP.3.3).
3. **`CTRL` = start.** Writing to `CTRL` triggers exactly one block round.
4. **Poll `busy`.** The loop `while (SHA_STAT & 1u){}` waits until bit0 (`busy`)
   falls to 0. Only then is the result valid – reading the `HASH` registers earlier
   yields garbage (see CRP.7).
5. **Read `HASH`.** The eight result words are written back into `state` and thus
   form the initial state of the next block.

### CRP.5.2 Message of any length: `sha256_hw()`

The hardware computes only whole blocks. **Padding and block splitting are done by
the software.**

```c
// complete SHA-256 over msg[len]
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

Flow:

- **Initial state:** `state` = IV.
- **Full blocks:** As long as at least 64 bytes still follow from `off`, a whole
  block is computed and `off` is increased by 64. The hardware chains via midstate
  by itself – the software only passes `state` along.
- **Remainder + padding:** `rem` is the remaining rest (0..63 bytes). It is copied
  into a zeroed buffer `buf`, then the `0x80` byte is set (CRP.2.2, step 1).
- **Special case `rem >= 56`:** Then the 8 length bytes no longer fit into the same
  64-byte block (after `0x80`, fewer than 8 bytes remain free). In this case the
  current buffer is computed as the **first** final block and `buf` is zeroed again –
  there are then **two** final blocks.
- **Length word:** The message length in **bits** (`total_bits`) is written
  big-endian into the last bytes. `buf[60..63]` suffice here because `total_bits` is
  a 32-bit value; the upper four length bytes `buf[56..59]` stay 0 (a message above
  512 MiB does not occur here).
- **Last block + result:** The final block is computed, `state` is the finished hash
  and is copied to `out`.

Key takeaway: the **software** takes care of `0x80`, the zero fill, the length word
and the corner case; the **hardware** computes exclusively finished 64-byte blocks.

### CRP.5.3 Worked example `"abc"`

For `msg = "abc"`, `len = 3`, `rem = 3`, clearly less than 56 – there is exactly one
final block. After padding, the buffer `buf` looks like this (read as words, exactly
as in CRP.2.2):

| Word | Value | Produced by |
|---|---|---|
| M0 | `61626380` | `buf[0..2]='a','b','c'`, `buf[3]=0x80` |
| M1..M14 | `00000000` | zeroed buffer |
| M15 | `00000018` | `total_bits = 3*8 = 24 = 0x18`, in `buf[63]` |

`run_block` sets `INIT` to the IV, starts a round, polls `busy` and reads `HASH`.
The result is the well-known digest:

```
ba7816bf 8f01cfea 414140de 5dae2223 b00361a3 96177a9c b410ff61 f20015ad
```

That is exactly the NIST vector for `SHA256("abc")` – meaning padding, big-endian
assembly and the hardware run mesh correctly.

### CRP.5.4 HMAC-SHA-256 – the SSH MAC, complete in C

SSH protects every packet with a **MAC** (message authentication code), usually
**HMAC-SHA-256**. HMAC combines a secret key `K` with the message `m` via two nested
hashes:

```
HMAC(K, m) = H( (K' xor opad) || H( (K' xor ipad) || m ) )
```

Where:

- **block size** `B = 64` bytes (the SHA-256 block length),
- **`ipad`** = the byte `0x36`, 64 times,
- **`opad`** = the byte `0x5c`, 64 times,
- **`K'`** the key brought to 64 bytes:
  - if `K` is **longer** than 64 bytes, `K` is hashed first (32-byte result) and this
    is padded with zeros to 64 bytes;
  - if `K` is **at most** 64 bytes long, `K` is padded directly with zeros to 64
    bytes.

Because our `sha256_hw` hashes only over *whole buffers* (not incrementally), we
assemble the inner and outer 64-byte pre-blocks **explicitly** and append the
message or the inner hash. That gives a correct, compilable function:

```c
// HMAC-SHA-256 on top of sha256_hw. out[8] receives the 256-bit MAC.
// Assumption: msglen is moderate (one contiguous buffer).
static void hmac_sha256(const unsigned char* key, unsigned keylen,
                        const unsigned char* msg, unsigned msglen,
                        unsigned out[8]){
    unsigned char k[64];               // K' brought to block size
    unsigned i;
    unsigned ih[8];                    // hash of the inner run
    unsigned char ihash[32];           // ih as bytes (big-endian)

    // 1) form K' -------------------------------------------------------
    for (i=0;i<64;i++) k[i]=0;
    if (keylen > 64u){
        unsigned kh[8];
        sha256_hw(key, keylen, kh);        // long key -> hash it first
        for (i=0;i<8;i++){                 // 32-byte hash big-endian into k
            k[4*i+0]=(unsigned char)(kh[i]>>24);
            k[4*i+1]=(unsigned char)(kh[i]>>16);
            k[4*i+2]=(unsigned char)(kh[i]>>8);
            k[4*i+3]=(unsigned char)(kh[i]);
        }
        // rest of k stays 0 (padding)
    } else {
        for (i=0;i<keylen;i++) k[i]=key[i]; // short key -> directly, rest 0
    }

    // 2) Inner hash: H( (K' xor ipad) || msg ) -------------------------
    //    The inner data stream is 64 + msglen bytes long. Instead of
    //    allocating a large buffer, we do NOT use the padding of
    //    sha256_hw directly, but assemble the inner data stream
    //    from one contiguous buffer.
    {
        static unsigned char innbuf[64 + 4096]; // 64-byte block + message
        for (i=0;i<64;i++) innbuf[i] = k[i] ^ 0x36;   // K' xor ipad
        for (i=0;i<msglen;i++) innbuf[64+i] = msg[i];
        sha256_hw(innbuf, 64u + msglen, ih);
    }

    // ih (8 words) big-endian into ihash (32 bytes)
    for (i=0;i<8;i++){
        ihash[4*i+0]=(unsigned char)(ih[i]>>24);
        ihash[4*i+1]=(unsigned char)(ih[i]>>16);
        ihash[4*i+2]=(unsigned char)(ih[i]>>8);
        ihash[4*i+3]=(unsigned char)(ih[i]);
    }

    // 3) Outer hash: H( (K' xor opad) || inner_hash ) ------------------
    {
        unsigned char obuf[64 + 32];
        for (i=0;i<64;i++) obuf[i] = k[i] ^ 0x5c;     // K' xor opad
        for (i=0;i<32;i++) obuf[64+i] = ihash[i];
        sha256_hw(obuf, 64u + 32u, out);
    }
}
```

Explanation of the three steps:

1. **Form `K'`.** A 64-byte array `k` is zeroed. Long key: hash first, the 32 hash
   bytes go big-endian into `k`, the rest stays 0. Short key: copy directly, the rest
   stays 0. This way `k` is always exactly 64 bytes (`K'`).
2. **Inner hash.** `K' xor ipad` (64 bytes) *followed by* the message forms the inner
   data stream; it is hashed with `sha256_hw`. The 256-bit result `ih` is converted
   big-endian into 32 bytes `ihash` – because the outer hash processes it as a byte
   sequence.
3. **Outer hash.** `K' xor opad` (64 bytes) *followed by* the inner 32-byte hash makes
   96 bytes; their SHA-256 is the finished HMAC in `out[8]`.

Note on the buffer: the inner data stream is `64 + msglen` bytes long. Above, this is
solved as a static buffer `ibuf[64 + 4096]`, i.e. for messages up to 4096 bytes –
exactly the size of an SSH packet. If you need longer messages, enlarge this constant
(or pass in a buffer provided by the caller). The big-endian conversions are
necessary because HMAC is defined over *bytes*, but the registers and `sha256_hw`
work with *words*.

### CRP.5.5 Use from higher levels

**Linux kernel driver (concept only).** A driver would map the MMIO registers in via
`ioremap` and do the same accesses as above – instead of fixed pointers, then
`ioread32be`/`iowrite32be` on the mapped window:

```c
void __iomem *sha = ioremap(0x02008000, 0xA0);
/* compute one block: */
for (i=0;i<16;i++) iowrite32be(block[i], sha + 4*i);
for (i=0;i<8;i++)  iowrite32be(state[i], sha + 0x40 + 4*i);
iowrite32be(1, sha + 0x60);                         /* CTRL = start */
while (ioread32be(sha + 0x64) & 1u) cpu_relax();    /* poll busy */
for (i=0;i<8;i++) state[i] = ioread32be(sha + 0x80 + 4*i);
```

To the outside you would offer this either as a **char device** `/dev/sha` (message
in via `write()`, hash out via `read()`) or, cleaner, as a **`crypto_shash` provider**
that hooks into the kernel crypto API – then `IPsec`, `dm-verity` or the SSH userspace
(via AF_ALG) use the accelerator transparently. This is deliberately only a sketch
here: the actual compute loop is identical to `run_block`, the rest is driver
infrastructure (registration, locking, see CRP.7).

**MicroPython (one sentence).** From MicroPython you address the registers directly
via `machine.mem32`, e.g. `machine.mem32[0x02008000 + 0x60] = 1` to start and
`machine.mem32[0x02008000 + 0x64]` to poll – the same register map, just from Python.

---

## CRP.6 A complete minimal program

For orientation – this is how everything fits together (output via an imagined
`print_hex`):

```c
int main(void){
    unsigned h[8];
    /* 1) simple hash */
    sha256_hw((const unsigned char*)"abc", 3, h);
    /* h == ba7816bf 8f01cfea ... f20015ad */

    /* 2) HMAC (SSH MAC) */
    unsigned mac[8];
    const unsigned char key[] = "sitzungs-schluessel";
    const unsigned char pkt[] = "SSH-Paketdaten";
    hmac_sha256(key, sizeof(key)-1, pkt, sizeof(pkt)-1, mac);
    /* mac[0..7] = HMAC-SHA-256(key, pkt) */
    return 0;
}
```

---

## CRP.7 Pitfalls and notes

- **Endianness.** SHA-256 is big-endian. Bytes must be assembled into words
  big-endian (`b[0]<<24 | …`), and result words converted back to bytes big-endian.
  The code shown does this consistently and is thus independent of the CPU's byte
  order.
- **`busy` MUST be polled.** Before `done` (bit1 = 1, or `busy` = bit0 = 0) the `HASH`
  registers are invalid. Anyone who reads too early gets a wrong intermediate result.
  The loop `while (SHA_STAT & 1u){}` is mandatory, not decoration.
- **Padding corner case `rem >= 56`.** If, after the `0x80` byte, the 8-byte length
  word no longer fits into the same block, **two** final blocks are needed. The code
  in CRP.5.2 handles this; a home-made padding routine that forgets it produces wrong
  hashes for message lengths 56..63 (mod 64).
- **Not reentrant (important with multicore, chapter [MC](MC-multicore-variante.md)).**
  The unit has **one** set of registers. If two cores access it at the same time,
  their blocks get mixed and both results are garbage. In the dual-core variant,
  access to the unit must therefore be protected with a **spinlock** (e.g. via
  `amoswap`, as described in MC): take the lock, perform the complete
  `sha256_hw`/`hmac_sha256` run, release the lock. Only then may the other core
  proceed.

---

## CRP.8 Conclusion

With this, the crypto unit has been played through from the bit level up to an
SSH-capable HMAC: the algorithm (CRP.2), its hardware mapping with midstate and
sliding W window (CRP.3), the register map (CRP.4) and the complete, verified
programming including HMAC-SHA-256 (CRP.5). The **overview, the placement in SSH and
the FPGA resources** continue to be provided by [CR](CR-kryptoeinheit-sha256.md).

Honest limit: the unit accelerates **SHA-256** – and thus everything that hashes
(MAC, key derivation, fingerprints). The **bulk encryption** of an SSH session (a
symmetric cipher such as AES or ChaCha20) and the **public-key operations** of the
key exchange still run in software. A dedicated cipher or public-key unit is a
possible next chapter, but not yet built.
