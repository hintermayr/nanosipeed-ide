# UE3 – Exercises, Tasks and Solutions (Volume 3)

This exercise chapter condenses the material of **Volume 3 – "I Build the Interfaces
for My Processor and Linux"** into worked problems. It is meant for
*self-testing*: read only the **Task** block, take paper (or the editor), and only
then unfold the **Solution** below it. Each solution shows the **calculation, the
reasoning or the code** – not just the result.

The tasks are grouped by topic and, within each group, sorted from
**easy → medium → demanding**. The 💡 hints point to the chapter in which the
material is covered in detail.

> **The two crypto units in memory (needed for several tasks).**
>
> | Unit | Base | Registers (offset) |
> |---|---|---|
> | SHA-256 | `0x02008000` | `BLOCK[0..15]` = `0x00..0x3C`, `INIT[0..7]` = `0x40..0x5C`, `CTRL` = `0x60`, `STATUS` = `0x64` (bit0 busy, bit1 done), `HASH[0..7]` = `0x80..0x9C` |
> | AES-128 | `0x02009000` | `KEY[0..3]` = `0x00..0x0C`, `BLOCK[0..3]` = `0x10..0x1C`, `CTRL` = `0x20`, `STATUS` = `0x24` (bit0 busy, bit1 done), `OUT[0..3]` = `0x30..0x3C` |

---

## Group 1 – CAN and CANopen

💡 Material: [E1 – CAN/CANopen](E1-can-canopen.md),
[CANH – CAN Hardware & CANopen](CANH-can-hardware-canopen.md),
[K3 – CANopen Code](K3-code-canopen.md),
[V12 – CANopen Flow in Detail](V12-canopen-fluss-detail.md).

### A1 – The CAN data frame *(easy)*

**Task.** Name the fields of a CAN 2.0A data frame in the correct order and say how
many bits the ID field and the DLC field have. Which CRC is used, and with which
generator polynomial? Explain in one sentence what **bit stuffing** is for.

**Solution.**

Order of the fields of a standard data frame:

| Field | Bits | Meaning |
|---|---|---|
| SOF | 1 | *Start of Frame*, a dominant `0`, synchronizes all nodes |
| Identifier (ID) | 11 | message ID, also determines the priority (smaller = higher) |
| RTR | 1 | remote bit (data vs. request frame) |
| Control (IDE, r0, DLC) | 6 | contains **DLC** = 4 bits that specify the data length 0..8 bytes |
| Data | 0..64 | as many bytes as DLC says |
| CRC | 15 + 1 | 15-bit checksum + delimiter |
| ACK | 1 + 1 | ACK slot + delimiter |
| EOF | 7 | *End of Frame*, seven recessive bits |

The CRC is a **CRC-15** with the generator polynomial **`0x4599`**, i.e.
`x¹⁵ + x¹⁴ + x¹⁰ + x⁸ + x⁷ + x⁴ + x³ + 1`.

**Bit stuffing:** After **five identical bits** in a row, the sender automatically
inserts an inverted bit (and the receiver removes it again). This guarantees
enough edges for resynchronization even though CAN has no clock line of its own.

### A2 – Determining a COB-ID *(medium, concrete)*

**Task.** A CANopen node has the node ID **5** (`0x05`). Give the 11-bit COB-IDs (in
hex) for: (a) the **first TPDO** of this node, (b) the **SDO request** to this node
(client → server), (c) the **SDO response** of this node (server → client), (d) the
**heartbeat** of this node, (e) the **NMT** message to all nodes.

**Solution.**

CANopen forms the COB-ID from a **function base** plus the **node ID** (exception:
NMT is always `0x000` and addresses via a data byte):

| Service | Base | Calculation | COB-ID |
|---|---|---|---|
| (a) TPDO1 | `0x180` | `0x180 + 5` | **`0x185`** |
| (b) SDO request (rx) | `0x600` | `0x600 + 5` | **`0x605`** |
| (c) SDO response (tx) | `0x580` | `0x580 + 5` | **`0x585`** |
| (d) Heartbeat | `0x700` | `0x700 + 5` | **`0x705`** |
| (e) NMT | `0x000` | — (broadcast) | **`0x000`** |

