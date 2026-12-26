# V5 – The Trap and Interrupt Path Clock by Clock

[Chapter 10](10-privilegien-csr-traps.md) explained privileges, CSRs and traps in
principle. Here we put the **core's trap machinery into slow motion**:
which CSR gets which value on which clock edge, how the hardware jumps in a controlled way
from an `ecall` or a timer interrupt into the handler – and how
`medeleg`/`mideleg` decide whether the trap lands in M or S mode. Everything directly
tied to `rv32ima_priv_core.v` (milestone M4); every signal, every constant is quoted from
the real source code.

## V5.1 The signals and CSRs we track

For the traces we observe these states, wires and CSRs of the core:

| Signal / CSR | Meaning |
|--------------|---------|
| `priv` | current level: `PRV_M=2'b11`, `PRV_S=2'b01`, `PRV_U=2'b00` |
| `csr_mstatus` | global status (MIE, MPIE, MPP, SIE, SPIE, SPP) |
| `csr_mtvec` / `csr_stvec` | address of the M or S trap handler |
| `csr_mepc` / `csr_sepc` | PC at which the trap interrupted |
| `csr_mcause` / `csr_scause` | cause: `{int, 27'd0, cause}` |
| `csr_mtval` / `csr_stval` | extra info (faulting address/instruction word) |
| `csr_mie` / `csr_mip` | interrupt enable / pending interrupts |
| `csr_medeleg` / `csr_mideleg` | delegation of exceptions / interrupts to S |
| `irq_timer`/`irq_soft`/`irq_ext` | the three interrupt inputs (from CLINT/PLIC) |

The notation is as in [V1](V1-datenpfad-detail.md): each row of a trace table
is **one clock** (one rising edge). "←" marks what is written into
a CSR *on* this edge (nonblocking `<=`).

## V5.2 What is a trap? Exception vs. interrupt

The core knows – like the spec – exactly two kinds of traps, and it marks them in the
top bit of `mcause`. The `apply_trap` logic assembles the code like this:

```verilog
csr_mcause <= {trap_is_int, 27'd0, trap_cause};
```

- **`trap_is_int = 0` → exception.** Synchronous, caused by the running instruction:
  `ecall`, `ebreak`, illegal instruction. It is detected in state `S_EXEC`,
  *while* the instruction is executed.
- **`trap_is_int = 1` → interrupt.** Asynchronous, from outside: timer, software, external.
  It is checked in state `S_FETCH` – *before* the next instruction is fetched.

From this follows an important property of our core: **interrupts are accepted only at
instruction boundaries** (at the start of `S_FETCH`), never in the middle of a
multi-clock instruction like `S_DIV` or `S_LWAIT`. This keeps the logic simple and is
completely permissible for RISC-V.

## V5.3 The `mcause` values from the code

The exception codes are assigned by `S_EXEC` directly when decoding `opcode==7'b1110011`
(SYSTEM) or in the `default` branch. The interrupt codes are supplied by the priority logic
in `irq_num`. Both are literally in the source code:

| `mcause` | int? | Meaning | Source in the code |
|----------|------|---------|--------------------|
| 2 | 0 | illegal instruction | `trap_cause=4'd2; trap_tval=ir;` |
| 3 | 0 | breakpoint (`EBREAK`) | `csr_a==12'h001 → trap_cause=4'd3` |
| 8 | 0 | ECALL from U mode | `(priv==PRV_U)?4'd8` |
| 9 | 0 | ECALL from S mode (→ SBI) | `(priv==PRV_S)?4'd9` |
| 11 | 0 | ECALL from M mode | `(priv==PRV_M)?4'd11` |
| 0x8000_0001 | 1 | Supervisor Software Interrupt (SSI) | `irq_s[1] → irq_num=1` |
| 0x8000_0003 | 1 | Machine Software Interrupt (MSI) | `irq_m[3] → irq_num=3` |
| 0x8000_0005 | 1 | Supervisor Timer Interrupt (STI) | `irq_s[5] → irq_num=5` |
| 0x8000_0007 | 1 | Machine Timer Interrupt (MTI) | `irq_m[7] → irq_num=7` |
| 0x8000_0009 | 1 | Supervisor External Interrupt (SEI) | `irq_s[9] → irq_num=9` |
| 0x8000_000B | 1 | Machine External Interrupt (MEI) | `irq_m[11] → irq_num=11` |

