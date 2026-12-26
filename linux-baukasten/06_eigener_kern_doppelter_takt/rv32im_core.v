// rv32im_core.v – eigener RV32IM-Kern (Milestone M2 aus DESIGN.md).
// = rv32i_core (M1) + M-Extension: MUL/MULH/MULHSU/MULHU (1 Takt, DSP) und
// DIV/DIVU/REM/REMU über einen echten iterativen Dividierer (restoring, 32
// Takte) inkl. RISC-V-Sonderfälle (Division durch 0, signierter Überlauf).
// Mehrzyklen, PicoRV32-Speicherbus. Differenziell gegen PicoRV32 (ENABLE_MUL/
// ENABLE_DIV) verifiziert. Nächste Milestones: A-Ext, CSR/Traps, Sv32-MMU.
`default_nettype none

module rv32im_core (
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
    reg [31:0] regs [0:31];
    integer i;
    initial for (i = 0; i < 32; i = i + 1) regs[i] = 32'd0;

    reg [31:0] pc;
    reg [31:0] ir;
    localparam S_FETCH=0, S_FWAIT=1, S_EXEC=2, S_LWAIT=3, S_SWAIT=4, S_DIV=5;
    reg [2:0] state;
    initial begin state=S_FETCH; pc=0; ir=0; mem_valid=0; mem_instr=0;
        mem_addr=0; mem_wdata=0; mem_wstrb=0; end

    wire [6:0] opcode = ir[6:0];
    wire [4:0] rd     = ir[11:7];
    wire [2:0] f3     = ir[14:12];
    wire [4:0] rs1    = ir[19:15];
    wire [4:0] rs2    = ir[24:20];
    wire [6:0] f7     = ir[31:25];
    wire [31:0] x_rs1 = (rs1==5'd0) ? 32'd0 : regs[rs1];
    wire [31:0] x_rs2 = (rs2==5'd0) ? 32'd0 : regs[rs2];

    wire [31:0] imm_i = {{20{ir[31]}}, ir[31:20]};
    wire [31:0] imm_s = {{20{ir[31]}}, ir[31:25], ir[11:7]};
    wire [31:0] imm_b = {{19{ir[31]}}, ir[31], ir[7], ir[30:25], ir[11:8], 1'b0};
    wire [31:0] imm_u = {ir[31:12], 12'd0};
    wire [31:0] imm_j = {{11{ir[31]}}, ir[31], ir[19:12], ir[20], ir[30:21], 1'b0};

    wire is_op     = (opcode==7'b0110011);
    wire is_opimm  = (opcode==7'b0010011);
    wire is_muldiv = is_op && (f7==7'b0000001);     // M-Extension

    // ---- ALU (RV32I) ----
    wire [4:0]  shamt  = is_opimm ? ir[24:20] : x_rs2[4:0];
    wire [31:0] opnd_b = is_opimm ? imm_i : x_rs2;
    reg  [31:0] alu;
    always @* begin
        case (f3)
            3'b000: alu = (is_op && f7[5]) ? (x_rs1 - x_rs2) : (x_rs1 + opnd_b);
            3'b001: alu = x_rs1 << shamt;
            3'b010: alu = ($signed(x_rs1) < $signed(opnd_b)) ? 32'd1 : 32'd0;
            3'b011: alu = (x_rs1 < opnd_b) ? 32'd1 : 32'd0;
            3'b100: alu = x_rs1 ^ opnd_b;
            3'b101: alu = f7[5] ? ($signed(x_rs1) >>> shamt) : (x_rs1 >> shamt);
            3'b110: alu = x_rs1 | opnd_b;
            3'b111: alu = x_rs1 & opnd_b;
            default: alu = 32'd0;
        endcase
    end

    // ---- Multiplizierer (1 Takt) ----
    wire [63:0]        m_uu = x_rs1 * x_rs2;                            // u*u
    wire signed [63:0] m_ss = $signed(x_rs1) * $signed(x_rs2);         // s*s
    wire signed [64:0] m_su = $signed(x_rs1) * $signed({1'b0, x_rs2}); // s*u
    reg [31:0] mul_res;
    always @* begin
        case (f3)
            3'b000: mul_res = m_uu[31:0];     // MUL
            3'b001: mul_res = m_ss[63:32];    // MULH
            3'b010: mul_res = m_su[63:32];    // MULHSU
            3'b011: mul_res = m_uu[63:32];    // MULHU
            default: mul_res = 32'd0;
        endcase
    end

    // ---- Verzweigung ----
    reg take_branch;
    always @* begin
        case (f3)
            3'b000: take_branch = (x_rs1 == x_rs2);
            3'b001: take_branch = (x_rs1 != x_rs2);
            3'b100: take_branch = ($signed(x_rs1) <  $signed(x_rs2));
            3'b101: take_branch = ($signed(x_rs1) >= $signed(x_rs2));
            3'b110: take_branch = (x_rs1 <  x_rs2);
            3'b111: take_branch = (x_rs1 >= x_rs2);
            default: take_branch = 1'b0;
        endcase
    end

    // ---- Load/Store ----
    wire [31:0] addr_ls = (opcode==7'b0100011) ? (x_rs1 + imm_s) : (x_rs1 + imm_i);
    wire [1:0]  boff    = addr_ls[1:0];
    reg  [31:0] st_wdata; reg [3:0] st_wstrb;
    always @* begin
        st_wdata = x_rs2; st_wstrb = 4'b0000;
        case (f3)
            3'b000: begin st_wdata = {4{x_rs2[7:0]}};  st_wstrb = (4'b0001 << boff); end
            3'b001: begin st_wdata = {2{x_rs2[15:0]}}; st_wstrb = boff[1] ? 4'b1100 : 4'b0011; end
            default:begin st_wdata = x_rs2;            st_wstrb = 4'b1111; end
        endcase
    end
    wire [7:0]  ld_b = mem_rdata[8*boff +: 8];
    wire [15:0] ld_h = boff[1] ? mem_rdata[31:16] : mem_rdata[15:0];
    reg  [31:0] ld_data;
    always @* begin
        case (f3)
            3'b000: ld_data = {{24{ld_b[7]}},  ld_b};
            3'b001: ld_data = {{16{ld_h[15]}}, ld_h};
            3'b010: ld_data = mem_rdata;
            3'b100: ld_data = {24'd0, ld_b};
            3'b101: ld_data = {16'd0, ld_h};
            default:ld_data = mem_rdata;
        endcase
    end

    // ---- Dividierer-Zustand (iterativ, restoring) ----
    reg [32:0] dvd_rem;
    reg [31:0] dvd_quo, dvd_div;
    reg [5:0]  dvd_cnt;
    reg        dvd_neg_q, dvd_neg_r, dvd_is_rem;
    reg [4:0]  dvd_rd;
    reg [32:0] r2; reg [31:0] q2;        // Schritt-Temporäre

    reg [31:0] wb; reg wb_en; reg [31:0] npc;
    wire sg = (f3==3'b100) || (f3==3'b110);            // DIV/REM signiert
    wire [31:0] ua = (sg && x_rs1[31]) ? (~x_rs1 + 1'b1) : x_rs1;
    wire [31:0] ub = (sg && x_rs2[31]) ? (~x_rs2 + 1'b1) : x_rs2;

    always @(posedge clk) begin
        if (!resetn) begin
            state <= S_FETCH; pc <= 32'd0; mem_valid <= 1'b0; mem_wstrb <= 4'b0; mem_instr <= 1'b0;
        end else case (state)
            S_FETCH: begin
                mem_valid <= 1'b1; mem_instr <= 1'b1; mem_addr <= pc; mem_wstrb <= 4'b0;
                state <= S_FWAIT;
            end
            S_FWAIT: if (mem_ready) begin
                ir <= mem_rdata; mem_valid <= 1'b0; mem_instr <= 1'b0; state <= S_EXEC;
            end
            S_EXEC: begin
                wb_en = 1'b0; wb = 32'd0; npc = pc + 32'd4;
                case (opcode)
                    7'b0110111: begin wb = imm_u;      wb_en = 1'b1; end
                    7'b0010111: begin wb = pc + imm_u; wb_en = 1'b1; end
                    7'b0010011: begin wb = alu;        wb_en = 1'b1; end
                    7'b0110011: begin wb = is_muldiv ? mul_res : alu; wb_en = 1'b1; end
                    7'b1101111: begin wb = pc + 32'd4; wb_en = 1'b1; npc = pc + imm_j; end
                    7'b1100111: begin wb = pc + 32'd4; wb_en = 1'b1; npc = (x_rs1 + imm_i) & ~32'd1; end
                    7'b1100011: if (take_branch) npc = pc + imm_b;
                    default: ;
                endcase

                if (opcode==7'b0000011) begin                 // LOAD
                    mem_valid <= 1'b1; mem_addr <= addr_ls; mem_wstrb <= 4'b0; state <= S_LWAIT;
                end else if (opcode==7'b0100011) begin         // STORE
                    mem_valid <= 1'b1; mem_addr <= addr_ls; mem_wdata <= st_wdata;
                    mem_wstrb <= st_wstrb; state <= S_SWAIT;
                end else if (is_muldiv && f3[2]) begin         // DIV/DIVU/REM/REMU
                    if (x_rs2 == 32'd0) begin                  // Division durch 0
                        if (rd != 5'd0) regs[rd] <= f3[1] ? x_rs1 : 32'hFFFFFFFF; // REM->a, DIV->-1/allF
                        pc <= npc; state <= S_FETCH;
                    end else if (sg && x_rs1==32'h80000000 && x_rs2==32'hFFFFFFFF) begin // Überlauf
                        if (rd != 5'd0) regs[rd] <= f3[1] ? 32'd0 : 32'h80000000;        // REM->0, DIV->INT_MIN
                        pc <= npc; state <= S_FETCH;
                    end else begin                             // iterative Division starten
                        dvd_rem <= 33'd0; dvd_quo <= ua; dvd_div <= ub; dvd_cnt <= 6'd32;
                        dvd_neg_q <= sg && (x_rs1[31] ^ x_rs2[31]);
                        dvd_neg_r <= sg && x_rs1[31];
                        dvd_is_rem <= f3[1]; dvd_rd <= rd;
                        state <= S_DIV;
                    end
                end else begin
                    if (wb_en && rd != 5'd0) regs[rd] <= wb;
                    pc <= npc; state <= S_FETCH;
                end
            end
            S_DIV: begin
                if (dvd_cnt != 6'd0) begin
                    r2 = {dvd_rem[31:0], dvd_quo[31]};
                    q2 = {dvd_quo[30:0], 1'b0};
                    if (r2 >= {1'b0, dvd_div}) begin r2 = r2 - {1'b0, dvd_div}; q2[0] = 1'b1; end
                    dvd_rem <= r2; dvd_quo <= q2; dvd_cnt <= dvd_cnt - 6'd1;
                end else begin
                    if (dvd_rd != 5'd0) begin
                        if (dvd_is_rem)
                            regs[dvd_rd] <= dvd_neg_r ? (~dvd_rem[31:0] + 1'b1) : dvd_rem[31:0];
                        else
                            regs[dvd_rd] <= dvd_neg_q ? (~dvd_quo + 1'b1) : dvd_quo;
                    end
                    pc <= pc + 32'd4; state <= S_FETCH;
                end
            end
            S_LWAIT: if (mem_ready) begin
                if (rd != 5'd0) regs[rd] <= ld_data;
                mem_valid <= 1'b0; pc <= pc + 32'd4; state <= S_FETCH;
            end
            S_SWAIT: if (mem_ready) begin
                mem_valid <= 1'b0; mem_wstrb <= 4'b0; pc <= pc + 32'd4; state <= S_FETCH;
            end
            default: state <= S_FETCH;
        endcase
    end
endmodule