Mnemonic: `0x180` TPDO1, `0x200` RPDO1, `0x580` SDO answer, `0x600` SDO question,
`0x700` heartbeat – each `+ node ID`. The NMT message has priority 0 (COB-ID
`0x000`) so that starting/stopping the network overrides everything else.

### A3 – Building an SDO upload by hand + NMT states *(demanding)*

**Task.** Build the **SDO upload request** (the master *reads* an object) with which
the master requests from node `0x05` the object **`0x1018` subindex `0x01`**
(vendor ID from the identity object). Give the COB-ID and all 8 data bytes. Also
name the four NMT states the node passes through, and in which of them PDOs run.

**Solution.**

An SDO transfers 8 data bytes: a **command specifier (CS)** plus **index (2 bytes,
little-endian!)**, **subindex (1 byte)** and 4 bytes of payload/reserve. For the
*upload initiate request* (reading), `CS = 0x40`.

- COB-ID: SDO request to node 5 → `0x600 + 5` = **`0x605`**
- Index `0x1018` split little-endian, low byte first: `0x18`, then `0x10`
- Subindex: `0x01`
- Data bytes 4..7: unused in the upload request → `0x00`

| Byte | 0 (CS) | 1 (Idx-Lo) | 2 (Idx-Hi) | 3 (Sub) | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| Value | `40` | `18` | `10` | `01` | `00` | `00` | `00` | `00` |

In full: **COB-ID `0x605`, data `40 18 10 01 00 00 00 00`**. The node answers on
COB-ID `0x585` with `CS = 0x43` (expedited, 4 bytes valid) and the vendor ID in
bytes 4..7.

**NMT states:** `Initialisation` → `Pre-Operational` → `Operational` → `Stopped`.
After startup the node automatically goes to **Pre-Operational** (SDOs and
heartbeat run, PDOs **do not**). Only the NMT command *Start Remote Node* brings it
to **Operational** – only there are **PDOs** sent and received.

---

## Group 2 – PWM, SPI, I²C and I²S

💡 Material: [E2 – PWM/SPI/I²C/I²S](E2-pwm-spi-i2c-i2s.md).

### A4 – Duty cycle of a PWM *(easy)*

**Task.** A PWM counter runs from `0` to `TOP = 999` (i.e. 1000 steps) on the
**27 MHz** clock. The compare value is `250`. Calculate (a) the **duty cycle** in
percent and (b) the **PWM frequency**.

**Solution.**

(a) The duty cycle is the on-time divided by the period. With 1000 steps per period
and compare `250`:

```
Duty = Compare / (TOP + 1) = 250 / 1000 = 0.25 = 25 %
```

(b) A full period lasts `TOP + 1 = 1000` clocks. So:

```
f_PWM = f_clk / (TOP + 1) = 27,000,000 Hz / 1000 = 27,000 Hz = 27 kHz
```

Note: the **resolution** depends on `TOP+1` (here 1000 levels ≈ 10 bits), the
**frequency** drops with a larger `TOP`. More fineness costs frequency – a classic
trade-off.

### A5 – I²C addressing and ACK *(medium)*

**Task.** An I²C sensor has the 7-bit address `0x3C`. Which **first byte** does the
master put on the bus when it wants to (a) write and (b) read? Who generates the
**ACK**, and when is it (physically) visible?

**Solution.**

With I²C the 7-bit address sits in the **upper 7 bits**, the lowest bit is the
**R/W bit** (`0` = write, `1` = read). The first byte is therefore
`(address << 1) | R/W`:

```
Address 0x3C = 011 1100
(a) Write:  0x3C<<1 | 0 = 0111 1000 = 0x78
(b) Read:   0x3C<<1 | 1 = 0111 1001 = 0x79
```

**ACK:** After every transmitted byte the **receiver** gives the acknowledgement.
The sender releases SDA in the **9th clock pulse** (recessive/high); if the
receiver actively pulls SDA **low** in this 9th clock, it is an ACK (byte
arrived); if SDA stays high, it is a **NACK**. For the address byte the addressed
slave therefore acknowledges – if none answers, the master sees a NACK and knows:
nobody at `0x3C` on the bus.

