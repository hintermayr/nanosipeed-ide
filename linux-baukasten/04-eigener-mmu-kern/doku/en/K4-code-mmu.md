# K4 – The Sv32 MMU in Code

[Chapter 11](11-mmu-sv32.md) explained the Sv32 MMU in principle, [Deep Dive
V2](V2-mmu-walk-beispiel.md) worked through a walk with real hex numbers.
This chapter is the **code walkthrough**: we go line by line through the
MMU part of `rv32ima_mmu_core.v` – the real source file that implements
milestone M5. All signal names, states and constants here come *verbatim* from
that file; nothing is invented.

The structure follows K1 ([RV32I base core](K1-code-rv32i.md)): first the context, then
the real code excerpts, sensibly shortened with `...`.

## K4.1 What the MMU Does and Where It Sits in the Data Path

The core from K1 put every address **physically** onto the memory bus: `mem_addr <=
pc` on fetch, `mem_addr <= addr_ls` on load/store. The MMU slides in exactly
*between* this request (virtual address) and the bus (physical address). The
module header is the same PicoRV32 bus as always, plus three interrupt lines:

```verilog
module rv32ima_mmu_core (
    input  wire        clk,
    input  wire        resetn,
    output reg         mem_valid,
    output reg         mem_instr,
    output reg  [31:0] mem_addr,
    ...
    input  wire        irq_timer,
    input  wire        irq_soft,
    input  wire        irq_ext
);
```

The translation does not happen as a separate block "next to" the CPU, but **in the middle
of the state machine**: where the base core jumped directly into `S_FWAIT`/`S_LWAIT`/`S_SWAIT`,
the MMU core, when translation is active, first inserts a **page-table walk**
in between. The walker uses the same single memory bus as everything else – it has
no port of its own. That is the key to understanding: every PTE read is
a completely ordinary `mem_addr/mem_valid/mem_ready` handshake, just on the
page tables instead of the payload data.

> 💡 **Background.** Because there is only one bus, the MMU is *sequential* by nature:
> first read the root entry, then (if needed) the second entry, then (if needed)
> write back A/D, and only then the actual access. Hence the many new
> states – see K4.4.

## K4.2 The `satp` Register: Switch and Root Pointer

The Supervisor Address Translation and Protection register `satp` is CSR `0x180`.
It is read and written like any other CSR:

```verilog
// from the CSR read block:
12'h180: csr_rdata=csr_satp;
// from write_csr:
12'h180: csr_satp<=csr_wval;    default: ;
```

In Sv32, `satp` has this format: bit 31 is **MODE** (0 = "bare", no
translation; 1 = Sv32 on), the lower bits are the **PPN** of the root table. The
code picks off exactly these two parts:

```verilog
wire        trans_i = csr_satp[31] && (priv != PRV_M);
wire        trans_d = csr_satp[31] && (eff_d != PRV_M);
```

So translation happens **only** if `satp[31]` is set *and* the effective privilege
is below M-mode. There are two separate flags:

- **`trans_i`** – applies to instruction fetch. The running privilege
  `priv` is what counts.
- **`trans_d`** – applies to data accesses (load/store/AMO). The
  *effective* data privilege `eff_d` counts, not necessarily `priv`:

```verilog
wire        mprv   = csr_mstatus[17];
wire [1:0]  eff_d  = mprv ? csr_mstatus[12:11] : priv;
```

If **MPRV** (`mstatus[17]`) is set, data accesses run with the privilege stored in **MPP**
(`mstatus[12:11]`) – this lets M-mode firmware perform accesses "as
S/U-mode". MPRV does not apply to fetch; hence the separation `trans_i`/
`trans_d`.

> ⚠️ **Trap.** M-mode never translates (`priv != PRV_M` is then false). Our SBI
> thus runs physically, the Linux kernel in S-mode with the MMU switched on. If you
> "forget" in M-mode that `satp` has no effect there, you will search for a long time for
> a bug that is none.

## K4.3 The Way to the Root: `pte1_addr`

Once it is settled that translation takes place, the MMU needs the address of the **root entry**.
That is the root base (from `satp`) plus VPN[1]·4:

```verilog
function [31:0] pte1_addr(input [31:0] va);
    pte1_addr = {csr_satp[19:0],12'b0} + {20'b0, va[31:22], 2'b0};
endfunction
```

Read this slowly, it contains all of the address arithmetic:

- `{csr_satp[19:0],12'b0}` – the PPN of the root table, shifted left by 12 bits
  = physical byte base of the table (every page is 4 KB = 2¹²).
- `va[31:22]` – these are the **upper 10 bits** of the virtual address: **VPN[1]**.
- `{..., va[31:22], 2'b0}` – VPN[1] shifted left by 2 = VPN[1]·4, because every PTE is
  **4 bytes** in size.

That is exactly the calculation from [V2.4](V2-mmu-walk-beispiel.md) (`root base +
VPN[1]*4`), just in Verilog. The address split looks like this:

📐 **Diagram – decomposition of the virtual address (Sv32):**

```mermaid
graph LR
    subgraph VA["virtual address va[31:0]"]
        direction LR
        A["va[31:22]<br/>VPN[1] (10 bits)"]
        B["va[21:12]<br/>VPN[0] (10 bits)"]
        C["va[11:0]<br/>offset (12 bits)"]
    end
    A -->|"index into root table<br/>pte1_addr: va[31:22]·4"| L1["level 1 (root)"]
    B -->|"index into 2nd table<br/>va[21:12]·4"| L2["level 0 (leaf)"]
    C -->|"unchanged"| PA["physical address"]
```

The MMU never touches the offset `va[11:0]` – it lands 1:1 in the physical
address. You see exactly this later in the `pa` expressions (`tr_va[11:0]` and
`tr_va[21:0]`).

## K4.4 The Walker as a State Machine

The base core knew `S_FETCH, S_FWAIT, S_EXEC, S_LWAIT, S_SWAIT`. The MMU core
extends the FSM; the new states for the walk are:

```verilog
localparam S_FETCH=0, S_FWAIT=1, S_EXEC=2, S_LWAIT=3, S_SWAIT=4, S_DIV=5,
           S_AMO_LD=6, S_AMO_ST=7, S_SC_ST=8, S_TR_L1W=9, S_TR_L2W=10, S_TR_AD=11;
```

Three of them belong to the MMU:

| State | Meaning |
|---------|-----------|
| `S_TR_L1W` | wait for the **level-1 PTE** (root entry) |
| `S_TR_L2W` | wait for the **level-0 PTE** (leaf entry of the 2nd table) |
| `S_TR_AD` | wait for the **write-back** of the A/D bits |

Entry into the walk occurs from `S_FETCH` (for instructions) and from `S_EXEC` (for
data). In both cases the root address is applied and the state changes to
`S_TR_L1W`. Example fetch:

```verilog
end else if (trans_i) begin
    tr_va<=pc; tr_after<=TA_FETCH; tr_acc<=2'd0; tr_eff<=priv;
    tr_leafaddr<=pte1_addr(pc);
    mem_valid<=1; mem_instr<=0; mem_addr<=pte1_addr(pc); mem_wstrb<=0; state<=S_TR_L1W;
end else begin
    mem_valid<=1; mem_instr<=1; mem_addr<=pc; mem_wstrb<=0; state<=S_FWAIT;
end
```

Note: `mem_instr<=0` – the PTE read is *not* an instruction fetch, but a
data access to the table (this matters later for caches/debug). Only the
"real" fetch sets `mem_instr<=1`.

Before the walk, the FSM records in helper registers what is to happen *after* the walk:

```verilog
reg [31:0] tr_va; reg [2:0] tr_after; reg [1:0] tr_acc,tr_eff;
reg [31:0] tr_leafaddr, tr_pa_reg;
localparam TA_FETCH=0,TA_LOAD=1,TA_STORE=2,TA_AMO=3,TA_SC=4;
```

- `tr_va` – the virtual address to be translated (remember it, because `pc`/`addr_ls` might
  change and we need it as `stval` on a fault).
- `tr_after` – what comes next after a successful translation (`TA_FETCH`, `TA_LOAD`,
  `TA_STORE`, `TA_AMO`, `TA_SC`).
- `tr_acc` – the access type: **0 = fetch, 1 = load, 2 = store** (controls the
  permission check and the fault code).
- `tr_eff` – the effective privilege for the permission check.
- `tr_leafaddr` – address of the current PTE (for the A/D write-back).

📐 **Diagram – the walk as a state machine (real state names):**