💡 **Background – why no page fault codes (12/13/15)?** [Chapter 10](10-privilegien-csr-traps.md)
mentions page faults, but this core (M4) has **no MMU yet** – the addresses are
physical (comment line 5). The codes 12/13/15 only arrive with the Sv32 MMU in M5.
In M4 they simply do not exist; `trap_cause` here is `[3:0]`, so 4 bits wide.

⚠️ **Trap – the `ecall` encoding depends on the privilege.** The same instruction `ecall`
produces 8, 9 or 11 depending on the level. The core does not re-read the instruction for this,
but only `priv`:

```verilog
12'h000: begin trap_req=1'b1;   // ECALL
    trap_cause = (priv==PRV_M)?4'd11:(priv==PRV_S)?4'd9:4'd8; end
```

This is the wire to the SBI: Linux runs in S, its `ecall` becomes `mcause=9`, and
exactly on that the firmware branches ([V4](V4-sbi-aufruf-detail.md)).

## V5.4 The involved CSRs and their bit positions

The trap logic always touches the same bits in `mstatus`. The core uses the
standard positions (hard-coded as an index in `ms_n[...]`):

| Bit | Name | Role in the trap |
|-----|------|------------------|
| `mstatus[1]` | SIE | global S interrupt enable |
| `mstatus[3]` | MIE | global M interrupt enable |
| `mstatus[5]` | SPIE | saved SIE |
| `mstatus[7]` | MPIE | saved MIE |
| `mstatus[8]` | SPP | previous level on an S trap (1 bit: 0=U, 1=S) |
| `mstatus[12:11]` | MPP | previous level on an M trap (2 bits) |

And the core mirrors the three interrupt wires into the standard `mip` bits
(MSIP=3, MTIP=7, MEIP=11) before anything at all is evaluated:

```verilog
// mip: externe IRQ-Leitungen in die Standard-Bits spiegeln (MTIP7,MSIP3,MEIP11)
wire [31:0] mip_live = (csr_mip & ~32'h00000888)
                     | (irq_soft  ? 32'h00000008 : 0)
                     | (irq_timer ? 32'h00000080 : 0)
                     | (irq_ext   ? 32'h00000800 : 0);
```

📐 **The mask `32'h00000888`** is `MEIP|MTIP|MSIP` = bit 11 + bit 7 + bit 3.
`mip_live` takes these three bits **not** from the stored `csr_mip`, but
*live* from the hardware wires; all other `mip` bits remain the ones set by software
(e.g. the Supervisor Timer bit STIP that the SBI sets itself – see
[V4.7](V4-sbi-aufruf-detail.md) and K5/[16-sbi](16-sbi.md)).

## V5.5 Trap entry clock by clock – `ecall` from S mode

We follow the same `ecall` that [V4](V4-sbi-aufruf-detail.md) starts with –
this time from the view of the **hardware CSRs**. `medeleg` is 0 (ECALL is never
delegated), so the trap goes to M.

| Clock | state | Action |
|-------|-------|--------|
| 1 | FETCH | request `ecall` word (no interrupt pending) |
| 2 | FWAIT | word arrived → `ir` |
| 3 | EXEC | SYSTEM detected, `csr_a==12'h000`: `trap_req=1`, `trap_cause=9` (priv=S), `trap_epc=pc` |
| 3 | EXEC | `apply_trap`: `deleg=0` → M branch fires (see below) |
| 4 | FETCH | `pc` points to `mtvec` – first handler instruction is fetched |

What `apply_trap` writes into the CSRs on the edge of clock 3 is the heart of the
whole thing (M branch, without delegation):