### A6 – SPI mode 0 byte transfer *(demanding)*

**Task.** Explain SPI **mode 0** via CPOL/CPHA. For the transfer of the byte `0xA5`
(MSB first), draw out in which order the bits appear and on which clock edge the
slave **samples** them.

**Solution.**

**Mode 0 = CPOL 0, CPHA 0.** CPOL 0 means: the idle level of SCLK is **low**. CPHA 0
means: data is **sampled** on the **first (rising) edge** of each clock and
changed (shifted) on the **falling edge**. The master therefore puts the first bit
on the line already with the falling of CS / before the first rising edge.

`0xA5` = `1010 0101`, MSB first gives the bit sequence on MOSI:

| Clock | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
|---|---|---|---|---|---|---|---|---|
| Bit (MOSI) | 1 | 0 | 1 | 0 | 0 | 1 | 0 | 1 |
| Sampled by slave | ↑ | ↑ | ↑ | ↑ | ↑ | ↑ | ↑ | ↑ |

Each `↑` is a **rising** SCLK edge – exactly there the slave reads MOSI, while at
the same time putting its reply bit on MISO (full duplex). After 8 rising edges
`0xA5` is completely transferred. A wrong CPOL/CPHA choice shifts the sampling by
half a clock period and yields garbage – so the mode must match the slave's
datasheet **exactly**.

---

## Group 3 – SD Card and FAT

💡 Material: [E3 – Graphics/Keyboard/SD](E3-grafik-tastatur-sd.md),
[K8 – SD/FAT Code](K8-code-sd-fat.md),
[V11 – SD Block Read in Detail](V11-sd-blockread-detail.md).

### A7 – Reading a 512-byte block *(easy)*

**Task.** With which SD command do you read exactly **one** data block? How large is
a block, and on a modern SDHC card, what does the command's argument address – a
byte number or a block number?

**Solution.**

The command is **CMD17** (`READ_SINGLE_BLOCK`). An SD data block is **512 bytes**
in size. With **SDHC/SDXC** the 32-bit argument addresses a **block number**, not a
byte address – block `n` therefore physically begins at byte `n · 512`. (Only the
old standard-capacity cards still addressed byte-wise.)

Sequence: send CMD17 with the block number → wait for the data token `0xFE` → read
512 data bytes → read 2 CRC bytes (and discard them if CRC is switched off in SPI
mode).

### A8 – Following a FAT32 cluster chain *(medium)*

**Task.** A file occupies the clusters `5 → 6 → 9`. Sketch how the FAT32 table
represents this (entries for index 5, 6, 9) and which value marks the **end of
file**. Also give the formula with which you compute the first **sector number**
from a **cluster number**.

**Solution.**

Every FAT32 entry is 32 bits wide (28 bits used) and points to the **next** cluster
of the chain. For `5 → 6 → 9`:

| FAT index | Content | Meaning |
|---|---|---|
| 5 | `0x00000006` | after cluster 5 comes cluster 6 |
| 6 | `0x00000009` | after cluster 6 comes cluster 9 |
| 9 | `0x0FFFFFFF` | **End of cluster chain** (EOC) – the file ends here |

Values `0x0FFFFFF8`..`0x0FFFFFFF` mean EOC, `0x00000000` = free cluster,
`0x0FFFFFF7` = bad cluster. The first two entries (index 0 and 1) are reserved,
so data clusters begin at **2**.

From cluster number to sector:

```
erster_sektor = cluster_begin_lba + (cluster - 2) * sektoren_pro_cluster
```

Here `cluster_begin_lba` is the LBA of the first data cluster (= end of the two FAT
copies). The `-2` accounts for exactly the two reserved entries.

---

## Group 4 – Ethernet and WIZnet W5500

💡 Material: [E4 – Ethernet/TCP-IP](E4-ethernet-tcpip.md),
[K9 – Ethernet Code](K9-code-ethernet.md).

### A9 – Little-endian meets network byte order *(easy)*