```mermaid
stateDiagram-v2
    [*] --> S_FETCH
    S_FETCH --> S_TR_L1W: trans_i & no IRQ\n(mem_addr = pte1_addr(pc))
    S_FETCH --> S_FWAIT: no translation
    S_EXEC --> S_TR_L1W: trans_d (load/store/AMO/SC)
    S_EXEC --> S_LWAIT: load without translation
    S_EXEC --> S_SWAIT: store without translation

    S_TR_L1W --> S_TR_L2W: PTE = pointer\n(read next level)
    S_TR_L1W --> dispatch: PTE = leaf (4 MB)\npermissions ok, A/D ok
    S_TR_L1W --> S_TR_AD: leaf, but A/D missing
    S_TR_L1W --> fault: invalid / misaligned / permissions

    S_TR_L2W --> dispatch: PTE = leaf (4 KB)\npermissions ok, A/D ok
    S_TR_L2W --> S_TR_AD: leaf, but A/D missing
    S_TR_L2W --> fault: invalid / not a leaf / permissions

    S_TR_AD --> dispatch: A/D written back

    dispatch --> S_FWAIT: TA_FETCH
    dispatch --> S_LWAIT: TA_LOAD
    dispatch --> S_SWAIT: TA_STORE
    fault --> S_FETCH: page-fault trap (mcause 12/13/15)
```

"dispatch" and "fault" are not real states, but the tasks
`do_dispatch` and `page_fault` – they lead to the real states drawn in.
The AMO/SC paths (`TA_AMO`→`S_AMO_LD`, `TA_SC`→`S_SC_ST`) are omitted
for clarity.

## K4.5 Reading Level 1: Pointer, Leaf or Fault?

Now the centerpiece. In `S_TR_L1W` the root PTE is on `mem_rdata`:

```verilog
S_TR_L1W: if (mem_ready) begin
    mem_valid<=1'b0;
    if (!mem_rdata[0] || (mem_rdata[2] && !mem_rdata[1]))
        page_fault(tr_acc, tr_va);
    else if (mem_rdata[1] || mem_rdata[3]) begin           // leaf (4 MB superpage)
        if (mem_rdata[19:10] != 10'd0) page_fault(tr_acc, tr_va);  // misaligned
        else leaf_finish(mem_rdata, tr_leafaddr, {mem_rdata[29:20], tr_va[21:0]});
    end else begin                                          // pointer -> level 0
        tr_leafaddr <= {mem_rdata[29:10],12'b0} + {20'b0, tr_va[21:12], 2'b0};
        mem_valid<=1; mem_instr<=0; mem_wstrb<=0;
        mem_addr<= {mem_rdata[29:10],12'b0} + {20'b0, tr_va[21:12], 2'b0};
        state<=S_TR_L2W;
    end
end
```

The order of checks is exactly that of the RISC-V specification:

1. **Valid?** `mem_rdata[0]` is the **V bit**. If it is 0 → page fault. In addition,
   the reserved combination **W=1, R=0** counts as invalid: `mem_rdata[2] &&
   !mem_rdata[1]` (bit 2 = W, bit 1 = R).
2. **Leaf or pointer?** A **leaf** has at least R or X set:
   `mem_rdata[1] || mem_rdata[3]` (bit 1 = R, bit 3 = X). Otherwise it is a **pointer**
   to the next table.
3. For a **leaf at level 1** a **4 MB megapage** results. Then PPN[0] must be
   zero, otherwise the megapage is misaligned: `mem_rdata[19:10] != 10'd0`
   → page fault (misaligned superpage).

The physical address of a **4 MB megapage** is composed like this:

```verilog
{mem_rdata[29:20], tr_va[21:0]}
```

PPN[1] (bits 29:20 of the PTE) forms the upper 10 bits, the **lower 22 bits come
unchanged from the virtual address** (`tr_va[21:0]` = VPN[0] + offset). That is
the "megapage shortcut" from [V2.8](V2-mmu-walk-beispiel.md).

If the entry is a **pointer**, the code computes the address of the level-0 PTE –
the same arithmetic as `pte1_addr`, only with the PTE's PPN as the base and `tr_va[21:12]`
(= VPN[0]) as the index:

```verilog
{mem_rdata[29:10],12'b0} + {20'b0, tr_va[21:12], 2'b0}
```

`mem_rdata[29:10]` are the **20 PPN bits** of the PTE. `tr_va[21:12]` is VPN[0], ·4
for the 4-byte entries.

## K4.6 Reading Level 0: Only Leaf Allowed Now

