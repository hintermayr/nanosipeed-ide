# K1 – Code Walkthrough: the RV32I Base Core (`rv32i_core.v`)

Part VIII shows the **real source texts** of the project, broken into digestible
pieces and commented. We begin with the complete RV32I core
([Chapter 7](07-rv32i-kern.md)) – here you see *every* line and understand how a
processor is really built.

## K1.1 Module header and memory bus

```verilog
module rv32i_core (
    input  wire        clk,
    input  wire        resetn,
    output reg         mem_valid,
    output reg         mem_instr,
    output reg  [31:0] mem_addr,
    output reg  [31:0] mem_wdata,
    output reg  [3:0]  mem_wstrb,
    input  wire        mem_ready,
    input  wire [31:0] mem_rdata
);
```
The core has just one clock, one reset and the **memory bus** in PicoRV32 style
([Chapter 5](05-prozessor-grundlagen.md)): `mem_valid/addr/wdata/wstrb` out,
`mem_ready/rdata` in. `mem_instr` marks an instruction fetch (useful for
caches/debug). A CPU needs nothing more toward the outside.

## K1.2 Register file and states

```verilog
    reg [31:0] regs [0:31];              // 32 Register à 32 Bit
    integer i;
    initial for (i = 0; i < 32; i = i + 1) regs[i] = 32'd0;
    wire [31:0] x_rs1, x_rs2;
    reg [31:0] pc;                       // Programmzähler
    reg [31:0] ir;                       // aktuelles Befehlswort
    localparam S_FETCH=0, S_FWAIT=1, S_EXEC=2, S_LWAIT=3, S_SWAIT=4;
    reg [2:0] state;
```
The **register file** is an array (32 × 32 bit). `pc` and `ir` are the
program counter and the instruction register. The **FSM** has five states (fetch,
fetch-wait, execute, load-wait, store-wait) – the skeleton from [Chapter 7](07-rv32i-kern.md).

## K1.3 Decode – just bit selection

```verilog
    wire [6:0] opcode = ir[6:0];
    wire [4:0] rd     = ir[11:7];
    wire [2:0] f3     = ir[14:12];
    wire [4:0] rs1    = ir[19:15];
    wire [4:0] rs2    = ir[24:20];
    wire [6:0] f7     = ir[31:25];
    assign x_rs1 = (rs1==5'd0) ? 32'd0 : regs[rs1];
    assign x_rs2 = (rs2==5'd0) ? 32'd0 : regs[rs2];
```
The **decode** is pure wiring – the instruction fields are cut out of `ir`
([Chapter 6](06-riscv-isa.md)). Note the `x0` trick: register 0
always returns 0.

## K1.4 The immediate values

```verilog
    wire [31:0] imm_i = {{20{ir[31]}}, ir[31:20]};
    wire [31:0] imm_s = {{20{ir[31]}}, ir[31:25], ir[11:7]};
    wire [31:0] imm_b = {{19{ir[31]}}, ir[31], ir[7], ir[30:25], ir[11:8], 1'b0};
    wire [31:0] imm_u = {ir[31:12], 12'd0};
    wire [31:0] imm_j = {{11{ir[31]}}, ir[31], ir[19:12], ir[20], ir[30:21], 1'b0};
```
Each instruction format (I/S/B/U/J) assembles its constant differently. `{{20{ir[31]}}
, ...}` repeats the sign bit → correct **sign extension**. The
twisted bit distribution in `imm_b`/`imm_j` is RISC-V specification (it allows
simpler hardware routing).

## K1.5 The ALU