**Task.** Our RISC-V core is **little-endian**, the network uses **big-endian**
(network byte order). What do `htons()` and `htonl()` do? Which byte sequence is in
memory after `htons(0x1234)` has been executed on our core?

**Solution.**

`htons` = *host to network short* (16 bit), `htonl` = *host to network long*
(32 bit). On a little-endian machine they **swap** the bytes, on a big-endian
machine they are no-ops. They ensure that port numbers, IP addresses and length
fields are always "on the wire" with the **most significant byte first**.

`0x1234` lies on our LE core as the bytes `34 12` in memory. `htons(0x1234)`
returns the value whose bytes are sent as **`12 34`**:

```
Host number: 0x1234  -> bytes in memory (LE):  34 12
htons(...)   yields bytes on the wire:          12 34   (high byte first)
```

If you forget `htons`, you send port `0x3412` instead of `0x1234` – and wonder why
no connection comes about.

### A10 – W5500 SPI frame and checking VERSIONR (in C) *(medium, concrete)*

**Task.** The W5500 is addressed over SPI with a **3-byte header**: 16-bit address +
1 control byte. The control byte is structured as `BSB[4:0] | RWB | OM[1:0]`
(BSB = block select, RWB = read/write, OM = mode). Write a C function that reads
the register **`VERSIONR`** (common register block, offset `0x0039`) and checks
whether it returns `0x04`. Which control byte results?

**Solution.**

VERSIONR lies in the **common register block** → BSB = `00000`. We **read** → RWB =
`0`. Variable length data mode → OM = `00`. The control byte is therefore
`00000 0 00` = **`0x00`**. What is sent: address high `0x00`, address low `0x39`,
control `0x00`, then 1 byte is clocked back.

```c
#include <stdint.h>

/* lowest level: one full SPI transfer with CS low/high */
extern void     w5500_cs(int low);
extern uint8_t  spi_xfer(uint8_t out);   /* sends out, returns the byte read */

#define W5500_BSB_COMMON  0x00u   /* block select bits of the common registers */
#define W5500_RWB_READ    0x00u   /* Read  = 0 */
#define W5500_OM_VDM      0x00u   /* Variable Length Data Mode */

uint8_t w5500_read8(uint16_t addr)
{
    uint8_t ctrl = (W5500_BSB_COMMON << 3) | W5500_RWB_READ | W5500_OM_VDM;
    uint8_t val;

    w5500_cs(1);                       /* CS low (active) */
    spi_xfer((uint8_t)(addr >> 8));    /* address high    */
    spi_xfer((uint8_t)(addr & 0xFF));  /* address low     */
    spi_xfer(ctrl);                    /* control byte    */
    val = spi_xfer(0x00);              /* send dummy, read reply */
    w5500_cs(0);                       /* CS high (inactive) */
    return val;
}

int w5500_check(void)
{
    uint8_t ver = w5500_read8(0x0039); /* VERSIONR */
    return (ver == 0x04);              /* W5500 always reports 0x04 */
}
```

Reasoning: `BSB << 3` shifts the 5 block bits to their position (bits 7..3), the
remaining three bits are RWB (bit 2) and OM (bits 1..0). For this read access in
the common block the control byte is `0x00`. If `w5500_read8(0x0039)` returns
`0x04`, the chip is wired correctly and the SPI channel works – this is the
classic "Is the W5500 alive at all?" test.

### A11 – Why the W5500 cannot do EtherCAT *(demanding)*

**Task.** Justify technically why a WIZnet W5500 can conveniently do TCP/UDP over
Ethernet but **cannot be used to build EtherCAT**.

**Solution.**

The W5500 is a **hardwired TCP/IP offload chip**: MAC, PHY and a fixed set of
TCP/UDP/IP sockets are cast in silicon. It takes the stack off the processor, but
it can **only** do what is hardwired – receive and send complete, addressed IP
packets.

**EtherCAT** requires something fundamentally different:

| EtherCAT requirement | What the W5500 offers |
|---|---|
| *Processing on the fly*: the frame is read/modified in passing and forwarded immediately | W5500 first receives whole packets completely into a socket buffer |
| Special **EtherCAT Slave Controller (ESC)** with two ports (pass-through) | W5500 has one port, standard MAC/PHY |
| **Distributed Clocks**, synchronicity in the sub-microsecond range | W5500 has no such time base, latency depends on the software stack |
| Works at **Ethernet frame level** with its own EtherType `0x88A4` without IP | W5500 thinks in IP sockets, not in raw fieldbus frames |

In short: EtherCAT is a **real-time fieldbus** that needs dedicated ESC hardware
(e.g. from Beckhoff) to process frames on the fly and to synchronize nodes to the
microsecond via distributed clocks. The W5500 is a convenient but **hardwired**
all-purpose Ethernet chip – it simply does not know these mechanisms and cannot be
reprogrammed to do so.

---

## Group 5 – Sockets and SSH

💡 Material: [E5 – Socket Programming](E5-socket-programmierung.md),
[E6 – SSH & Security](E6-ssh-sicherheit.md).

### A12 – TCP handshake and what key exchange/HMAC are for *(medium)*

**Task.** Describe the **TCP three-way handshake** with the flags set. Then explain
what SSH needs a **key exchange** and an **HMAC** for – why is one not enough
without the other?

**Solution.**

**Three-way handshake** – both sides exchange initial sequence numbers:

| Step | Direction | Flags | Content |
|---|---|---|---|
| 1 | Client → Server | `SYN` | "I want to connect", Seq = x |
| 2 | Server → Client | `SYN,ACK` | "OK, my Seq = y, acknowledging x+1" |
| 3 | Client → Server | `ACK` | "Acknowledging y+1" – from now on the connection is up |

After that data flows; at the end `FIN`/`ACK` tears the connection down again. TCP
thereby ensures **order and completeness**, but **no confidentiality** – everyone
on the path reads along.

That is why SSH adds on top:

- **Key exchange (e.g. Diffie-Hellman):** Both sides agree over an insecure channel
  on a **shared secret session key**, *without* ever transmitting it. The keys for
  **encryption** are derived from it – this protects against **eavesdropping**.
- **HMAC:** A key-bound hash over every packet. It protects against
  **tampering** – an attacker who does not know the key cannot produce a valid
  HMAC, so manipulated packets are noticed.

Both together are necessary: encryption alone prevents eavesdropping, but not that
someone flips bytes in the ciphertext; HMAC alone detects manipulation but does not
keep the content secret. Only **key exchange + encryption + HMAC** give
confidentiality *and* integrity.

---

## Group 6 – Cryptography in Hardware (SHA-256, AES)

💡 Material: [CRP – Crypto Programming](CRP-krypto-programmierung.md),
[CR – SHA-256 Crypto Unit](CR-kryptoeinheit-sha256.md),
[AESU – AES Unit](AESU-aes-einheit.md). The register maps are in the box above.

### A13 – SHA-256 padding for "abc" by hand *(medium, concrete)*

**Task.** Work out the **padding** for the 3-byte message `"abc"` by hand and give the
complete **512-bit block layout** `M0..M15` (as 16 32-bit words), as it would be
written into the `BLOCK` registers of the SHA unit. ASCII: `'a'=0x61`, `'b'=0x62`,
`'c'=0x63`.

**Solution.**

SHA-256 processes 512-bit blocks. The padding rule is: append a `1` bit (as the byte
`0x80`) to the message, then fill up with `0` bits, and write the **message length
in bits** into the **last 64 bits**.

- Message: `61 62 63`, length **L = 24 bits** (= 3 bytes · 8).
- Append: `0x80`, then zeros.
- The first word combines `'a' 'b' 'c'` + the pad byte:
  `0x61 0x62 0x63 0x80` → as a 32-bit word (big-endian) **`M0 = 0x61626380`**.
- All middle words are `0`.
- Length 24 = `0x18` sits at the very end in `M15` (`M14` = upper length word = 0):

| Word | Value |
|---|---|
| `M0` | `0x61626380` |
| `M1 .. M13` | `0x00000000` |
| `M14` | `0x00000000` |
| `M15` | `0x00000018` |