In `S_TR_L2W` the leaf PTE is on `mem_rdata`. On the second (last) level
the entry *must* be a leaf – another pointer would be invalid:

```verilog
S_TR_L2W: if (mem_ready) begin
    mem_valid<=1'b0;
    if (!mem_rdata[0] || (mem_rdata[2] && !mem_rdata[1]) || !(mem_rdata[1]||mem_rdata[3]))
        page_fault(tr_acc, tr_va);
    else leaf_finish(mem_rdata, tr_leafaddr, {mem_rdata[29:10], tr_va[11:0]});
end
```

The same V and W/R checks as on level 1, plus the new condition
`!(mem_rdata[1]||mem_rdata[3])`: if neither R nor X is set (i.e. a pointer instead of a
leaf), there is no room left for a third level → **page fault**.

The physical address of the **4 KB page**:

```verilog
{mem_rdata[29:10], tr_va[11:0]}
```

The full 20 PPN bits from the PTE plus the **lower 12 bits** of the virtual address
(`tr_va[11:0]` = the unchanged offset). Exactly the result from
[V2.6](V2-mmu-walk-beispiel.md): `0x137000 | 0x234`.

The difference between 4 MB and 4 KB lies solely in *how many lower bits* are taken
from the VA – 22 bits for the megapage, 12 bits for the normal page:

| Page type | found in | PPN from PTE | offset from VA | physical address |
|-----------|-------------|-------------|---------------|-------------------|
| 4 MB megapage | `S_TR_L1W` (leaf) | `pte[29:20]` | `tr_va[21:0]` (22 bits) | `{pte[29:20], tr_va[21:0]}` |
| 4 KB page | `S_TR_L2W` (leaf) | `pte[29:10]` | `tr_va[11:0]` (12 bits) | `{pte[29:10], tr_va[11:0]}` |

## K4.7 The Layout of a PTE in Code

From the bit accesses above the PTE format can be reconstructed completely –
it is defined nowhere as a "struct", but lives in these `mem_rdata[...]`
indices:

| Bit(s) | Name | in the code |
|--------|------|---------|
| 0 | **V** – Valid | `mem_rdata[0]`, `!pte[0]` → fault |
| 1 | **R** – Read | `mem_rdata[1]`, part of leaf detection |
| 2 | **W** – Write | `mem_rdata[2]`, `pte[2]` for store permission |
| 3 | **X** – eXecute | `mem_rdata[3]`, `pte[3]` for fetch permission |
| 4 | **U** – User | `pte[4]` in `perm_ok` |
| 6 | **A** – Accessed | `pte[6]` – A/D write-back |
| 7 | **D** – Dirty | `pte[7]` – A/D write-back |
| 10..29 | **PPN** | `mem_rdata[29:10]` (4 KB), `[29:20]` (4 MB) |

The order of checks at a leaf is summarized by the task `leaf_finish`:

```verilog
task leaf_finish(input [31:0] pte, input [31:0] pteaddr, input [31:0] pa); begin
    if (!perm_ok(pte, tr_acc, tr_eff)) page_fault(tr_acc, tr_va);
    else if (!pte[6] || (tr_acc==2'd2 && !pte[7])) begin   // set A/D -> write back
        mem_valid<=1; mem_instr<=0; mem_addr<=pteaddr; mem_wstrb<=4'hF;
        mem_wdata<= pte | 32'h40 | ((tr_acc==2'd2)?32'h80:32'h0);
        tr_pa_reg<=pa; state<=S_TR_AD;
    end else do_dispatch(pa);
end endtask
```

First **permissions** (`perm_ok`), then **A/D** (`pte[6]`/`pte[7]`), then **dispatch**.
The order matters: whoever has no access right gets a fault *before*
A/D would even be touched.

## K4.8 Permission Check: R/W/X, U, SUM and MXR

The permission check is a function of its own. It is dense, but complete:

```verilog
function perm_ok(input [31:0] pte, input [1:0] acc, input [1:0] ep);
    reg base, u;
    begin
        u = pte[4];
        base = (acc==2'd0)? pte[3] : (acc==2'd2)? pte[2] : (pte[1] | (csr_mstatus[19]&pte[3]));
        if (ep==PRV_U)      perm_ok = base & u;
        else if (ep==PRV_S) perm_ok = u ? (base & (acc!=2'd0) & csr_mstatus[18]) : base;
        else                perm_ok = base;  // M (reachable only with MPRV)
    end
endfunction
```