```verilog
end else begin                                 // -> M-Mode
    csr_mepc   <= trap_epc;                     // Rücksprungziel
    csr_mcause <= {trap_is_int, 27'd0, trap_cause};
    csr_mtval  <= trap_tval;
    ms_n = csr_mstatus;
    ms_n[7]    = ms_n[3];     // MPIE <- MIE   (alten Freigabe-Zustand retten)
    ms_n[3]    = 1'b0;        // MIE  <- 0     (Interrupts aus im Handler)
    ms_n[12:11]= priv;        // MPP  <- vorheriger Priv (hier S)
    csr_mstatus <= ms_n;
    priv <= PRV_M;                              // Ebene hoch nach M
    pc <= {csr_mtvec[31:2], 2'b00};             // Sprung zum Handler
end
```

Everything in **one** edge:

| CSR/register | before | after |
|--------------|--------|-------|
| `mepc` | – | address of the `ecall` |
| `mcause` | – | 0x0000_0009 (int=0, cause=9) |
| `mtval` | – | 0 (no extra value on ECALL) |
| `mstatus.MPIE` | = old MIE | saved |
| `mstatus.MIE` | 1 | **0** |
| `mstatus.MPP` | – | `PRV_S` (11←S) |
| `priv` | S | **M** |
| `pc` | `ecall` address | `mtvec` (aligned to 4: `[31:2],2'b00`) |

🔧 **Detail – `{csr_mtvec[31:2], 2'b00}`.** The core always jumps *directly* (mode
0): it cuts off the lower 2 bits of `mtvec` and takes the base address. The
vector mode (each cause its own address) it does not implement – the handler
decodes `mcause` itself in software, just like the trampoline in [V4](V4-sbi-aufruf-detail.md).

```mermaid
sequenceDiagram
    participant C as Code (S mode)
    participant EX as S_EXEC (decode)
    participant AT as apply_trap (HW)
    participant H as Handler (mtvec, M)
    C->>EX: ecall reaches EXEC
    EX->>EX: trap_req=1, trap_cause=9, trap_epc=pc
    EX->>AT: apply_trap (deleg=0)
    AT->>AT: mepc<-pc, mcause<-9, MPIE<-MIE, MIE<-0, MPP<-S
    AT->>H: priv<-M, pc<-mtvec
    H->>H: next FETCH reads first handler instruction
```

## V5.6 Return with `mret` – clock by clock

The handler ends with `mret`. The core detects this in `S_EXEC` (`csr_a==12'h302`,
`do_mret=1`) and reverses the save from V5.5 exactly:

```verilog
end else if (do_mret) begin
    ms_n = csr_mstatus;
    priv <= ms_n[12:11];      // priv <- MPP   (zurück nach S)
    ms_n[3] = ms_n[7];        // MIE  <- MPIE  (Freigabe wiederherstellen)
    ms_n[7] = 1'b1;           // MPIE <- 1
    ms_n[12:11] = PRV_U;      // MPP  <- U     (Spec: niedrigste Ebene)
    csr_mstatus <= ms_n; pc <= csr_mepc; state <= S_FETCH;
end
```

| Register | Action on `mret` |
|----------|------------------|
| `priv` | ← `MPP` (here S again) |
| `mstatus.MIE` | ← `MPIE` (the enable valid before the trap) |
| `mstatus.MPIE` | ← 1 |
| `mstatus.MPP` | ← `PRV_U` (reset) |
| `pc` | ← `mepc` |

💡 **Why `MPP <- U`?** This is no coincidence, but the RISC-V spec: after `mret`
the MPP field is set to the lowest supported level. This way the handler
cannot accidentally leave too high a "previous level" standing, which a later
error could exploit. Note: `mret` does *not* itself advance `mepc` by 4 –
the handler must do that (in [V4.5](V4-sbi-aufruf-detail.md) the `addi t1,t1,4` before
the `mret`), otherwise the `ecall` would be repeated endlessly.

`sret` is the S variant and works only with the S bits (`SPP` is 1 bit wide,
hence `{1'b0, ms_n[8]}`):

```verilog
end else if (do_sret) begin
    ms_n = csr_mstatus;
    priv <= {1'b0, ms_n[8]};  // priv <- SPP (0=U, 1=S)
    ms_n[1] = ms_n[5];        // SIE  <- SPIE
    ms_n[5] = 1'b1;           // SPIE <- 1
    ms_n[8] = 1'b0;           // SPP  <- U
    csr_mstatus <= ms_n; pc <= csr_sepc; state <= S_FETCH;
end
```

