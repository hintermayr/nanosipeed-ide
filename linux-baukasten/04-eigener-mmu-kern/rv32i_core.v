// rv32i_core.v – eigener, vollständiger RV32I-Kern (Milestone M1 aus DESIGN.md).
// Einfacher Mehrzyklen-Entwurf (Fetch -> Exec -> ggf. Mem). Speicherbus im
// PicoRV32-Stil (valid/ready/wstrb), damit er in den vorhandenen SoC-Rahmen der
// IDE passt. Unterstützt die komplette RV32I-Basis (keine M/A/CSR/MMU – das sind
// die nächsten Milestones). Original-Implementierung, in Sim gegen PicoRV32
// differenziell verifiziert (gleiche Mini-Kernel-Ausgabe).
`default_nettype none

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
    // ---- Registerfile ----
    reg [31:0] regs [0:31];
    integer i;
    initial for (i = 0; i < 32; i = i + 1) regs[i] = 32'd0;
    wire [31:0] x_rs1, x_rs2;

    reg [31:0] pc;
    reg [31:0] ir;

    localparam S_FETCH=0, S_FWAIT=1, S_EXEC=2, S_LWAIT=3, S_SWAIT=4;
    reg [2:0] state;
    initial begin state=S_FETCH; pc=0; ir=0; mem_valid=0; mem_instr=0;
        mem_addr=0; mem_wdata=0; mem_wstrb=0; end

    // ---- Dekodierung ----
    wire [6:0] opcode = ir[6:0];
    wire [4:0] rd     = ir[11:7];
    wire [2:0] f3     = ir[14:12];
    wire [4:0] rs1    = ir[19:15];
    wire [4:0] rs2    = ir[24:20];
    wire [6:0] f7     = ir[31:25];
    assign x_rs1 = (rs1==5'd0) ? 32'd0 : regs[rs1];
    assign x_rs2 = (rs2==5'd0) ? 32'd0 : regs[rs2];

    wire [31:0] imm_i = {{20{ir[31]}}, ir[31:20]};
    wire [31:0] imm_s = {{20{ir[31]}}, ir[31:25], ir[11:7]};
    wire [31:0] imm_b = {{19{ir[31]}}, ir[31], ir[7], ir[30:25], ir[11:8], 1'b0};
    wire [31:0] imm_u = {ir[31:12], 12'd0};
    wire [31:0] imm_j = {{11{ir[31]}}, ir[31], ir[19:12], ir[20], ir[30:21], 1'b0};

    // ---- ALU ----
    wire [4:0]  shamt  = (opcode==7'b0010011) ? ir[24:20] : x_rs2[4:0];
    wire [31:0] opnd_b = (opcode==7'b0010011) ? imm_i : x_rs2;   // OP-IMM vs OP
    reg  [31:0] alu;
    always @* begin
        case (f3)
            3'b000: alu = (opcode==7'b0110011 && f7[5]) ? (x_rs1 - x_rs2)
                                                        : (x_rs1 + opnd_b);  // ADD/SUB/ADDI
            3'b001: alu = x_rs1 << shamt;                                     // SLL/SLLI
            3'b010: alu = ($signed(x_rs1) < $signed(opnd_b)) ? 32'd1 : 32'd0; // SLT/SLTI
            3'b011: alu = (x_rs1 < opnd_b) ? 32'd1 : 32'd0;                   // SLTU/SLTIU
            3'b100: alu = x_rs1 ^ opnd_b;                                     // XOR/XORI
            3'b101: alu = f7[5] ? ($signed(x_rs1) >>> shamt)
                                : (x_rs1 >> shamt);                           // SRA/SRL
            3'b110: alu = x_rs1 | opnd_b;                                     // OR/ORI
            3'b111: alu = x_rs1 & opnd_b;                                     // AND/ANDI
            default: alu = 32'd0;
        endcase
    end

    // ---- Verzweigung ----
    reg take_branch;
    always @* begin
        case (f3)
            3'b000: take_branch = (x_rs1 == x_rs2);                          // BEQ
            3'b001: take_branch = (x_rs1 != x_rs2);                          // BNE
            3'b100: take_branch = ($signed(x_rs1) <  $signed(x_rs2));        // BLT
            3'b101: take_branch = ($signed(x_rs1) >= $signed(x_rs2));        // BGE
            3'b110: take_branch = (x_rs1 <  x_rs2);                          // BLTU
            3'b111: take_branch = (x_rs1 >= x_rs2);                          // BGEU
            default: take_branch = 1'b0;
        endcase
    end

    // ---- Speicheradresse + Store-Aufbereitung ----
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

    // ---- Load-Extraktion aus mem_rdata ----
    wire [7:0]  ld_b = mem_rdata[8*boff +: 8];
    wire [15:0] ld_h = boff[1] ? mem_rdata[31:16] : mem_rdata[15:0];
    reg  [31:0] ld_data;
    always @* begin
        case (f3)
            3'b000: ld_data = {{24{ld_b[7]}},  ld_b};   // LB
            3'b001: ld_data = {{16{ld_h[15]}}, ld_h};   // LH
            3'b010: ld_data = mem_rdata;                // LW
            3'b100: ld_data = {24'd0, ld_b};            // LBU
            3'b101: ld_data = {16'd0, ld_h};            // LHU
            default:ld_data = mem_rdata;
        endcase
    end

    reg [31:0] wb;           // zurückzuschreibender Wert (ALU/Sprung)
    reg        wb_en;        // Register schreiben?
    reg [31:0] npc;          // nächster PC

    always @(posedge clk) begin
        if (!resetn) begin
            state <= S_FETCH; pc <= 32'd0; mem_valid <= 1'b0; mem_wstrb <= 4'b0;
            mem_instr <= 1'b0;
        end else case (state)
            // --- Befehl holen ---
            S_FETCH: begin
                mem_valid <= 1'b1; mem_instr <= 1'b1; mem_addr <= pc; mem_wstrb <= 4'b0;
                state <= S_FWAIT;
            end
            S_FWAIT: if (mem_ready) begin
                ir <= mem_rdata; mem_valid <= 1'b0; mem_instr <= 1'b0; state <= S_EXEC;
            end
            // --- ausführen ---
            S_EXEC: begin
                wb_en = 1'b0; wb = 32'd0; npc = pc + 32'd4;
                case (opcode)
                    7'b0110111: begin wb = imm_u;        wb_en = 1'b1; end          // LUI
                    7'b0010111: begin wb = pc + imm_u;   wb_en = 1'b1; end          // AUIPC
                    7'b0010011: begin wb = alu;          wb_en = 1'b1; end          // OP-IMM
                    7'b0110011: begin wb = alu;          wb_en = 1'b1; end          // OP
                    7'b1101111: begin wb = pc + 32'd4;   wb_en = 1'b1; npc = pc + imm_j; end     // JAL
                    7'b1100111: begin wb = pc + 32'd4;   wb_en = 1'b1; npc = (x_rs1 + imm_i) & ~32'd1; end // JALR
                    7'b1100011: if (take_branch) npc = pc + imm_b;                  // BRANCH
                    7'b0001111: ;                                                    // FENCE -> nop
                    7'b1110011: ;                                                    // SYSTEM -> nop (kein CSR in M1)
                    default: ;
                endcase

                if (opcode==7'b0000011) begin          // LOAD
                    mem_valid <= 1'b1; mem_addr <= addr_ls; mem_wstrb <= 4'b0;
                    state <= S_LWAIT;
                end else if (opcode==7'b0100011) begin // STORE
                    mem_valid <= 1'b1; mem_addr <= addr_ls;
                    mem_wdata <= st_wdata; mem_wstrb <= st_wstrb;
                    state <= S_SWAIT;
                end else begin
                    if (wb_en && rd != 5'd0) regs[rd] <= wb;
                    pc <= npc;
                    state <= S_FETCH;
                end
            end
            // --- Load abschließen ---
            S_LWAIT: if (mem_ready) begin
                if (rd != 5'd0) regs[rd] <= ld_data;
                mem_valid <= 1'b0;
                pc <= pc + 32'd4;
                state <= S_FETCH;
            end
            // --- Store abschließen ---
            S_SWAIT: if (mem_ready) begin
                mem_valid <= 1'b0; mem_wstrb <= 4'b0;
                pc <= pc + 32'd4;
                state <= S_FETCH;
            end
            default: state <= S_FETCH;
        endcase
    end
endmodule