Step 1 – the matching base permission per access type (`acc`):

- **Fetch** (`acc==0`): needs **X** → `pte[3]`.
- **Store** (`acc==2`): needs **W** → `pte[2]`.
- **Load** (`acc==1`, otherwise): needs **R** → `pte[1]`, **or** – if **MXR**
  (`csr_mstatus[19]`) is set – **X** suffices: `pte[1] | (csr_mstatus[19]&pte[3])`.
  MXR = "make executable readable": execute-only pages may then be read as well.

Step 2 – the privilege (`ep`, the effective `tr_eff`):

- **U-mode** (`PRV_U`): only if the base permission is there *and* the page is a user page:
  `base & u`.
- **S-mode** (`PRV_S`): depends on the U bit.
  - If it is a **kernel page** (`u==0`): simply `base`.
  - If it is a **user page** (`u==1`): S-mode normally may *not* go there.
    Only if **SUM** (`csr_mstatus[18]`, "permit Supervisor User Memory access")
    is set – and even then **never execute**: `base & (acc!=2'd0) &
    csr_mstatus[18]`. The part `acc!=2'd0` categorically forbids fetch (acc==0) from
    user pages in S-mode; that is the "execute never from S" rule.
- **M-mode**: `base` without further restriction – reachable only via MPRV (see
  K4.2), otherwise there would be no translation at all.

> 💡 **Background.** SUM and MXR are exactly the switches with which the Linux kernel
> accesses user memory in a controlled way (e.g. `copy_from_user`). Without SUM
> every such access would be a fault – which protects the kernel from accidental
> user-pointer dereferences.

## K4.9 When Which Page Fault Arises

If any check fails, the code calls `page_fault(acc, va)`. The task
builds the trap and selects the code based on the access type:

```verilog
task page_fault(input [1:0] acc, input [31:0] va); begin
    trap_is_int=1'b0; trap_tval=va; trap_epc=pc;
    trap_cause = (acc==2'd0)?4'd12:(acc==2'd2)?4'd15:4'd13;
    apply_trap;
end endtask
```

The faulting address (`va`, i.e. `tr_va`) lands as `trap_tval` in `stval`/`mtval`, the
return address `pc` in `sepc`/`mepc`. The cause:

| `acc` | Access type | `mcause`/`scause` | Name (RISC-V) |
|-------|-------------|-------------------|---------------|
| 0 | fetch | **12** | Instruction Page Fault |
| 1 | load | **13** | Load Page Fault |
| 2 | store/AMO/SC | **15** | Store/AMO Page Fault |

These codes arise at several places in the walk – all of them call the same task:

- **Level 1** (`S_TR_L1W`): V=0, reserved combination W=1/R=0, or misaligned
  4 MB megapage (`mem_rdata[19:10] != 0`).
- **Level 0** (`S_TR_L2W`): V=0, W=1/R=0, or not a leaf (R=X=0).
- **`leaf_finish`**: permission violation (`!perm_ok`).

Via `apply_trap`, `medeleg`/`mideleg` decides whether the fault goes to S- or M-mode
(delegation) – this is the same trap logic as for all other exceptions and is
described in [Chapter 10](10-traps-privileg.md).

## K4.10 Writing Back the A/D Bits

Merely checking permissions is not enough for Linux – it wants to know *whether* and *how* a page
was used (for swapping and copy-on-write). For this there are the bits **A** (accessed) and
**D** (dirty). Our MMU sets them in hardware, see `leaf_finish`:

```verilog
else if (!pte[6] || (tr_acc==2'd2 && !pte[7])) begin   // set A/D -> write back
    mem_valid<=1; mem_instr<=0; mem_addr<=pteaddr; mem_wstrb<=4'hF;
    mem_wdata<= pte | 32'h40 | ((tr_acc==2'd2)?32'h80:32'h0);
    tr_pa_reg<=pa; state<=S_TR_AD;
end else do_dispatch(pa);
```

The condition for writing back:

- **A is missing** (`!pte[6]`) – every translated access sets A.
- **or** it is a **store** and **D is missing** (`tr_acc==2'd2 && !pte[7]`) – only
  write accesses set D.

The new PTE word: `pte | 32'h40 | ((tr_acc==2'd2)?32'h80:32'h0)` – `0x40` sets bit
6 (A), `0x80` sets bit 7 (D), and only on a store. It is written to
`pteaddr` (= the remembered `tr_leafaddr`), with the full byte mask `4'hF`.