```verilog
    wire [4:0]  shamt  = (opcode==7'b0010011) ? ir[24:20] : x_rs2[4:0];
    wire [31:0] opnd_b = (opcode==7'b0010011) ? imm_i : x_rs2;   // OP-IMM vs OP
    reg  [31:0] alu;
    always @* begin
        case (f3)
            3'b000: alu = (opcode==7'b0110011 && f7[5]) ? (x_rs1 - x_rs2)
                                                        : (x_rs1 + opnd_b);   // ADD/SUB/ADDI
            3'b001: alu = x_rs1 << shamt;                                      // SLL/SLLI
            3'b010: alu = ($signed(x_rs1) < $signed(opnd_b)) ? 32'd1 : 32'd0;  // SLT/SLTI
            3'b011: alu = (x_rs1 < opnd_b) ? 32'd1 : 32'd0;                    // SLTU/SLTIU
            3'b100: alu = x_rs1 ^ opnd_b;                                      // XOR
            3'b101: alu = f7[5] ? ($signed(x_rs1) >>> shamt) : (x_rs1 >> shamt); // SRA/SRL
            3'b110: alu = x_rs1 | opnd_b;                                      // OR
            3'b111: alu = x_rs1 & opnd_b;                                      // AND
        endcase
    end
```
The arithmetic unit is a **combinational `case`** over `f3` (funct3). The second
operand `opnd_b` is the constant for OP-IMM and the register for OP – this way
`ADDI` and `ADD` share the same logic. `f7[5]` distinguishes ADD/SUB and SRL/SRA respectively.
`$signed(...)` forces signed arithmetic/comparison.

## K1.6 Branch conditions

```verilog
    reg take_branch;
    always @* begin
        case (f3)
            3'b000: take_branch = (x_rs1 == x_rs2);                  // BEQ
            3'b001: take_branch = (x_rs1 != x_rs2);                  // BNE
            3'b100: take_branch = ($signed(x_rs1) <  $signed(x_rs2)); // BLT
            3'b101: take_branch = ($signed(x_rs1) >= $signed(x_rs2)); // BGE
            3'b110: take_branch = (x_rs1 <  x_rs2);                  // BLTU
            3'b111: take_branch = (x_rs1 >= x_rs2);                  // BGEU
        endcase
    end
```
For each conditional branch a comparison. The result `take_branch` decides
later whether the PC goes to the branch target or to PC+4.

## K1.7 Preparing the memory access

```verilog
    wire [31:0] addr_ls = (opcode==7'b0100011) ? (x_rs1 + imm_s) : (x_rs1 + imm_i);
    wire [1:0]  boff    = addr_ls[1:0];
    reg  [31:0] st_wdata; reg [3:0] st_wstrb;
    always @* begin
        st_wdata = x_rs2; st_wstrb = 4'b0000;
        case (f3)
            3'b000: begin st_wdata = {4{x_rs2[7:0]}};  st_wstrb = (4'b0001 << boff); end        // SB
            3'b001: begin st_wdata = {2{x_rs2[15:0]}}; st_wstrb = boff[1] ? 4'b1100 : 4'b0011; end // SH
            default:begin st_wdata = x_rs2;            st_wstrb = 4'b1111; end                   // SW
        endcase
    end
```
The **load/store address** = base register + immediate. `boff` is the lower
two address bits (byte position within the word). When storing a byte (`SB`), the
value is copied into all four lanes (`{4{...}}`) and the **byte mask** `st_wstrb` is shifted to the
right position – so the byte lands in the correct place
([Chapter 7](07-rv32i-kern.md)).

## K1.8 Conditioning the loaded data

