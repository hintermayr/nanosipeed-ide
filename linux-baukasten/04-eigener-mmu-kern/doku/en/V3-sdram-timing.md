# Deep Dive V3 – SDRAM Timing in Detail

[Chapter 13](13-sdram.md) explained the SDRAM principle. Here we look at the
**command sequences clock by clock** – this is how you understand why an SDRAM
access takes many clocks and where the timing parameters come from.

## V3.1 The Timing Parameters

An SDRAM prescribes certain **minimum wait times** between commands
(in clocks, parameterizable in our controller):

| Parameter | Meaning | typical |
|-----------|-----------|---------|
| `T_RCD` | ACTIVE → READ/WRITE (open row) | 2–3 clocks |
| `CL` | CAS latency: READ → data present | 2–3 clocks |
| `T_RP` | PRECHARGE → next ACTIVE (close row) | 2–3 clocks |
| `T_RFC` | AUTO REFRESH duration | 4+ clocks |
| `REF_INTERVAL` | spacing between refreshes | ~7.8 µs |

If the controller does not observe these times, the SDRAM delivers garbage. That
is why the controller counts off the appropriate number of clocks in each state.

## V3.2 A Read Access Clock by Clock

Reading a single word (closed-page with auto-precharge):

```
   Takt  Kommando         was passiert
   ────  ───────────────  ────────────────────────────────────────
   1     ACTIVE (Zeile)   Bank+Zeile öffnen; dann T_RCD warten
   2     NOP              (T_RCD)
   3     READ (Spalte)    Spalte + Auto-Precharge-Flag (A10=1); CL warten
   4     NOP              (CL)
   5     —                Daten erscheinen auf dq → rdata, ready=1
   6..   (Precharge läuft automatisch, T_RP)
```

📐 **Diagram – timing of a read access (CL=2, T_RCD=2):**

```
   clk     ┌─┐┌─┐┌─┐┌─┐┌─┐┌─┐
   cmd     ACT  NOP  RD   NOP  --   --
   dq      ────────────────⟨DATA⟩──    ← CL=2 Takte nach RD
   ready   ________________▔▔▔▔____
```

You can see: between "open row" and "data present" there are several clocks. At
27 MHz (≈37 ns/clock), a single read access therefore takes roughly 150–250 ns –
much longer than a BRAM access (1 clock). That is why SDRAM is "slow" and a cache
so valuable.

## V3.3 A Write Access with DQM

When writing, the data is applied *at the same time* as the WRITE command, and the
**DQM masks** decide which bytes are actually written
([Chapter 13](13-sdram.md)):

```
   Takt  Kommando   dq        dqm      Wirkung
   ────  ─────────  ────────  ───────  ─────────────────────────
   1     ACTIVE     –         1111     Zeile öffnen (T_RCD)
   3     WRITE      ⟨DATA⟩    ~wstrb   nur freigegebene Bytes schreiben
   4..   —          –         –        Auto-Precharge (T_RP)
```

For an `sb` (one byte), it would be `wstrb=0001` → `dqm=1110`: only byte 0 is
written, the other three remain untouched. This is how the 32-bit controller
implements byte-precise write accesses **without** having to read first.

## V3.4 The Init Sequence Clock by Clock

After power-up, SDRAM needs a fixed warm-up sequence, otherwise it does not
work:

```
   Phase               Kommando        Dauer
   ──────────────────  ──────────────  ──────────────
   Power-up-Warten     NOP             ~100 µs
   alle Zeilen zu      PRECHARGE ALL   T_RP
   auffrischen (8×)    AUTO REFRESH     8 × T_RFC
   Modus einstellen    MODE REG SET    T_MRD
   → betriebsbereit    IDLE
```

The **Mode Register** sets, among other things, the CAS latency and the burst
length (for us: burst length 1, since we access word by word). Our controller runs
this sequence in the init FSM (`S_INIT0 … S_WMRS`).

## V3.5 Refresh – the constant interruption

Every ~7.8 µs an AUTO REFRESH must be inserted, even in the middle of operation
([Chapter 13](13-sdram.md)). For this, the controller keeps a **refresh timer**:

```
   ref_timer läuft runter ─────────────────► 0
                                              │ ref_due = 1
   im nächsten IDLE: AUTO REFRESH einschieben (T_RFC), Timer neu laden
```

A waiting user access is briefly deferred for this – data retention takes
priority. At ~7.8 µs spacing and ~37 ns/clock, that is a refresh about every
210 clocks; the loss of bandwidth is small, but mandatory.

## V3.6 The 32↔16 Comparison (why the 32-bit controller is better)

The first controller (M7) was 16 bits wide. A 32-bit CPU access then needed
**two** SDRAM accesses (lower + upper half) – and byte-precise writing even a
**read-modify-write** (first read, change byte, write back = up to four accesses).
The 32-bit controller (M9b.2) turns one CPU access into **exactly one** SDRAM
access and handles byte-precise writing via DQM in one go. That halves to quarters
the access time – a big gain, which incidentally simplifies the logic (the 32↔16
bridge is eliminated entirely).

## V3.7 Summary

- SDRAM timing consists of **minimum wait times** (T_RCD, CL, T_RP, T_RFC); the
  controller counts them off per state.
- A **read access** takes several clocks (ACTIVE → T_RCD → READ → CL → data).
- **Writing** uses **DQM** for byte-precise accesses – without a preceding read.
- The **init sequence** (precharge, 8× refresh, mode register) is mandatory.
- **Refresh** every ~7.8 µs is mandatory and takes priority.
- The **32-bit controller** saves half to three quarters of the accesses compared
  to 16 bits (and the bridge).

---

*Continue with [Deep Dive V4 – An SBI call clock by clock](V4-sbi-aufruf-detail.md).*