This is the return that the **Linux kernel** itself uses when it returns from its
own S handler to U (back into the user program) or back to S – entirely
without troubling the SBI. This is only possible through delegation (V5.8).

## V5.7 The interrupt path clock by clock

Now the asynchronous case. A timer fires: `irq_timer=1`. The core evaluates this only
at the start of `S_FETCH`. The decision chain is pure combinational logic:

```verilog
wire gie_m = csr_mstatus[3];   // MIE
wire gie_s = csr_mstatus[1];   // SIE
wire [31:0] irq_act = mip_live & csr_mie;   // anstehend UND freigegeben
wire m_ints_on = (priv < PRV_M) || (priv==PRV_M && gie_m);
wire [31:0] irq_m = irq_act & ~csr_mideleg;  // nicht delegiert -> M
wire [31:0] irq_s = irq_act &  csr_mideleg;  // delegiert       -> S
wire s_ints_on = (priv < PRV_S) || (priv==PRV_S && gie_s);
wire take_irq_m = m_ints_on && (irq_m != 0);
wire take_irq_s = s_ints_on && (priv <= PRV_S) && (irq_s != 0);
wire take_irq   = take_irq_m || take_irq_s;
```

Four conditions must hold before `take_irq` becomes true:

1. **pending:** bit set in `mip_live` (the wire `irq_timer` → bit 7).
2. **enabled:** the same bit in `csr_mie` (`irq_act = mip_live & mie`).
3. **globally allowed:** for M interrupts `m_ints_on` – either the core runs under
   M (`priv<M`), or it is in M with `MIE` set. (For S analogously `s_ints_on`.)
4. **target level matches:** M interrupts (not delegated) always; S interrupts only if
   `priv <= PRV_S`.

💡 **The "higher privilege ⇒ always on" rule.** `(priv < PRV_M)` means: if
S or U code is currently running, **machine interrupts are always armed**, regardless of what `MIE` says.
`MIE` only holds back *while the core itself sits in M*. The spec requires exactly
this – a low-privileged context may never suppress an M interrupt.

### Priority

If more than one interrupt is pending, `irq_num` selects by a fixed rank order – machine
before supervisor, external before software before timer:

```verilog
always @* begin   // Prioritaet: MEI,MSI,MTI,SEI,SSI,STI
    if      (irq_m[11]) irq_num=11; else if (irq_m[3]) irq_num=3; else if (irq_m[7]) irq_num=7;
    else if (irq_s[9])  irq_num=9;  else if (irq_s[1]) irq_num=1; else if (irq_s[5]) irq_num=5;
    else irq_num=0;
end
wire irq_to_s = take_irq_s && !take_irq_m;
```

### The entry (own mini-sequence in `S_FETCH`)

Unlike exceptions, the interrupt is **not** handled via `apply_trap`,
but inline in `S_FETCH` – because `apply_trap` would need the `trap_*` variables, which
here (nonblocking) would not yet be valid. The core therefore pulls the values directly from
the wires:

```verilog
if (take_irq) begin
    ...
    deleg = irq_to_s;
    if (deleg) begin
        csr_sepc<=pc; csr_scause<={1'b1,27'd0,irq_num}; csr_stval<=0;
        ms_n=csr_mstatus; ms_n[5]=ms_n[1]; ms_n[1]=0; ms_n[8]=priv[0];
        csr_mstatus<=ms_n; priv<=PRV_S; pc<={csr_stvec[31:2],2'b00};
    end else begin
        csr_mepc<=pc; csr_mcause<={1'b1,27'd0,irq_num}; csr_mtval<=0;
        ms_n=csr_mstatus; ms_n[7]=ms_n[3]; ms_n[3]=0; ms_n[12:11]=priv;
        csr_mstatus<=ms_n; priv<=PRV_M; pc<={csr_mtvec[31:2],2'b00};
    end
    state <= S_FETCH;
end
```