Then it goes to `S_TR_AD`, which only waits for the write acknowledgment and then starts
the actual access:

```verilog
S_TR_AD: if (mem_ready) begin
    mem_valid<=1'b0; mem_wstrb<=4'b0; do_dispatch(tr_pa_reg);
end
```

`tr_pa_reg` is the previously computed physical address, remembered across the A/D write.
`do_dispatch` finally leads to the real access:

```verilog
task do_dispatch(input [31:0] pa); begin
    case (tr_after)
        TA_FETCH: begin mem_valid<=1;mem_instr<=1;mem_addr<=pa;mem_wstrb<=0; state<=S_FWAIT; end
        TA_LOAD:  begin mem_valid<=1;mem_instr<=0;mem_addr<=pa;mem_wstrb<=0; state<=S_LWAIT; end
        TA_STORE: begin mem_valid<=1;mem_instr<=0;mem_addr<=pa;mem_wdata<=st_wdata;mem_wstrb<=st_wstrb; state<=S_SWAIT; end
        ...
    endcase
end endtask
```

Only *here* is `mem_instr<=1` set again for `TA_FETCH`, and the FSM lands in
the familiar states `S_FWAIT`/`S_LWAIT`/`S_SWAIT` from K1 – as if nothing had
come in between. For the remaining states (decode, ALU, write-back) the
MMU is **completely transparent**: in the end it merely supplies a physical address.

> 🔧 **In practice.** This hardware A/D write-back is a luxury: many simple RISC-V
> cores instead raise a page fault when A/D is missing and leave setting them
> to software. Our core does it itself – a convenience that saves the kernel
> work (and fault-handler code).

## K4.11 PTE Accesses Are Physical – and There Is No TLB

Two properties you can see directly in the code and that have consequences.

**PTE accesses are physical.** When reading the root entry, `mem_addr` goes directly
to `pte1_addr(pc)` – without further translation. The same when following the pointer and when
writing back A/D. The page tables thus live at **physical** addresses in RAM,
and the kernel must lay them out there accordingly. This is Sv32-conformant (the walker
accesses are physical by definition).

**There is no TLB.** Nowhere in the code is a translation cached –
every `S_FETCH` with `trans_i` and every data access with `trans_d` runs the
*complete* walk anew. Consequence:

- A simple `lw` from user mode costs **three memory accesses** instead of one:
  read root PTE, read leaf PTE, read data – plus possibly a fourth for the
  A/D write-back.
- That is slow, but **simple and correct**: no invalidation (`sfence.vma`
  becomes a no-op because nothing is cached), no coherence problems.

For a learning project that is the right choice; a TLB would be the most obvious
later optimization ([Chapter 11.7](11-mmu-sv32.md), [V2.9](V2-mmu-walk-beispiel.md)).

> ⚠️ **Trap.** Because the tables live in physical RAM and the walker reads them raw, they
> must be correctly initialized *before* the first access. If a
> table sits in BSS, which is initially undefined in simulation, the walker "reads"
> random values and produces seemingly causeless faults – see the trap in
> [Chapter 11.8](11-mmu-sv32.md).

## K4.12 The Whole Walk in One Sentence

Summarized, following the code: with `satp[31]=1` and privilege below M, the FSM intercepts
every fetch (`trans_i`) and every data access (`trans_d`), applies the root address
`pte1_addr` (`S_TR_L1W`), reads the PTE, follows a pointer to the second level
(`S_TR_L2W`), checks validity, alignment and permissions (`perm_ok` with
SUM/MXR) at a leaf, writes back A/D if needed (`S_TR_AD`) and only then puts the translated
**physical** address onto the bus via `do_dispatch`. Every violation leads via
`page_fault` to `mcause` 12/13/15 with the faulting address in `tval`. No TLB, every
access runs the full walk.

As with the RV32I core in K1, these are no black boxes – just a few functions,
tasks and three additional states that fit cleanly into the existing FSM.

---

*Continue with [K5 – Code Walkthrough: CLINT & PLIC](K5-code-clint-plic.md). Theory and
a worked example: [Chapter 11](11-mmu-sv32.md) and
[Deep Dive V2](V2-mmu-walk-beispiel.md); the base core: [K1](K1-code-rv32i.md).*
