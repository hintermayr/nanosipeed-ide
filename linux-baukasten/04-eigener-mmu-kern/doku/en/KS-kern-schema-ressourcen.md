# KS – Schematic overview of the core and FPGA resources

This chapter summarizes the finished processor **at a glance**: a
block diagram of the internal components, the control unit as a state machine and
finally the question "What does the whole thing cost on the FPGA?" – the real
resource report from nextpnr.

The core is `rv32ima_mmu_core.v`: a self-written **RV32IMA + Zicsr +
Priv + Sv32** processor. A single clocked machine processes every instruction;
there is no pipeline and (deliberately) no TLB – with the MMU active, every access
runs the full page walk. That is slow, but provably correct.

---

## KS.1 Block diagram

The internal units and their interplay with the shared memory bus:

```mermaid
flowchart TB
    subgraph CORE["rv32ima_mmu_core · RV32IMA Zicsr Priv Sv32"]
        direction TB
        PC["PC und IR · Befehlszeiger"]
        DEC["Dekoder · opcode f3 f7 · Immediates"]
        RF["Registerfile · 32 x 32 Bit"]
        ALU["ALU · RV32I Basis"]
        MD["Mul-Div-Einheit · M-Erweiterung"]
        AMO["Atomic-Einheit · AMO und LR-SC"]
        CSR["CSR-Datei · mstatus mtvec mepc satp stvec ..."]
        TRAP["Trap- und Privileg-Logik · M S U · medeleg mideleg"]
        MMU["Sv32-MMU · 2-Ebenen-Walker · 4KB und 4MB · A-D-Bits · Rechte RWX U"]
        FSM["Steuerwerk · FSM mit 12 Zustaenden"]
    end
    PC --> DEC
    DEC --> RF
    RF --> ALU
    RF --> MD
    RF --> AMO
    ALU --> RF
    MD --> RF
    AMO --> RF
    DEC --> CSR
    CSR --> TRAP
    FSM --> MMU
    MMU --> BUS
    FSM --> BUS
    TRAP --> PC
    IRQ["Interrupt-Leitungen · irq_timer irq_soft irq_ext"] --> TRAP
    BUS["Speicherbus · mem_valid mem_instr mem_addr mem_wdata mem_wstrb · mem_ready mem_rdata"]
    BUS --> BRAM["Boot-BRAM · 16 KiB · ab 0x0"]
    BUS --> SDRAM["SDRAM · 8 MiB · ab 0x80000000"]
    BUS --> CLINT["CLINT · mtime mtimecmp msip"]
    BUS --> PLIC["PLIC · externe IRQ-Quellen"]
    BUS --> UART["UART · TX und RX"]
    BUS --> SD["SD-Karte · SPI"]
    CLINT --> IRQ
    PLIC --> IRQ
```

**How to read the diagram:**

- **At the top, the data path.** `PC/IR` fetches the next instruction, the **decoder**
  takes it apart, the **register file** delivers the operands to **ALU**, **mul-div**
  or the **atomic unit**; the result goes back into the register file.
- **On the right, the control.** The **CSR file** holds all status/control registers,
  the **trap and privilege logic** decides on exceptions, interrupts, delegation
  (`medeleg`/`mideleg`) and the switch between M, S and U mode – and in doing so sets
  the `PC` to the trap vector.
- **The MMU in the middle.** If `satp.MODE=1` and the hart is below M mode, the
  **Sv32 walker** translates every virtual address over two page-table levels, checks
  the permissions (R/W/X/U, SUM/MXR) and writes back A/D bits – exactly the path Linux
  uses.
- **A single memory bus.** Everything – instructions, data, the MMU's page-table
  accesses – runs over the **same** interface `mem_valid/…/mem_ready`. Behind it, by
  address decoding, hang BRAM, SDRAM, CLINT, PLIC, UART and the SD card. **CLINT**
  (timer/software) and **PLIC** (external) feed the interrupt lines back into the
  trap logic.

---

## KS.2 The control unit as a state machine

The core is a Moore machine with **12 states**. An instruction runs through fetch →
execute and – depending on type – additional wait or translation states. With
paging active, the **page walk** (`TR_*`) is inserted before each memory access.