This one block (it is exactly one, because `24 + 1 + k ≡ 448 mod 512` works out with
one block), run through the hardware, yields the well-known NIST test vector:

```
SHA256("abc") = ba7816bf 8f01cfea 414140de 5dae2223
                b00361a3 96177a9c b410ff61 f20015ad
```

If you write these 16 words into `BLOCK[0..15]`, set the IV in `INIT[0..7]` and
trigger `CTRL`, you get exactly these eight words back in `HASH[0..7]`.

### A14 – AES-128: rounds, transformations and why CTR decrypts the way it encrypts *(medium)*

**Task.** (a) How many **rounds** does AES-128 have, and which four
**transformations** are in a round? What is different in the final round? (b) In
**CTR mode**, `Keystream = AES(Counter)` and `C = P ⊕ Keystream` hold. Explain why
you use **the same** AES encryption for **decryption** – AES decryption is not
needed at all.

**Solution.**

**(a)** AES-128 has **10 rounds**. Each normal round consists of four steps:

1. **SubBytes** – replace each byte via the S-box (nonlinear),
2. **ShiftRows** – cyclically shift the rows of the 4×4 state matrix,
3. **MixColumns** – mix the columns via a matrix multiplication in GF(2⁸),
4. **AddRoundKey** – XOR with the round key.

Before that stands an initial **AddRoundKey** (round 0). In the **last round (10)
MixColumns is omitted** – otherwise the last step could not be cleanly reversed
during decryption.

**(b)** In CTR mode the plaintext is **never** sent directly through AES. AES only
generates the **keystream** from the counting-up counter: `S = AES(Counter)`.
Encrypting:

```
C = P ⊕ S
```

For decrypting, you form **the same** keystream `S` (same key, same counter!) and
compute:

```
C ⊕ S = (P ⊕ S) ⊕ S = P ⊕ (S ⊕ S) = P ⊕ 0 = P
```

Because XOR is its own inverse, the second `⊕ S` cancels the first. That is why you
need **only the AES forward direction** (the `OUT` registers deliver the
keystream) – AES decryption (inverse S-box, InvMixColumns) does not have to exist
in hardware at all. This saves logic and makes encryption and decryption equally
fast bit for bit.

### A15 – SHA MMIO access in C + midstate + HMAC construction *(demanding, concrete)*

**Task.** (a) Write a C function `sha_block()` that processes **one** 512-bit block
through the MMIO SHA unit (`0x02008000`): block words into `BLOCK`, start state into
`INIT`, trigger `CTRL`, poll until `busy = 0`, read the result from `HASH`.
(b) Explain how this becomes the **midstate chaining** for several blocks and why
that is useful in Bitcoin mining. (c) Give the **HMAC construction** with
`ipad`/`opad`.

**Solution.**

**(a)** The registers (see the box above): `BLOCK[0..15]` at `0x00`, `INIT[0..7]` at
`0x40`, `CTRL` at `0x60`, `STATUS` at `0x64` (bit0 = busy), `HASH[0..7]` at `0x80`.

```c
#include <stdint.h>

#define SHA          0x02008000u
#define SHA_BLK(i)  (*(volatile uint32_t*)(SHA + 0x00u + 4u*(i)))  /* BLOCK[0..15] */
#define SHA_INI(i)  (*(volatile uint32_t*)(SHA + 0x40u + 4u*(i)))  /* INIT[0..7]   */
#define SHA_CTRL    (*(volatile uint32_t*)(SHA + 0x60u))
#define SHA_STAT    (*(volatile uint32_t*)(SHA + 0x64u))
#define SHA_HASH(i) (*(volatile uint32_t*)(SHA + 0x80u + 4u*(i)))  /* HASH[0..7]   */

/* block[16] = M0..M15, state[8] = INIT (in) and HASH (out) */
void sha_block(const uint32_t block[16], uint32_t state[8])
{
    int i;
    for (i = 0; i < 16; i++) SHA_BLK(i) = block[i];   /* load block       */
    for (i = 0; i < 8;  i++) SHA_INI(i) = state[i];   /* start state      */
    SHA_CTRL = 1u;                                    /* start one round  */
    while (SHA_STAT & 1u) { }                         /* wait for busy=0  */
    for (i = 0; i < 8;  i++) state[i] = SHA_HASH(i);  /* result back      */
}
```

