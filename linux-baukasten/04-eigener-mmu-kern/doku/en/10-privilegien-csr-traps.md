# Chapter 10 – Privileges, CSRs & Traps (M4)

Milestone M4 is the biggest jump toward an operating system. File:
`rv32ima_priv_core.v`. Here the core gets **privilege levels (M/S/U)**,
**control-and-status registers (CSRs)** and **trap logic** – everything a kernel
needs to retain control.

## 10.1 Why privileges? The protection principle

An operating system must be allowed to do more than a user program: it manages memory,
devices, other processes. If every program were allowed to do everything, a bug (or
attack) could take over the whole system. That is why there are **privilege levels**:

```
   M (Machine)     – volle Kontrolle; unsere Firmware (SBI). Das "BIOS".
   S (Supervisor)  – das Betriebssystem (Linux-Kernel).
   U (User)        – Anwendungen; am wenigsten Rechte.
```

The core remembers the current level in a register `priv`. Certain instructions
and CSRs are only allowed at higher levels. A user program that attempts something
forbidden triggers a **trap** – the CPU jumps into the kernel in a controlled way.

## 10.2 CSRs: the control registers

**CSRs** (control-and-status registers) are special registers with 12-bit addresses.
Each level has its set (`m…` for Machine, `s…` for Supervisor). The most important
ones (cf. [Chapter 6](06-riscv-isa.md)):

| CSR | Meaning |
|-----|-----------|
| `mstatus` | global status: interrupt enable (MIE/SIE), previous level (MPP) |
| `mtvec` | address of the M trap handler |
| `mepc` | PC at which the trap interrupted (return target) |
| `mcause` | cause of the trap (code) |
| `mtval` | additional info (e.g. the faulting address) |
| `mie` / `mip` | interrupt enable / pending interrupts |
| `mscratch` | free save register for the handler |
| `medeleg`/`mideleg` | delegation of exceptions/interrupts to S |
| `satp` | MMU control (Chapter 11) |

In hardware each CSR is simply a `reg`, and the CSR instructions read/write
them. The read path is one big `case` over the CSR address:
```verilog
always @* case (csr_adresse)
    12'h300: csr_rdata = csr_mstatus;
    12'h305: csr_rdata = csr_mtvec;
    12'h341: csr_rdata = csr_mepc;
    // ... alle CSRs ...
    default: csr_rdata = 32'd0;      // unbekannte CSRs lesen 0
endcase
```

💡 **Background – "unknown CSRs read 0".** The `default: 0` (and ignoring on write) is
a deliberate design decision with large effect: Linux probes many optional CSRs at
boot. If our core reacted to that with "illegal instruction", Linux would abort.
Because it instead answers **leniently** with 0, Linux gets through. This leniency was
a precondition for the kernel to start at all
([Chapter 20](20-linux-boot-intern.md)).

## 10.3 The CSR instructions (Zicsr)

Three basic instructions, each reads the old value *and* modifies:
- `CSRRW` – writes a new value (write).
- `CSRRS` – sets bits (set): `csr |= value`.
- `CSRRC` – clears bits (clear): `csr &= ~value`.

In each case the old CSR value goes into the destination register `rd`. With this,
software controls the whole system. Example (enable interrupts globally):
```c
asm("csrs mstatus, %0" :: "r"(1<<3));   // MIE-Bit setzen
```

⚠️ **Trap (real, but our fault in the test).** The set/clear semantics are easy
to confuse: `CSRRC mstatus, 0xF000` *clears* those bits, leaving
`old & ~0xF000`. In an early test the *expected* value was computed wrong –
the core was correct. Lesson: in testing the *expectation* is just as error-prone
as the design.

## 10.4 Traps: exceptions and interrupts

A **trap** is a controlled "jump into the operating system". Two kinds:
- **Exception:** synchronous, caused by the running instruction –
  e.g. illegal instruction, page fault, `ECALL`.
- **Interrupt:** asynchronous, from outside – e.g. timer, device.