```verilog
    wire [7:0]  ld_b = mem_rdata[8*boff +: 8];
    wire [15:0] ld_h = boff[1] ? mem_rdata[31:16] : mem_rdata[15:0];
    reg  [31:0] ld_data;
    always @* begin
        case (f3)
            3'b000: ld_data = {{24{ld_b[7]}},  ld_b};   // LB  (vorzeichenerweitert)
            3'b001: ld_data = {{16{ld_h[15]}}, ld_h};   // LH
            3'b010: ld_data = mem_rdata;                // LW
            3'b100: ld_data = {24'd0, ld_b};            // LBU (null-erweitert)
            3'b101: ld_data = {16'd0, ld_h};            // LHU
        endcase
    end
```
When loading, the correct byte/half-word is pulled from the 32-bit word (`[8*boff +:
8]` is Verilog's "starting at bit 8·boff, 8 bits wide") and, depending on the instruction, sign- or
zero-extended.

## K1.9 The heart: the clocked FSM

```verilog
    always @(posedge clk) begin
        if (!resetn) begin
            state <= S_FETCH; pc <= 32'd0; mem_valid <= 1'b0; mem_wstrb <= 4'b0;
        end else case (state)
            S_FETCH: begin
                mem_valid <= 1'b1; mem_instr <= 1'b1; mem_addr <= pc; mem_wstrb <= 4'b0;
                state <= S_FWAIT;
            end
            S_FWAIT: if (mem_ready) begin
                ir <= mem_rdata; mem_valid <= 1'b0; state <= S_EXEC;
            end
```
On **reset** everything starts at PC 0 in fetch. `S_FETCH` presents the PC as the address
and requests an access; `S_FWAIT` waits for `mem_ready` and takes the instruction
into `ir`. This is the handshake from [Deep Dive V1](V1-datenpfad-detail.md).

## K1.10 Execute

```verilog
            S_EXEC: begin
                wb_en = 1'b0; wb = 32'd0; npc = pc + 32'd4;
                case (opcode)
                    7'b0110111: begin wb = imm_u;      wb_en = 1'b1; end   // LUI
                    7'b0010111: begin wb = pc + imm_u; wb_en = 1'b1; end   // AUIPC
                    7'b0010011: begin wb = alu;        wb_en = 1'b1; end   // OP-IMM
                    7'b0110011: begin wb = alu;        wb_en = 1'b1; end   // OP
                    7'b1101111: begin wb = pc + 4; wb_en = 1'b1; npc = pc + imm_j; end          // JAL
                    7'b1100111: begin wb = pc + 4; wb_en = 1'b1; npc = (x_rs1 + imm_i) & ~1; end // JALR
                    7'b1100011: if (take_branch) npc = pc + imm_b;         // BRANCH
                    7'b0001111: ;   // FENCE  -> nop
                    7'b1110011: ;   // SYSTEM -> nop (kein CSR in M1)
                endcase
```
Here the instruction is **executed**: `wb` is the value to be written back, `npc` the
next program counter (default PC+4, different for jumps). Each `opcode` sets
these quantities. Arithmetic instructions take over `alu`, jumps set `npc` and write the
return address. `FENCE`/`SYSTEM` are still no-ops in M1 (CSRs come in M4).

```verilog
                if (opcode==7'b0000011) begin          // LOAD
                    mem_valid <= 1'b1; mem_addr <= addr_ls; mem_wstrb <= 4'b0;
                    state <= S_LWAIT;
                end else if (opcode==7'b0100011) begin // STORE
                    mem_valid <= 1'b1; mem_addr <= addr_ls;
                    mem_wdata <= st_wdata; mem_wstrb <= st_wstrb;
                    state <= S_SWAIT;
                end else begin
                    if (wb_en && rd != 5'd0) regs[rd] <= wb;
                    pc <= npc; state <= S_FETCH;
                end
            end
```
Load/store instructions start a **second bus access** and switch to
`S_LWAIT`/`S_SWAIT`. All other instructions write the result into the register here
(except `x0`), set the PC and go back to fetch.

## K1.11 Completing load/store

```verilog
            S_LWAIT: if (mem_ready) begin
                if (rd != 5'd0) regs[rd] <= ld_data;
                mem_valid <= 1'b0; pc <= pc + 32'd4; state <= S_FETCH;
            end
            S_SWAIT: if (mem_ready) begin
                mem_valid <= 1'b0; mem_wstrb <= 4'b0;
                pc <= pc + 32'd4; state <= S_FETCH;
            end
        endcase
    end
endmodule
```
`S_LWAIT` takes the loaded (conditioned) data into the target register, `S_SWAIT`
just waits for the write acknowledge. Then PC+4, back to fetch – the cycle
begins anew.

## K1.12 That was the whole processor

That is **~170 lines of Verilog** for a complete RV32I CPU. No trick, no
black box: a register file, an ALU, some decode logic and a state machine.
Every further capability (M, A, CSRs, MMU) is added as an extension of exactly this pattern
– see the following code walkthroughs.

---

*Continue with [K2 – Code Walkthrough: the SBI Firmware](K2-code-sbi.md).*
