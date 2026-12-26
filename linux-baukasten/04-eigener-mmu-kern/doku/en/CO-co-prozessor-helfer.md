# CO – Variant 3: A co-processor (a second core as helper)

Chapter MC showed that a second core fits onto the FPGA as an **equal SMP hart**.
That's not the only way to use a second core. This
chapter builds the **asymmetric** variant: a second rv32i core as a **dedicated
helper** – a *co-processor* that the main CPU (the one running under Linux) gives jobs
to and whose result it picks up. No shared operating system, no arbiter, no
cache coherence: the helper has its own code, computes on its own, and reports
via a **mailbox**. Both pass the data back and forth through a **shared memory**
(*shared memory*).

> Why asymmetric instead of SMP? Because the purpose is different. SMP wants *more of the
> same* (two Linux-capable cores that share the load). The co-processor wants
> *to offload something special*: a tight compute loop, a hash, a checksum –
> without blocking the main CPU in the process. This is exactly how, in real hardware, a
> GPU, a crypto accelerator, or the "sensor hub" beside the main processor work.

---

## CO.1 The two channels: signaling and data

An accelerator needs two separate things, and it pays to separate them cleanly:

1. **Signaling** – "there's a job pending" / "I'm done". These are a few
   bits that must be visible *immediately*. The **mailbox** serves this: three registers,
   readable purely combinationally.
2. **Data** – the actual buffer the helper processes. This can be many
   words. The **shared memory** serves this: a block RAM that both cores see.

The early stage had only the mailbox (one scalar in, one scalar out → "sum 1..N").
That's enough for a single number but not for a *data block*. Only the shared memory
makes real offloading possible: the main CPU places a whole array (or a block
to hash) in the shared memory, the helper reads it and works.

```mermaid
flowchart LR
    H["main CPU · Linux"]
    MB["mailbox · go · arg · result"]
    SH["shared RAM · 256-word buffer"]
    CO["2nd core · rv32i · own firmware"]
    H -->|"start · arg"| MB
    H -->|"fill buffer"| SH
    MB -->|"go · arg"| CO
    SH -->|"read buffer"| CO
    CO -->|"result · done"| MB
    MB -->|"done · result"| H
```

---

## CO.2 The mailbox

From the helper's point of view the mailbox lives at `0x1000_0000`:

| Offset | Helper direction | Meaning |
|-------:|-----------------|-----------|
| `+0x00` STATUS | reads | bit 0 = `go` (a job is pending) |
| `+0x04` ARG    | reads | operand (number of words or bytes) |
| `+0x08` RESULT | writes | result scalar – writing sets `done`, clears `go` |
| `+0x0C` CMD    | reads | command: 0 = sum, 1 = SHA-256 |

The **CMD** register turns the helper into a *multi-purpose* accelerator: a
single firmware that does different things depending on the command. The host sets CMD + ARG
before it gives the start pulse.

From the main CPU's point of view the same mailbox is memory-mapped at `0x0200_9000`:
write ARG → write the start pulse at `+0x00` → poll `+0x00` until `done` arrives →
read RESULT at `+0x08`. The start register is a **1-clock pulse**: a write
sets `go`, but the register doesn't stay "latched" – otherwise the helper would restart the same
job endlessly.

---

## CO.3 The shared memory – and why semi-dual-port

The buffer is a block RAM of 256 words (1 KiB). Both cores have to write into and
read out of it – that sounds like a **true dual-port RAM** (two full
read/write ports). This is exactly where a hardware pitfall lurks:

> A **true** dual-port BRAM with *two write ports* **can't be mapped** in the GW2AR at **32-bit
> width** – synthesis aborts with *"no valid mapping found for
> memory"*. The primitive can only do narrower words in this mode.

The solution is the right primitive: **semi-dual-port** (SDP) – *one* write port,
*one* read port, with separate addresses. That maps onto exactly one BSRAM block.
For an accelerator this is even the natural form:

- **Write port = main CPU.** It fills the input buffer.
- **Read port = 2nd core.** It reads the buffer and computes.
- The **result** comes back over the mailbox (RESULT) – a single word needs
  no second RAM return channel.

For a scalar computation (sum) this input channel suffices; the result comes over
the mailbox. But as soon as the helper is to return a *data block* – say a
32-byte SHA-256 digest – a **return path** is needed. So symmetrically a
second SDP block stands beside it as the **output buffer**: writer = 2nd core, reader = main CPU.