```mermaid
flowchart LR
    FETCH["S_FETCH · Befehl holen"]
    FWAIT["S_FWAIT · auf Befehl warten"]
    EXEC["S_EXEC · dekodieren und ausfuehren"]
    LWAIT["S_LWAIT · Load-Daten warten"]
    SWAIT["S_SWAIT · Store abschliessen"]
    DIV["S_DIV · Division iterieren"]
    AMOLD["S_AMO_LD · Atomic laden"]
    AMOST["S_AMO_ST · Atomic zurueckschreiben"]
    SCST["S_SC_ST · Store-Conditional"]
    L1["S_TR_L1W · PTE Ebene 1 lesen"]
    L2["S_TR_L2W · PTE Ebene 2 lesen"]
    AD["S_TR_AD · A-D-Bits setzen"]

    FETCH -->|Paging aus| FWAIT
    FETCH -->|Paging an · Walk| L1
    FWAIT -->|mem_ready| EXEC
    EXEC -->|ALU Branch CSR| FETCH
    EXEC -->|Load direkt| LWAIT
    EXEC -->|Store direkt| SWAIT
    EXEC -->|Div oder Rem| DIV
    EXEC -->|AMO direkt| AMOLD
    EXEC -->|SC direkt| SCST
    EXEC -->|Zugriff mit Paging| L1
    LWAIT -->|mem_ready| FETCH
    SWAIT -->|mem_ready| FETCH
    DIV -->|fertig| FETCH
    AMOLD -->|geladen| AMOST
    AMOST -->|mem_ready| FETCH
    SCST -->|mem_ready| FETCH
    L1 -->|Zeiger| L2
    L1 -->|Megaseite| AD
    L2 -->|Blattseite| AD
    AD -->|uebersetzt · Zugriff ausfuehren| FETCH
```

**Why this matters for stability:** Every path ends guaranteed back in
`S_FETCH` or waits for `mem_ready`, which the bus always delivers (if necessary a
hardware timeout in the SDRAM adapter forces completion). There is **no** state from
which the machine logically cannot get out again – exactly that is what the
simulations from Chapter SIM/S3 confirmed **green** for all combined Linux paths
(atomics under paging, timer IRQ in S mode, SDRAM sustained load).

---

## KS.3 FPGA resources of the complete SoC

The following numbers are the **real place-and-route report** from nextpnr for the
board design `soc_sdram_sd_board` (core + boot BRAM + SDRAM controller + CLINT/PLIC +
UART + SD controller) on the **GW2AR-LV18QN88C8/I7** (GW2A-18C) of the Tang Nano 20K.

| Resource | Type | Used | Available | Utilized | Free |
|---|---|---:|---:|---:|---:|
| **LUT4** | logic lookup tables | 6 667 | 20 736 | 32 % | 14 069 |
| **DFF** | flip-flops / registers | 2 192 | 15 552 | 14 % | 13 360 |
| **ALU** | carry/arithmetic cells | 1 198 | 15 552 | 7 % | 14 354 |
| **BSRAM** | block RAM (18 kbit each) | 10 | 46 | 21 % | 36 |
| **RAM16SDP4** | distributed SSRAM | 34 | 648 | 5 % | 614 |
| **MULT36X36** | DSP multiplier | 1 | 12 | 8 % | 11 |
| **IOB** | I/O pins | 36 | 384 | 9 % | 348 |
| **rPLL** | clock PLL | 1 | 2 | 50 % | 1 |
| **BUFG** | global clock nets | 1 | 24 | 4 % | 23 |

**Clocking (timing report):**

| Clock domain | Achieved Fmax | Assessment |
|---|---:|---|
| `soc.clk` (system) | 50.88 MHz | closes timing up to ~51 MHz |
| `clk27` (input clock) | 527 MHz | uncritical |

**Interpretation:**

- **Logic:** Only about a third of the LUTs and a seventh of the registers are used –
  about **14,000 LUTs** and **13,000 registers** remain free. For extensions such as
  an instruction/data cache, additional peripherals or a debug unit there is
  plenty of room.
- **Block RAM:** 10 of 46 blocks – at the core the 16-KiB boot BRAM. **36 blocks
  (~648 kbit) free**, e.g. for caches or FIFOs.
- **DSP:** Only 1 of 12 multipliers (the M-Extension's hardware multiplier) –
  almost everything free.
- **PLL:** 1 of 2 used – a **second clock domain** could still be built up.
- **Timing:** `soc.clk` reaches ~51 MHz; the SoC runs stably below that, the
  27 MHz input is, at 527 MHz, far outside any danger.

**Conclusion:** The design only fills the GW2AR-18 to about **one third (logic)** or
**one fifth (block RAM)**. The processor is thus not only functionally stable,
but also leaves enough area for the next expansion stages.

> You can reproduce the numbers at any time: `./build_sd_linux.sh` builds synthesis +
> PnR and prints the utilization block; or `nextpnr-himbaechel --json sd_linux.json …`
> alone over the existing netlist.
