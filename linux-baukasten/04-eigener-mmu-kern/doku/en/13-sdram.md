# Chapter 13 – SDRAM: Physics and Controller (M7 / M9b.2)

The processor needs **main memory** – and more than the few KB of on-chip BRAM. The
board has 8 MB of **SDRAM**, but SDRAM is not a simple memory: it has its own
"language" of commands and timing. This chapter explains how SDRAM works
*physically* and how our self-built **controller** (`sdram.v` / `sdram32.v`) serves
it.

## 13.1 What Is SDRAM – and Why Is It Complicated?

**DRAM** (Dynamic RAM) stores each bit as a **charge in a tiny capacitor**. This is
extremely compact (hence the 8 MB), but has two consequences:

1. **The charge leaks away.** Each cell must be regularly **refreshed** (refresh),
   otherwise it "forgets" its bit – thousands of times per second.
2. **Access is indirect.** The cells are organized in a grid of **rows** and
   **columns**. You first have to "open" a whole row (load it into the sense
   register), then read/write a column, then "close" the row again.

**SDRAM** (Synchronous DRAM) makes the whole thing **clock-synchronous**: all
commands run on the clock. Our controller has to generate this command choreography
correctly.

📐 **Diagram – the row/column grid:**

```
                Spalten (Columns) 0 1 2 3 ...
              ┌─────────────────────────────┐
   Zeile 0 →  │ · · · · · · · · · · · · · · │
   Zeile 1 →  │ · · · · · · · · · · · · · · │   jede Zelle = 1 Kondensator
   Zeile 2 →  │ · · ▓ · · · · · · · · · · · │   (▓ = das adressierte Bit)
     ...       │ ...                          │
              └─────────────────────────────┘
   Zugriff: 1. ACTIVE (Zeile öffnen) → 2. READ/WRITE (Spalte) → 3. PRECHARGE (schließen)
```

An SDRAM is additionally subdivided into several **banks** (our die: 4 banks). Each
bank has its own row register, so it can keep one row open independently. The complete
physical address is therefore a triple of **bank · row · column** – and it is exactly
in this partitioning that the controller decomposes the word address it receives from
the CPU side.

## 13.2 The SDRAM Commands

An SDRAM understands a handful of commands, which are encoded over the control lines
(`ras`, `cas`, `we`):

| Command | `ras` | `cas` | `we` | Purpose |
|----------|-------|-------|------|-------|
| `ACTIVE` | 0 | 1 | 1 | open a row (apply bank + row) |
| `READ` | 1 | 0 | 1 | read a column |
| `WRITE` | 1 | 0 | 0 | write a column |
| `PRECHARGE` | 0 | 1 | 0 | close the row |
| `AUTO REFRESH` | 0 | 0 | 1 | refresh all cells |
| `MODE REGISTER SET` | 0 | 0 | 0 | set operating parameters (e.g. CAS latency) |
| `NOP` | 1 | 1 | 1 | do nothing (bridge a clock) |

In addition there are **timing rules**: after `ACTIVE` you must wait `T_RCD` clocks
before you may read; after `READ` the data comes only `CL` (CAS latency) clocks
later; and so on. If you do not observe a timing, the SDRAM delivers garbage.

## 13.3 Our Policy: Closed-Page with Auto-Precharge

There are various strategies for how a controller manages the rows. We choose the
simplest correct one: **closed-page with auto-precharge**. Per access:
```
   ACTIVE (Zeile öffnen) → READ/WRITE (mit Auto-Precharge-Flag) → fertig
```
The auto-precharge flag (address bit A10) closes the row *automatically* after the
access. Advantage: no bookkeeping about open rows. Disadvantage: somewhat slower
(each access opens anew). For simplicity and correctness, the right choice.

The alternative would be **open-page**: leave the row open and, on a follow-up access
to the same row, save the `ACTIVE`. This is faster for local accesses, but you have
to keep track of *which* row is currently open in *which* bank, and close it before an
access to a different row. This bookkeeping is exactly the source of errors that we
deliberately spare ourselves.

## 13.4 The Initialization

After power-up, SDRAM must run through an **init sequence**, otherwise it does not
work:
```
   warten (~100 µs) → PRECHARGE ALL → 8× AUTO REFRESH → MODE REGISTER SET
```
Only after that is it ready for operation. Our controller does this in an FSM with the
states `S_INIT0 … S_WMRS`. The point of the steps: the ~100 µs wait time gives the
internal voltage reference time to stabilize; `PRECHARGE ALL` brings all banks into a
defined (closed) state; the 8 refreshes "wake up" all rows; and the `MODE REGISTER
SET` writes the operating parameters once – above all the **CAS latency** and the
**burst mode** – which the SDRAM thereafter follows.

