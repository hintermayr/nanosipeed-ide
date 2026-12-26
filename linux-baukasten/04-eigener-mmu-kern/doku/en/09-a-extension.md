# Chapter 9 – The A-Extension: Atomics (M3)

Milestone M3 adds the **A-Extension** (atomics). File: `rv32ima_core.v`.
Atomics are the key to **locks** and thus to operating systems and multicore code.

## 9.1 The problem: simultaneous accesses

Imagine two flows that want to increment the same counter:
```
   lade  Zähler   (z. B. 5)
   addiere 1      (= 6)
   speichere      (6)
```
If both are interrupted between "load" and "store", both read 5, compute 6, store 6 –
although the result should be 7. This is a **race condition**. Operating systems need a
hardware guarantee that such a read-modify-write sequence is **indivisible (atomic)**.

💡 **Background – needed even with one core?** Our system has only *one* core.
Nevertheless, Linux needs the A-Extension: for one thing it checks for it (`riscv,isa`),
for another the kernel uses atomics for synchronization even on a single core (against
interrupts). Without `A`, glibc/the kernel would not even run.

## 9.2 The two mechanisms of the A-Extension

**1. LR/SC – Load-Reserved / Store-Conditional.** A pair:
- `LR.W addr` – loads a word **and** remembers a "reservation" on this address.
- `SC.W addr, value` – stores **only** if the reservation still holds (no one has touched
  the address in the meantime). Success → writes and returns 0, failure → does not write
  and returns 1.

With this you build arbitrary atomic operations: LR, compute, SC; on failure, retry.

**2. AMO – Atomic Memory Operations.** Ready-made read-modify-write instructions in one
go:
`AMOSWAP, AMOADD, AMOXOR, AMOAND, AMOOR, AMOMIN, AMOMAX, AMOMINU, AMOMAXU`. Each reads
the old value, combines it with the operand, writes the result back and returns the
**old** value – all atomically.

## 9.3 Implementation in hardware: read-modify-write over states

An AMO in our multicycle core is a small sequence. For this there are new states:
```
   S_AMO_LD  → altes Wort aus dem Speicher laden
   S_AMO_ST  → neuen Wert berechnen und zurückschreiben
```

📐 **Diagram – an AMOADD:**

```mermaid
stateDiagram-v2
    S_EXEC --> S_AMO_LD: AMO instruction recognized
    S_AMO_LD --> S_AMO_ST: old word loaded,<br/>new value = old + rs2
    S_AMO_ST --> S_FETCH: written back,<br/>rd = old word
```

The combining (add/xor/min/…) is done by a small function:
```verilog
function [31:0] amo_compute(input [4:0] op, input [31:0] alt, input [31:0] arg);
    case (op)
        AMOADD : amo_compute = alt + arg;
        AMOSWAP: amo_compute = arg;
        AMOXOR : amo_compute = alt ^ arg;
        AMOAND : amo_compute = alt & arg;
        AMOOR  : amo_compute = alt | arg;
        AMOMIN : amo_compute = ($signed(alt) < $signed(arg)) ? alt : arg;
        // ... max, minu, maxu ...
    endcase
endfunction
```

## 9.4 A nasty timing trap (actually hit)

⚠️ **Trap.** In an AMO the *new* value must be computed **before** the write state puts
the data on the bus. On the first attempt the new value was computed from a register
value that at that point still held the *old* content → the wrong value was written.
Solution: compute the new value from the **freshly loaded** `mem_rdata` and place it in
`mem_wdata` *in the same clock* in which the load state delivers the data. Such
"one clock too early/too late" errors are typical for multicycle designs – and a strong
argument for simulation, in which you see every signal per clock.

## 9.5 LR/SC: the reservation

For LR/SC the core remembers a **reservation address** in a register:
```verilog
reg reservation_valid;
reg [31:0] reservation_addr;
```
- `LR.W`: loads the word, sets `reservation_valid=1`, `reservation_addr=addr`.
- `SC.W`: checks whether the reservation still holds for this address. If yes → write,
  `rd=0`; if no → do not write, `rd=1`. Afterward, clear the reservation.

In a single-core system without real concurrency the reservation is usually successful –
but the correct semantics (including clearing on other accesses) must still be right,
otherwise kernel locks fail subtly.

## 9.6 Verification: self-checking, 10/10

From M3 we switch from "differential against PicoRV32" to **self-checking** tests
(PicoRV32 has no A-Extension to compare against). The test program (`test_atomic.c`)
executes each AMO and LR/SC case and checks the result itself:
```
   swap, add, xor, and, or, min, max, minu, maxu  (je ein Test)
   + ein LR/SC-Paar
   = 10 Prüfungen  →  "PASS 10/10"
```

🔧 **In practice:**
```bash
./sim_m3.sh      # erwartet: PASS 10/10
```

## 9.7 Summary

- M3 adds the **A-Extension**: **LR/SC** (reservation) and **AMO\*** (atomic
  read-modify-write instructions).
- AMOs run over the states **S_AMO_LD → S_AMO_ST**; the combining is done by
  `amo_compute`.
- **Timing trap:** the new value must be computed from the *freshly loaded* datum – one
  clock of offset = wrong value.
- **LR/SC** uses a reservation address with correct clearing semantics.
- Verified **self-checking: 10/10**.
- `A` is mandatory for Linux – even on a single core.

With that the pure compute ISA (IMA) is complete. Now comes the operating-system side:
**privileges, CSRs and traps** – the biggest step toward Linux.

---

*Continue with [Chapter 10 – Privileges, CSRs & Traps (M4)](10-privilegien-csr-traps.md).*