And for real work in C the helper needs a **stack**. Its ROM is read-only,
the shared buffers are read-only resp. write-only for the helper – so it gets
a third, **private scratch RAM** (2 KiB, full read/write access, only it sees
it). Stack and intermediate values live there (with SHA-256, e.g. the 256-byte message schedule
`w[64]`). This is an ordinary single-port RAM, with byte enables for `sb`/`sh`.

The helper's memories at a glance:

| Region | Address (helper) | Kind | Purpose |
|--------|------------------|-----|-------|
| ROM | `0x0000_0000` | block ROM 8 KiB | firmware (code + constants) |
| Mailbox | `0x1000_0000` | registers | signaling |
| SH-IN | `0x2000_0000` | SDP BRAM 1 KiB | input buffer (host→helper) |
| SCRATCH | `0x3000_0000` | SP BRAM 2 KiB | stack + working data |
| SH-OUT | `0x4000_0000` | SDP BRAM 256 B | output buffer (helper→host) |

The program memory is deliberately a **block ROM** (the firmware never writes into its
own code): that keeps it out of the LUTs – otherwise it would be inferred as *distributed RAM*
and blow past the logic.

---

## CO.4 The bus handshake in the helper (one pitfall fewer)

The helper has a tiny memory bus of its own: apply the address, the block RAM loads
(one clock of latency), hand over the data. The same bug comes up here that already
lurked in the main SoC:

> If the core holds its `mem_valid` for one more clock after `mem_ready`, the
> state machine starts **the same access a second time** – and the instruction stream gets
> out of step (the sum came out as 0). Remedy: a wait state (`A_LOW`) that only allows
> a new access **once `mem_valid` has fallen**.

The states are thus: `A_IDLE` (take the address) → `A_READ` (RAM loads) → `A_DONE`
(deliver data, `mem_ready`) → `A_LOW` (wait until the old access is over).

---

## CO.5 The helper firmware (in C)

As long as the helper only summed, it was a handful of assembly. With SHA-256
**C** pays off: a tiny startup (`coproc_crt0.S`) sets the stack pointer to the top
end of the scratch RAM and jumps into the C main loop `cmain()`:

```c
void cmain(void) {
    for (;;) {
        while (!(MBOX[0] & 1u)) { }          /* auf go warten */
        u32 cmd = MBOX[3], arg = MBOX[1], res = 0u, i;
        if (cmd == 1u) { sha256(arg); res = arg; }       /* SHA-256 ueber arg Bytes */
        else { for (i = 0; i < arg; i++) res += SHIN[i]; } /* Summe von arg Woertern */
        MBOX[2] = res;                       /* RESULT -> setzt done, loescht go */
    }
}
```

So the helper runs forever: poll, execute the command, report the result, poll again.
It's built with `-march=rv32i -nostdlib -nostartfiles -O2` – **without** the M extension and
without libgcc. That's no coincidence:

> SHA-256 gets by with `add`, `xor`, `and`, `not`, shifts, and rotations – **not a
> single multiply or divide**. That's why it runs on the bare RV32I core.
> If the compiler did generate an `a*b`, it would need `__mulsi3` from libgcc – which
> isn't there with `-nostdlib` and the link would fail. SHA-256 indexes only with fixed
> strides (→ shifts), so everything stays cleanly in RV32I.

The firmware ends up around 1.6 KB and fits comfortably into the 8 KiB ROM.

## CO.5b SHA-256 on the second core

The actual computation is a compact, textbook-faithful SHA-256 implementation
(FIPS 180-4). Two things are typical of this setup:

**Padding "on the fly".** Instead of first copying the message into a padded buffer,
a function `padbyte(i, …)` delivers the *i*-th byte of the padded
message directly: real bytes from SH-IN, then the `0x80` byte, then zeros, lastly
the 64-bit bit length big-endian. This way the helper needs no extra copy buffer.

**Digest into the output buffer.** At the end the helper writes the eight state words
`h[0..7]` into SH-OUT:

```c
for (blk = 0; blk < 8; blk++) SHOUT[blk] = h[blk];   /* 32-Byte-Digest */
```