## 13.5 The Controller as a State Machine

Operation is – like everything here – an FSM. Simplified:

```mermaid
stateDiagram-v2
    [*] --> Init: PRECHARGE/REFRESH/MRS
    Init --> S_IDLE
    S_IDLE --> S_ACT: Anfrage da (req)
    S_IDLE --> Refresh: Refresh fällig
    S_ACT --> S_WRCD: ACTIVE, warte T_RCD
    S_WRCD --> Lesen: READ, warte CL
    S_WRCD --> Schreiben: WRITE
    Lesen --> S_IDLE: Daten übernommen
    Schreiben --> S_IDLE
    Refresh --> S_IDLE
```

In addition a **refresh timer** runs along: every ~7.8 µs an AUTO REFRESH must be
inserted – even in the middle of operation. The controller prioritizes this
(otherwise data is lost).

## 13.6 The Flow of a Transaction Step by Step

A single read or write access is a small command chain in which each arrow stands for
a fixed number of clocks. This is how it proceeds:

```mermaid
flowchart TB
  IDLE["Leerlauf · Bank Zeile Spalte aus der Wortadresse"] --> ACT["ACTIVE · Zeile oeffnen"]
  ACT -->|warte T_RCD Takte| RW["READ oder WRITE · Spalte mit A10 Auto-Precharge"]
  RW -->|Lesen · warte CL Takte| DAT["Lesedaten gueltig · rdata uebernehmen"]
  RW -->|Schreiben · wdata und DQM im selben Takt| WOK["Schreibdaten uebernommen"]
  DAT --> PRE["Auto-Precharge schliesst Zeile · warte T_RP"]
  WOK --> PRE
  PRE --> IDLE
```

The essential difference between reading and writing: when **writing**, the data
(`wdata`) and the byte mask (`DQM`) are applied **at the same time** as the WRITE
command. When **reading**, on the other hand, the data appears only `CL` clocks
*after* the READ command – so the controller must wait the appropriate number of
clocks before it takes over `rdata`. This is exactly where the most common timing trap
lies: a read-data line sampled too early still delivers the old or an undefined value.

In parallel runs the **refresh loop**, which if necessary pushes ahead of every new
transaction:

```mermaid
flowchart LR
  RUN["Normaler Betrieb"] --> TMR["Refresh-Zaehler laeuft · Grenze etwa 7800 ns"]
  TMR -->|Grenze erreicht| REQ["Refresh faellig · hoechste Prioritaet"]
  REQ --> AR["AUTO REFRESH · alle Zellen aufgefrischt · warte T_RC"]
  AR --> ZERO["Zaehler zuruecksetzen"]
  ZERO --> RUN
```

## 13.7 Timing: the Most Important Latencies

Each arrow in the diagrams above corresponds to a fixed wait time that is given in
nanoseconds in the data sheet and that the controller converts into **clocks** (at
27 MHz a clock takes about 37 ns). The central quantities:

| Parameter | Meaning | typical |
|-----------|-----------|---------|
| `T_RCD` | RAS-to-CAS delay: from `ACTIVE` until you may read/write | 2–3 clocks |
| `CL` | CAS latency: from `READ` until the read data is valid | 2–3 clocks |
| `T_RP` | Row Precharge: from `PRECHARGE` until the bank is free again | 2–3 clocks |
| `T_RC` | Row Cycle: minimum spacing of two `ACTIVE`/`AUTO REFRESH` of the same bank | ~several clocks |
| `T_REFI` | Refresh interval: after this time a refresh must come | ~7.8 µs |

The golden rule: better to wait one clock **too many** than one too few. A command
sent too early violates the timing and silently delivers wrong data – one too late
only costs a little speed. The controller therefore always rounds the data-sheet times
**up** to the next whole clock count.

## 13.8 The User Side: a Simple req/ready Bus

On the outside (toward the CPU side) the controller offers a simple bus:
```
   req   → "ich will einen Zugriff"
   we    → schreiben (1) oder lesen (0)
   addr  → Wortadresse (Bank/Zeile/Spalte)
   wdata → Daten zum Schreiben
   ready ← "fertig" (1 Takt; bei Lesen ist rdata jetzt gültig)
   rdata ← gelesene Daten
```

⚠️ **Trap (real, tricky).** Between two accesses, `req` must briefly go to 0 so that
the controller recognizes the next one as a *new* request. An initial design jammed on
directly consecutive read accesses (deadlock). Solution: an `armed` flag that is
always set as soon as `req` is low; the IDLE state accepts only `req && armed`. This
bug was found by signal-by-signal tracing in the simulation.