Important is **polling** `STATUS` bit0: if you read `HASH` too early, you get the
old result. Only when `busy` drops to `0` are the eight words valid.

**(b) Midstate chaining.** A hash over `n` blocks is `n` calls of `sha_block`: for
the **first** block `state` is the SHA-256 **IV**; every further block simply gets
the **hash of the previous block** as `INIT` – which is exactly what is already in
`state` after the call. The intermediate result after one block is called the
**midstate**.

```c
/* chain n blocks: state moves on from block to block */
for (b = 0; b < n; b++)
    sha_block(&blocks[16*b], state);   /* state = midstate -> next INIT */
```

In **Bitcoin mining** the 80-byte block header is two SHA blocks long. The **first
64 bytes** (block 1) do not change while trying out the **nonce** – the nonce sits
in the second block. So you compute the **midstate after block 1 once** and for each
nonce repeat only the cheap second block. That halves the work per hash attempt.

**(c) HMAC construction.** HMAC binds a key `K` to the message `m` via two fixed
padding patterns (block size `B = 64` bytes):

- `ipad` = the byte `0x36`, 64 times,
- `opad` = the byte `0x5C`, 64 times.

```
HMAC(K, m) = H( (K ⊕ opad) || H( (K ⊕ ipad) || m ) )
```

First the **inner** hash over `(K⊕ipad)‖m`, whose result with `(K⊕opad)` in front is
hashed once more as the **outer** hash. (If `K` is longer than 64 bytes, it is
hashed first; if shorter, it is padded on the right with zeros to 64 bytes.) This
very HMAC-SHA-256 secures, as a MAC, the integrity of every SSH packet (cf. A12).

---

## Group 7 – MicroPython on Our Own SoC

💡 Material: [S6 – MicroPython](S6-micropython.md),
[K10 – MicroPython Code](K10-code-micropython.md),
[S13 – Using MicroPython](S13-micropython-nutzen.md).

### A16 – Addressing an MMIO register with `machine.mem32` *(medium)*

**Task.** Write a short MicroPython script that uses `machine.mem32` to trigger the
**AES unit** (`0x02009000`): write a block into `BLOCK[0..3]`, start via `CTRL`,
wait for `STATUS` bit0 (`busy`) and read the result from `OUT[0..3]`. Why does
`mem32` fit here, and what does it achieve compared with C pointer access?

**Solution.**

`machine.mem32[address]` reads/writes a 32-bit word at a **physical address** –
exactly what a `volatile uint32_t*` does in C, only interactively from the Python
shell. This is ideal for trying out peripherals without a compile cycle.

```python
import machine, time

AES   = 0x02009000
KEY   = AES + 0x00    # KEY[0..3]
BLOCK = AES + 0x10    # BLOCK[0..3]
CTRL  = AES + 0x20
STAT  = AES + 0x24    # bit0 = busy
OUT   = AES + 0x30    # OUT[0..3]

def wr4(base, words):
    for i, w in enumerate(words):
        machine.mem32[base + 4*i] = w

# Example key and block (four 32-bit words, big-endian in the register)
wr4(KEY,   [0x2b7e1516, 0x28aed2a6, 0xabf71588, 0x09cf4f3c])
wr4(BLOCK, [0x6bc1bee2, 0x2e409f96, 0xe93d7e11, 0x7393172a])

machine.mem32[CTRL] = 1               # start encryption
while machine.mem32[STAT] & 1:        # poll until busy = 0
    time.sleep_us(1)

out = [machine.mem32[OUT + 4*i] for i in range(4)]
print("AES result:", " ".join("%08x" % w for w in out))
```

Reasoning: the accesses must go to the fixed address **exactly 32 bits wide** and
**uncached** – `machine.mem32` guarantees that (there are also `mem8`/`mem16`).
Compared with C you save the entire build step: you can poke a register at run
time, observe values and thus explore the hardware **live**. For production code
you go back to C later (A15), but for quick experiments `mem32` is unbeatable.