Trace for `irq_timer` (machine timer, not delegated, core runs in M with MIE=1):

| Clock | state | Action |
|-------|-------|--------|
| n | FETCH | `take_irq=1`, `irq_num=7`, `irq_to_s=0` → M branch |
| n | FETCH | `mepc←pc`, `mcause←0x8000_0007`, MPIE←MIE, MIE←0, MPP←M; `priv←M`; `pc←mtvec` |
| n+1 | FETCH | again `S_FETCH`, now `take_irq=0` (MIE=0) → fetches first handler instruction |

⚠️ **Trap – `trap_epc` here is the *current* `pc`, not `pc+4`.** On an
interrupt no instruction has been executed yet (we are at the start of `S_FETCH`), so
the return target is the instruction that *would just* have been fetched – `mepc<=pc`.
On `ecall`, by contrast, the handler must increase `mepc` by 4, otherwise there would be an
infinite loop (V5.6). The difference: synchronous "behind the instruction", asynchronous "before
the instruction".

## V5.8 Delegation: trap to S instead of M

Normally every trap lands in M. For Linux it would be ruinous if every
timer tick and every (later) page fault first had to go through the M firmware. That is why
delegation exists. For **exceptions** `apply_trap` decides like this:

```verilog
deleg = (priv < PRV_M) &&
        (trap_is_int ? csr_mideleg[trap_cause] : csr_medeleg[trap_cause]);
```

For **interrupts** it is `irq_to_s = take_irq_s && !take_irq_m` (V5.7). Both
bring together the same condition:

- Delegation happens **only if the core runs below M** (`priv < PRV_M`). A
  trap that hits M itself always stays in M – M delegates nothing down to itself.
- The matching bit must be set in the delegation CSR: `medeleg[cause]` (exception) or
  `mideleg[cause]` (interrupt).

```mermaid
stateDiagram-v2
    [*] --> Trap: exception or interrupt
    Trap --> CheckPriv: delegatable?
    CheckPriv --> ToM: priv == M
    CheckPriv --> CheckBit: priv less than M
    CheckBit --> ToS: medeleg/mideleg bit = 1
    CheckBit --> ToM: bit = 0
    ToM: mepc,mcause,mtval; MPIE←MIE; MIE←0; MPP←priv; pc←mtvec; priv=M
    ToS: sepc,scause,stval; SPIE←SIE; SIE←0; SPP←priv0; pc←stvec; priv=S
    ToM --> [*]
    ToS --> [*]
```

The S branch of `apply_trap` is the mirror image of the M branch, only with the S bits:

```verilog
if (deleg) begin                               // -> S-Mode
    csr_sepc   <= trap_epc;
    csr_scause <= {trap_is_int, 27'd0, trap_cause};
    csr_stval  <= trap_tval;
    ms_n = csr_mstatus;
    ms_n[5] = ms_n[1];        // SPIE <- SIE
    ms_n[1] = 1'b0;           // SIE  <- 0
    ms_n[8] = priv[0];        // SPP  <- vorheriger Priv (0=U, 1=S)
    csr_mstatus <= ms_n;
    priv <= PRV_S;
    pc <= {csr_stvec[31:2], 2'b00};
end
```

💡 **Why Linux needs this.** With a delegated Supervisor Timer interrupt
(`mideleg[5]`) the Linux scheduler gets its tick *directly* in `stvec`, without a
detour via the SBI – the kernel returns with `sret` (V5.6) itself. The SBI sets
the delegation once at boot; after that the scheduler clock runs practically
hardware-fast ([16-sbi](16-sbi.md), K5). **Not** delegatable is `ECALL from S`
(code 9): the core only delegates while `priv < PRV_M`, but keeps `medeleg[9]`
at 0 anyway – this trap *must* go to the SBI in M (otherwise the kernel would call itself).
That is why 9 is the reliable wire to the firmware ([V4](V4-sbi-aufruf-detail.md)).

## V5.9 The masked S views: sstatus, sie, sip