## 13.9 The Behavioral Model – Verifying Without Real SDRAM

Real SDRAM does not exist in simulation. That is why we wrote a **behavioral model**
(`sdram_model.v`): a simplified Verilog module that decodes the SDRAM commands, stores
data in an array, and drives the read data with correct CAS latency. Against this
model the testbench verifies the controller: **26/26** accesses across banks, rows,
columns, and auto-refresh – all correct.

🔧 **Practice:**
```bash
./sim_m7.sh      # erwartet: PASS 26/26
```

## 13.10 From 16 to 32 Bits – the Real GW2AR Die (M9b.2)

The *first* controller (M7) was 16 bits wide. Looking at the real embedded SDRAM of
the GW2AR, it turned out: it is **32 bits wide** (2 M × 32, 4 banks). That is why
`sdram32.v` came about – the same logic, but with a 32-bit datapath and **4 DQM byte
masks**.

💡 **Background – DQM and byte-precise writing.** If you want to write only *one* byte
(`SB`) but leave the other three unchanged, you use the **DQM masks** (data mask): per
byte, a DQM bit says "do not write this byte". The controller sets `DQM = ~wstrb` (the
inverted byte mask of the CPU). This eliminates an earlier crutch (a 32↔16 bridge with
read-modify-write): one 32-bit bus access of the CPU = exactly one 32-bit SDRAM
access. Verified: **25/25**.

A numerical example: an `SB` (store byte) to the second-lowest byte yields the CPU
byte mask `wstrb = 0b0010`. The controller inverts it to `DQM = 0b1101` – the three
ones block bytes 0, 2, and 3, only byte 1 is actually written into the SDRAM. Without
DQM you would first have to read the whole 32 bits, change one byte, and write
everything back (read-modify-write) – considerably slower and more error-prone.

## 13.11 The Clock: PLL with Phase Shift

SDRAM needs a clean clock and the right **phase position** so that the read data is
sampled in the middle of its valid window. For this a **PLL** (phase-locked loop, a
clock multiplier in the FPGA) generates from the 27 MHz input clock two clocks: the
system clock and an SDRAM clock **phase-shifted by 180°** (`O_sdram_clk`).

Why 180° exactly? The SDRAM should have its data stably applied precisely when the
FPGA samples it. If you shift the SDRAM clock by half a period against the system
clock, the active clock edge of the SDRAM falls exactly into the "quiet middle" of the
data window that the FPGA sees – and vice versa. This avoids sampling directly on a
signal edge, where the value is still changing.

⚠️ **Trap (real, gowin_pack).** The PLL has an internal VCO (voltage-controlled
oscillator) that must lie between **500 and 1250 MHz**. Formula:
`VCO = 27 MHz × ODIV_SEL`. For a 27 MHz output with `ODIV_SEL=16`, VCO would be
432 MHz – **too low**, gowin_pack aborts. With `ODIV_SEL=32` → VCO = 864 MHz, valid,
output still 27 MHz. A classic "number lies just outside" trap.

## 13.12 Confirmed on the Board

The embedded SDRAM cannot be simulated (no die model). The proof came on real
hardware: a self-test wrote patterns across various banks/rows and read them back. The
UART reported: **"SDRAM OK: all patterns read back correctly."** CAS latency and clock
phase were correct right away. With that, our own core + our own SDRAM controller run
with the full 8 MB on real silicon.

## 13.13 Summary

- **SDRAM** stores bits as capacitor charge in a **row/column grid** (with several
  **banks**) – needs **refresh** and a **command choreography**
  (ACTIVE/READ/WRITE/PRECHARGE).
- Our controller runs **closed-page with auto-precharge**, including init and
  periodic refresh, as an **FSM**.
- A transaction is a chain **ACTIVE → READ/WRITE → auto-precharge** with fixed wait
  times (`T_RCD`, `CL`, `T_RP`); the refresh pushes ahead every ~7.8 µs.
- User side: simple **req/ready bus**; the `armed` flag solves a deadlock trap.
- Verified against a **behavioral model** (26/26 or 25/25 respectively).
- The real die is **32 bits** wide; **DQM masks** allow byte-precise writing.
- A **PLL** delivers the SDRAM clock phase-shifted by 180° (VCO trap!).
- **Confirmed on the board:** 8 MB work.

Now we have all the building blocks. In the next chapter we assemble them into a
**system-on-chip**.

---

*Continue with [Chapter 14 – The SoC top and the bus fabric (M9a)](14-soc-top.md).*