When a trap happens, the hardware does **automatically**:
1. `mepc ← current PC` (where to return),
2. `mcause ← cause`, `mtval ← additional info`,
3. the previous privilege level is saved in `mstatus.MPP`, interrupts are
   disabled,
4. `PC ← mtvec` (jump to the handler),
5. privilege switches to M (or S on delegation).

The handler (software) does what is necessary and returns with **`mret`**: the
hardware restores level and interrupt status from `mstatus` and jumps to
`mepc`. (`sret` analogously for S mode.)

📐 **Diagram – a trap and the return:**

```
   Nutzercode läuft ...
        │  ECALL / Seitenfehler / Interrupt
        ▼
   [HW] mepc=PC, mcause=Ursache, PC=mtvec, Ebene↑
        ▼
   Trap-Handler (Kernel/SBI) bearbeitet
        │  mret / sret
        ▼
   [HW] PC=mepc, Ebene wiederhergestellt → weiter wie vorher
```

The same as a flow chart, this time with the **delegation decision** made explicit: on
entry the hardware checks whether the trap is delegated to S per `medeleg`/`mideleg`.
On that depends *which* set of CSRs (`m…` or `s…`) is filled and *which* vector
(`mtvec` or `stvec`) is jumped to:

📐 **Diagram – trap entry, handler and return:**

```mermaid
flowchart TB
    RUN["Code laeuft · Ebene U oder S"] -->|ECALL oder Seitenfehler oder Interrupt| CHK{"laut medeleg oder mideleg an S delegiert"}
    CHK -->|ja| SENT["Eintritt S-Mode · sepc gleich PC · scause gleich Ursache · PC gleich stvec"]
    CHK -->|nein| MENT["Eintritt M-Mode · mepc gleich PC · mcause gleich Ursache · PC gleich mtvec"]
    MENT --> MSAVE["mstatus · MPP gleich alte Ebene · MIE nach MPIE · MIE gleich 0"]
    SENT --> SSAVE["sstatus · SPP gleich alte Ebene · SIE nach SPIE · SIE gleich 0"]
    MSAVE --> HAND["Trap-Handler bearbeitet · Kontext ueber mscratch oder sscratch retten"]
    SSAVE --> HAND
    HAND -->|mret oder sret| RET["HW stellt Ebene und Interrupt-Status her · PC gleich mepc oder sepc"]
    RET --> RUN
```

💡 **Background – why the hardware saves so much automatically.** A trap can interrupt
the user code at *any* point. If the hardware did not automatically save `mepc`,
`mcause` and the old level *and at the same time* disable interrupts, the very first
instruction of the handler (which, after all, needs its own registers) could
destroy the state before it can save it – a classic chicken-and-egg problem. That is why
the CPU does these five steps **in a single, indivisible clock**, before the first
handler instruction runs. The handler thus always finds a clean starting situation.

## 10.5 `mcause` – the cause codes

The top bit of `mcause` says: interrupt (1) or exception (0). The rest is
the code. Important values:

| mcause | Meaning |
|--------|-----------|
| 2 | illegal instruction |
| 3 | breakpoint (EBREAK) |
| 8 | ECALL from U mode |
| 9 | ECALL from S mode (→ our SBI!) |
| 11 | ECALL from M mode |
| 12/13/15 | page fault on fetch/load/store (Chapter 11) |
| 0x8000000X | interrupts (software/timer/external) |

Code `9` is central for us: this is how the SBI firmware recognizes that the Linux
kernel is asking it for something (console, timer …) – see [Chapter 16](16-sbi.md).

## 10.6 Delegation: passing traps directly to S

Normally every trap lands in M mode. For an operating system, however, it would be
cumbersome if every page fault first had to go via M to the kernel. That is why there is
**delegation**: via `medeleg` (exceptions) and `mideleg` (interrupts), M can
specify that certain traps land *directly* in S mode (to the kernel handler in
`stvec`).

Example: we delegate the supervisor timer interrupt to S, so that the Linux
scheduler gets its tick directly. Not delegatable is `ECALL from S` (code 9)
– that *always* goes to M (where the SBI sits, after all).

The following figure shows the three levels, the typical transitions between them and
the role of delegation. Arrows upward are **traps** (rights rise), arrows
downward are **returns** via `mret`/`sret` (rights fall):