S mode may not see or change all M bits. `sstatus`, `sie`, `sip` are therefore
**not separate registers**, but masked windows onto `mstatus`/`mie`/`mip`. The
masks are given as constants in the code:

```verilog
localparam [31:0] SSTAT_MASK = 32'h000C0122; // MXR19,SUM18,SPP8,SPIE5,SIE1
localparam [31:0] SI_MASK    = 32'h00000222; // SEIP/SEIE9, STIP/STIE5, SSIP/SSIE1
```

On **reading**, it is simply masked out:

```verilog
12'h100: csr_rdata = csr_mstatus & SSTAT_MASK;   // sstatus
12'h104: csr_rdata = csr_mie & SI_MASK;          // sie
12'h144: csr_rdata = mip_live & SI_MASK;         // sip (aus der LIVE-Sicht!)
```

On **writing**, only the mask bits are let through, the rest of `mstatus`
stays untouched (read-modify-write in hardware):

```verilog
12'h100: csr_mstatus <= (csr_mstatus & ~SSTAT_MASK) | (csr_wval & SSTAT_MASK);
12'h104: csr_mie     <= (csr_mie & ~SI_MASK)        | (csr_wval & SI_MASK);
```

📐 **The bit arithmetic for `SI_MASK = 0x222`.** These are bits 1, 5 and 9:
`2^1 + 2^5 + 2^9 = 2 + 32 + 512 = 0x222`. Exactly the three S interrupt pairs
(SSI=1, STI=5, SEI=9). This way the kernel sees its delegated interrupts via `sip`,
but never the pure machine bits (MSIP=3, MTIP=7, MEIP=11) – those belong to M. That
`sip` is read via `mip_live & SI_MASK` means: the kernel also sees there the
Supervisor Timer bit that the SBI sets after a delegated timer
([V4.7](V4-sbi-aufruf-detail.md)).

## V5.10 Two typical paths at a glance

| Event | `priv` before | int? | cause | delegated? | lands in | return |
|-------|---------------|------|-------|-----------|----------|--------|
| `ecall` (Linux SBI call) | S | 0 | 9 | no (never) | M (`mtvec`) | `mret` |
| illegal instruction in U | U | 0 | 2 | if `medeleg[2]` | S or M | `sret`/`mret` |
| machine timer | M | 1 | 7 | no | M (`mtvec`) | `mret` |
| supervisor timer | S | 1 | 5 | if `mideleg[5]` | S (`stvec`) | `sret` |

All four go through the same machinery: determine the cause → delegate or
not → save `*epc/*cause/*tval` → `*PIE←*IE`, `*IE←0`, previous level into `*PP` →
`pc` to `*tvec` → switch level. The return reverses exactly that again.

## V5.11 Summary

- The core knows **exceptions** (synchronous, in `S_EXEC`) and **interrupts**
  (asynchronous, at the start of `S_FETCH`); the top `mcause` bit distinguishes them.
- **Trap entry** (`apply_trap` or the IRQ mini-sequence) saves, in *one*
  edge, `*epc/*cause/*tval`, rescues `*IE` into `*PIE`, blocks `*IE`, stores the
  previous level in `*PP` and jumps to `*tvec`.
- **`mret`/`sret`** restore `*IE` from `*PIE`, reset `*PP` to U
  and jump to `*epc`.
- The **interrupt path** requires four conditions (pending, enabled, globally
  allowed, level matches); `mip_live` mirrors `irq_timer/soft/ext` into MTIP/MSIP/MEIP
  (mask `0x888`), the priority is M before S.
- **Delegation** (`medeleg`/`mideleg`) routes a trap to S – only if
  `priv < M` and the bit is set. This gives the Linux scheduler its timer
  directly; `ECALL from S` (9) always stays with the SBI in M.
- **sstatus/sie/sip** are masked views (`SSTAT_MASK=0x000C0122`,
  `SI_MASK=0x222`) – the kernel sees only its bits.

---

*See also [Chapter 10 – Privileges, CSRs & Traps](10-privilegien-csr-traps.md)
for the principle and [Deep Dive V4 – An SBI Call Clock by Clock](V4-sbi-aufruf-detail.md)
for the software side of the same path.*