The main CPU reads these eight words from the output buffer and has the hash. With that
the helper has gone from a toy (sum) to a **real crypto accelerator**:
the main CPU passes a data block through the shared memory, the second core hashes it
independently, the result comes back as a block. This is exactly the pattern an
SSH server would need to offload checksums (see Volume 3, SSH crypto foundation).

---

## CO.6 Using it from Linux

In the `nsh` shell there's the command `coproc N` for this. It writes, via `/dev/mem`,
the values 1..N into the buffer (`0x0200_9400` upward), sets ARG = N, triggers the start pulse,
polls for `done`, and reads the result:

```
/ # coproc 100
2. Kern: Summe Puffer[0..99] = 5050  (Daten via shared RAM)
/ # sha256 abc
SHA-256: ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  (2. Kern)
```

With the `coproc` command the buffer contains 1..N, and the sum is N·(N+1)/2 – the data
travels as a **whole block** through the shared memory. With the `sha256` command, Linux writes
the text into the input buffer, sets CMD = 1, and after `done` reads the eight
digest words from the output buffer. The hash `ba7816bf…` is the official SHA-256 of
"abc" – **computed by the second core**, while the main CPU would be free.

---

## CO.7 Verification

The self-test `tb_coproc.v` plays the main CPU. It checks **both** commands: two
sums (N = 10, 100 → N·(N+1)/2) and three SHA-256 against the official **NIST test
vectors** – the empty message, "abc", and the 56-byte standard string. The digest from
the output buffer must match byte for byte. All 5/5 pass; with that the
second core's SHA-256 computation is secured against an independent reference.

Two pitfalls cost time along the way:

> **Too narrow an address.** The ROM grew to 2048 words (11-bit index), but the
> address register variable was still 10 bits wide. The access to the missing
> topmost bit returned `x` → the ROM returned garbage → the core executed nonsense (nothing
> ran at all anymore). Lesson: when enlarging a memory, carry the index width along
> *everywhere*.

> **Testbench scheduler race.** If you drive the buffer write signals on the *same*
> clock edge on which the RAM block samples them, iverilog loses every second
> write (even indices stayed `x`). Solution: drive the stimulus on the **negative**
> edge. A pure simulation effect, not a hardware bug.

## CO.8 A hold-time false alarm during the bitstream build

During placement, `nextpnr` suddenly reported **hold-time violations** on the path from the
address register `raddr_r` to the scratch/output-buffer BRAM – and aborted with an error,
although the setup timing held easily (66 MHz ≫ 40.5 MHz). Setup asks "is the path
fast enough?", hold asks "don't the data arrive *too early*?".

The key is that here it's a **false alarm**. The FSM writes the buffer only
in the `A_READ` clock, via the `scr_we` pulse. At that moment `raddr_r` has already
been stable for a whole clock (set in the previous `A_IDLE`). At exactly the edge on which `raddr_r`
*changes* (A_IDLE→A_READ), `scr_we` is still 0 – it's only set to 1 on this edge,
so the BRAM still sees the old 0. In other words:

> A write **never** happens while the address changes. But static timing analysis
> doesn't know this correlation between write enable and address – it pessimistically
> assumes a write could happen on *every* edge, and reports
> hold. On silicon the error can't occur.

A structural rework (single-port → semi-dual-port) didn't change the tool's verdict
– the write address is inevitably `raddr_r`. `nextpnr` does, however, complete the routing
fully and writes a valid placement. That's why the build script tolerates a **pure**
hold abort (with hard guards: every other error –
missing BRAM mapping, setup FAIL – still aborts) and packs the bitstream. The
lesson: a clocked write port at a BRAM whose address comes from a register with
a short wire regularly triggers hold false alarms in this flow – you have to
understand *why* they're harmless rather than ignore them blindly.

---

## CO.9 Classification

| | SMP (Chapter MC) | Co-processor (this chapter) |
|---|---|---|
| Cores | equal | main CPU + helper |
| Memory | shared, with arbiter + atomics | separate; buffer as shared RAM |
| Software | one OS over both | helper has its own firmware |
| Coupling | tight (cache/coherence topics) | loose (mailbox + buffer) |
| Purpose | more throughput, same work | offload special work |

Both routes are built and verified. The co-processor is the lightweight one:
it needs no arbiter and no coherent atomics, costs only a lean
rv32i core plus two block-RAM blocks – and it's the model for any hardwired
accelerator you might later place beside it.