📐 **Diagram – privilege levels and delegation:**

```mermaid
flowchart TB
    U["U-Mode · Anwendungen · wenigste Rechte"] -->|ECALL Code 8| M["M-Mode · Firmware SBI · volle Kontrolle"]
    U -->|Seitenfehler · per medeleg delegiert| S["S-Mode · Linux-Kernel"]
    S -->|ECALL Code 9 · nie delegierbar| M
    M -->|mret senkt Ebene nach MPP| S
    S -->|sret senkt Ebene nach SPP| U
    M -->|setzt medeleg und mideleg| DEL["Delegation · welche Traps direkt nach S"]
    DEL -.->|lenkt kuenftige Traps| S
```

The normal case in running Linux operation is that almost all traps, thanks to
delegation, land **directly** in S and do not even disturb M mode. Only two things
necessarily go via M: the kernel's `ECALL`s to the SBI (code 9) and everything that M
has deliberately *not* delegated (e.g. to emulate missing hardware).

## 10.7 The privilege-level views: sstatus, sie, sip

S mode must not see all M bits. That is why `sstatus`, `sie`, `sip` are
**masked views** of the M registers: the kernel sees/changes only "its"
bits. In hardware this is a bit mask on read/write:
```verilog
12'h100: csr_rdata = csr_mstatus & SSTATUS_MASK;   // sstatus = Teil von mstatus
```

Concretely the Linux kernel works predominantly with the **S views**. They are not
own registers but masked windows onto the same hardware that M uses – so both levels
share, for example, *one* status register but see only "their" bits:

| S-CSR | mirrored onto | Meaning for the kernel |
|-------|----------------|--------------------------|
| `sstatus` | `mstatus` (masked) | status from the S view: `SIE`, `SPIE`, `SPP`, `SUM`, `MXR` |
| `stvec` | own register | address of the S trap handler |
| `sepc` | own register | return PC of a trap delegated to S |
| `scause` | own register | cause of the S trap |
| `stval` | own register | additional info, e.g. faulting address |
| `sie` / `sip` | `mie` / `mip` (masked) | interrupt enable / pending, S view |
| `sscratch` | own register | save register for the S handler |
| `satp` | own register | MMU control: root page table and mode (Chapter 11) |

That `sstatus`, `sie` and `sip` are only **windows** onto the `m…` registers is exactly
the separation that keeps S mode from fiddling with the M-own bits (e.g. `MPP` or the
global M interrupt enable) – without needing duplicate hardware for it.

## 10.8 Verification: self-checking, 13/13

The test (`test_priv.c`) checks 13 things, among them:
- CSR read/write semantics (W/S/C),
- `ECALL` from U/S/M (codes 8/9/11) and `EBREAK` (3) and illegal instruction (2) with
  correct `mtval`,
- `mret` and the switch M→U,
- **delegation**: a trap from U that, thanks to `medeleg`, lands in S, and one that
  goes from S to M.

The trap handler in the test is written in assembly and saves its context
via `mscratch`/`sscratch` – exactly the pattern the SBI uses later.

🔧 **Practice:**
```bash
./sim_m4.sh      # erwartet: PASS 13/13
```

## 10.9 Summary

- M4 brings **privilege levels M/S/U**, **CSRs** and **trap logic** – the
  operating-system foundation.
- **CSRs** are control registers; unknown ones read 0 (an important leniency for Linux).
- The **CSR instructions** `CSRRW/S/C` read-and-modify.
- A **trap** saves `mepc/mcause/mtval`, jumps to `mtvec`, raises the level;
  `mret/sret` return.
- **`mcause` code 9** (ECALL from S) is the wire to the SBI.
- **Delegation** (`medeleg/mideleg`) passes traps directly to S.
- Verified **self-checking: 13/13**.

Now, for a "real" Linux, only virtual memory is still missing – the
**Sv32 MMU**, perhaps the most demanding component.

---

*Continue with [Chapter 11 – The Sv32 MMU (M5)](11-mmu-sv32.md).*
