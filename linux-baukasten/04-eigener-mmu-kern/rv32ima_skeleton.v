// rv32ima_skeleton.v – START-SKELETT für den eigenen Linux-fähigen RISC-V-Kern.
//
// ACHTUNG: Dies ist das Gerüst für Milestone M1 (siehe DESIGN.md). Es enthält
// Registerfile, Befehlsholung, Feld-Dekodierung und einen kleinen ALU-Kern für
// einen Teil der RV32I-Befehle. Es ist NICHT vollständig und BOOTET NICHTS:
// M/A-Extension, CSRs, Traps, Privileg-Ebenen und die Sv32-MMU fehlen (TODO).
// Zweck: sauberer, syntaktisch gültiger Ausgangspunkt zum Weiterbauen.
//
// Speicherbus im PicoRV32-Stil (valid/ready), damit der vorhandene SoC-Rahmen
// der IDE weiterverwendet werden kann.
`default_nettype none

module rv32ima_skeleton (
    input  wire        clk,
    input  wire        resetn,
    // einfacher Speicherbus
    output reg         mem_valid,
    output reg  [31:0] mem_addr,
    output reg  [31:0] mem_wdata,
    output reg  [3:0]  mem_wstrb,
    input  wire        mem_ready,
    input  wire [31:0] mem_rdata
);
    // ---- Registerfile (x0..x31, x0 == 0) ----
    reg [31:0] regs [0:31];
    integer i;
    initial for (i = 0; i < 32; i = i + 1) regs[i] = 32'd0;

    function [31:0] rf_rd(input [4:0] a);
        rf_rd = (a == 5'd0) ? 32'd0 : regs[a];
    endfunction

    // ---- Programmzähler + einfache Zustandsmaschine ----
    localparam S_FETCH=0, S_EXEC=1, S_LOAD=2, S_STORE=3, S_TRAP=4;
    reg [2:0]  state;
    reg [31:0] pc;
    reg [31:0] ir;          // aktueller Befehl

    initial begin state = S_FETCH; pc = 32'd0; ir = 32'd0;
        mem_valid=0; mem_addr=0; mem_wdata=0; mem_wstrb=0; end

    // ---- Dekodierung (Feld-Extraktion) ----
    wire [6:0] opcode = ir[6:0];
    wire [4:0] rd     = ir[11:7];
    wire [2:0] funct3 = ir[14:12];
    wire [4:0] rs1    = ir[19:15];
    wire [4:0] rs2    = ir[24:20];
    wire [6:0] funct7 = ir[31:25];

    wire [31:0] imm_i = {{20{ir[31]}}, ir[31:20]};
    wire [31:0] imm_s = {{20{ir[31]}}, ir[31:25], ir[11:7]};
    wire [31:0] imm_b = {{19{ir[31]}}, ir[31], ir[7], ir[30:25], ir[11:8], 1'b0};
    wire [31:0] imm_u = {ir[31:12], 12'd0};
    wire [31:0] imm_j = {{11{ir[31]}}, ir[31], ir[19:12], ir[20], ir[30:21], 1'b0};

    wire [31:0] a = rf_rd(rs1);
    wire [31:0] b = rf_rd(rs2);

    // ---- kleiner ALU-Kern (Teilmenge RV32I – SEED, nicht vollständig) ----
    reg  [31:0] alu;
    always @* begin
        alu = 32'd0;
        case (opcode)
            7'b0110111: alu = imm_u;                 // LUI
            7'b0010111: alu = pc + imm_u;            // AUIPC
            7'b0010011: case (funct3)                // OP-IMM
                3'b000: alu = a + imm_i;             // ADDI
                3'b111: alu = a & imm_i;             // ANDI
                3'b110: alu = a | imm_i;             // ORI
                3'b100: alu = a ^ imm_i;             // XORI
                default: alu = 32'd0;                // TODO: SLTI, Shifts
            endcase
            7'b0110011: case (funct3)                // OP (reg-reg)
                3'b000: alu = (funct7[5]) ? (a - b) : (a + b);  // SUB/ADD
                3'b111: alu = a & b;                 // AND
                3'b110: alu = a | b;                 // OR
                3'b100: alu = a ^ b;                 // XOR
                default: alu = 32'd0;                // TODO: SLT/SLTU/Shifts; M-Ext (mul/div)
            endcase
            default: alu = 32'd0;                    // TODO: Branch/Jump/Load/Store/System
        endcase
    end

    // ---- Steuerwerk (SEED: Fetch + einfache reg-schreibende Befehle) ----
    reg [31:0] next_pc;
    always @(posedge clk) begin
        if (!resetn) begin
            state <= S_FETCH; pc <= 32'd0; mem_valid <= 1'b0; mem_wstrb <= 4'd0;
        end else case (state)
            S_FETCH: begin
                mem_valid <= 1'b1; mem_addr <= pc; mem_wstrb <= 4'd0;
                if (mem_valid && mem_ready) begin
                    ir <= mem_rdata; mem_valid <= 1'b0; state <= S_EXEC;
                end
            end
            S_EXEC: begin
                next_pc = pc + 32'd4;
                case (opcode)
                    // reg-schreibende Rechenbefehle (SEED)
                    7'b0110111, 7'b0010111, 7'b0010011, 7'b0110011:
                        if (rd != 5'd0) regs[rd] <= alu;
                    // TODO: JAL/JALR/Branch -> next_pc anpassen
                    // TODO: LOAD -> S_LOAD, STORE -> S_STORE
                    // TODO: SYSTEM (ECALL/CSR) -> S_TRAP/CSR-Logik
                    default: state <= S_TRAP;        // Unbekannt -> Trap (TODO)
                endcase
                pc <= next_pc;
                if (opcode != 7'b1110011) state <= S_FETCH;  // (SYSTEM gesondert)
            end
            S_LOAD:  state <= S_FETCH;   // TODO
            S_STORE: state <= S_FETCH;   // TODO
            S_TRAP:  state <= S_TRAP;    // TODO: mtvec/mepc/mcause ... hier Halt
            default: state <= S_FETCH;
        endcase
    end

    // ---- TODO (siehe DESIGN.md) ----
    //  * vollständige RV32I: Shifts, SLT(U), Branches, JAL/JALR, Loads/Stores
    //  * M-Extension: mul/mulh/div/rem    * A-Extension: lr/sc/amo*
    //  * CSR-Datei + Trap-Logik + M/S/U-Modi + mret/sret + Delegation
    //  * Sv32-MMU: satp, Page-Table-Walker, TLB, SFENCE.VMA, Page-Faults
    //  * Anbindung an CLINT (mtime/mtimecmp) und PLIC
endmodule
