// rv32i_pipe.v – klassischer 5-stufiger RV32I-Pipeline-Kern (IF/ID/EX/MEM/WB)
// OHNE Forwarding: Datenabhaengigkeiten loest ein Interlock-Stall in ID auf
// (anhalten, bis der Erzeuger ins Registerfile zurueckgeschrieben hat).
// Branch/Jump werden in EX aufgeloest (2 Takte Penalty, Flush von IF/ID + ID/EX).
//
// ZIEL: maximale Fmax. Der Verzicht auf das Forwarding-Netz (rs-vs-rd-Vergleiche
// + 32-Bit-3:1-Mux vor der ALU) haelt den EX-Pfad extrem kurz:
//   - Registerfile-Lesen -> ID/EX-Register (ein Sprung)
//   - idex_rv1/rv2 -> ALU -> EX/MEM-Register (ein Sprung, KEIN Forward-Mux)
// Preis: hoeheres CPI (bis zu 3 Bubbles je echter Datenabhaengigkeit).
// Jede Stufe hat ihr eigenes Taktfenster.
//
// Speicher ist SYNCHRON (Adresse jetzt, Daten naechsten Takt) – passt zu BSRAM.
// Dies ist zunaechst ein Fmax-Pruefling (RV32I, ohne M/A/CSR/MMU); die Erweiterung
// kommt stufenweise, sobald die Geraetegrenze dieses Designs feststeht.
module rv32i_pipe(
    input  wire        clk,
    input  wire        rstn,
    output wire [31:0] imem_addr,   // IF: Befehlsadresse (synchroner Read)
    input  wire [31:0] imem_rdata,  // ID: Befehl (ein Takt spaeter gueltig)
    output reg  [31:0] dmem_addr,   // MEM: Datenadresse
    output reg  [31:0] dmem_wdata,
    output reg  [3:0]  dmem_wstrb,
    input  wire [31:0] dmem_rdata,
    output wire [31:0] dbg_wb        // Beobachtung: letztes Writeback-Datum
);
    // ---------------- Registerfile (async 2R, sync 1W) ----------------
    reg [31:0] regs [0:31];
    integer k; initial for (k=0;k<32;k=k+1) regs[k]=32'd0;

    // ======================================================================
    // IF/ID – Front-End fuer SYNCHRONEN Befehlsspeicher (1 Takt Latenz)
    //
    // imem_rdata ist bereits ein Registerausgang des Speichers und bildet damit
    // DIREKT das ID-Stufen-Befehlsregister (KEIN zweites ifid_ir – sonst laege
    // der Befehl 2 Takte hinter dem PC und ginge bei einem Stall verloren).
    // Die Fetch-Adresse wird kombinatorisch gewaehlt:
    //   - flush : Sprungziel (aus EX)
    //   - stall : id_pc erneut (haelt den ID-Befehl im Speicherausgang)
    //   - sonst : laufender PC
    // id_pc/id_valid folgen der Adresse, die soeben geholt wurde.
    // ======================================================================
    reg  [31:0] pc;               // sequenzieller Programmzaehler (naechster Fetch)
    reg  [31:0] id_pc;            // Adresse des Befehls, der JETZT auf imem_rdata liegt
    reg         id_valid;         // ist dieser Befehl gueltig (nicht squashed)?
    wire        stall;            // Interlock: Pipeline vorne anhalten
    wire        flush;            // Branch/Jump genommen: ID/EX leeren
    wire [31:0] branch_target;    // aus EX

    wire [31:0] fetch_addr = flush ? branch_target
                           : stall ? id_pc
                           :         pc;
    assign imem_addr = fetch_addr;

    always @(posedge clk) begin
        if (!rstn) begin
            pc <= 32'd0; id_pc <= 32'd0; id_valid <= 1'b0;
        end else begin
            id_pc    <= fetch_addr;              // wird gerade geholt -> naechsten Takt in ID
            id_valid <= flush ? 1'b1             // Sprungziel ist gueltig
                      : stall ? id_valid         // halten
                      :         1'b1;
            pc       <= flush ? branch_target + 32'd4
                      : stall ? pc
                      :         pc + 32'd4;
        end
    end

    // ======================================================================
    // ID – Dekodieren, Registerfile lesen, Immediate
    // ======================================================================
    wire [31:0] ir   = imem_rdata;
    wire [6:0]  op   = ir[6:0];
    wire [4:0]  rs1  = ir[19:15];
    wire [4:0]  rs2  = ir[24:20];
    wire [4:0]  rd   = ir[11:7];
    wire [2:0]  f3   = ir[14:12];
    wire        f7b5 = ir[30];

    // Immediate-Generator
    wire [31:0] imm_i = {{20{ir[31]}}, ir[31:20]};
    wire [31:0] imm_s = {{20{ir[31]}}, ir[31:25], ir[11:7]};
    wire [31:0] imm_b = {{19{ir[31]}}, ir[31], ir[7], ir[30:25], ir[11:8], 1'b0};
    wire [31:0] imm_u = {ir[31:12], 12'd0};
    wire [31:0] imm_j = {{11{ir[31]}}, ir[31], ir[19:12], ir[20], ir[30:21], 1'b0};

    // Steuersignale
    localparam OP_LUI=7'b0110111, OP_AUIPC=7'b0010111, OP_JAL=7'b1101111,
               OP_JALR=7'b1100111, OP_BR=7'b1100011, OP_LOAD=7'b0000011,
               OP_STORE=7'b0100011, OP_IMM=7'b0010011, OP_REG=7'b0110011;

    reg  [31:0] imm;
    reg         reg_write, mem_read, mem_write, alu_src, is_branch, is_jal, is_jalr, is_lui, is_auipc;
    always @* begin
        imm=imm_i; reg_write=0; mem_read=0; mem_write=0; alu_src=1;
        is_branch=0; is_jal=0; is_jalr=0; is_lui=0; is_auipc=0;
        case (op)
            OP_LUI:   begin imm=imm_u; reg_write=1; is_lui=1;   end
            OP_AUIPC: begin imm=imm_u; reg_write=1; is_auipc=1; end
            OP_JAL:   begin imm=imm_j; reg_write=1; is_jal=1;   end
            OP_JALR:  begin imm=imm_i; reg_write=1; is_jalr=1;  end
            OP_BR:    begin imm=imm_b; is_branch=1; alu_src=0;  end
            OP_LOAD:  begin imm=imm_i; reg_write=1; mem_read=1; end
            OP_STORE: begin imm=imm_s; mem_write=1;             end
            OP_IMM:   begin imm=imm_i; reg_write=1;             end
            OP_REG:   begin reg_write=1; alu_src=0;             end
            default:  ;
        endcase
    end

    wire [31:0] rv1 = (rs1==5'd0)?32'd0:regs[rs1];
    wire [31:0] rv2 = (rs2==5'd0)?32'd0:regs[rs2];

    // ======================================================================
    // ID/EX-Register
    // ======================================================================
    reg [31:0] idex_pc, idex_rv1, idex_rv2, idex_imm;
    reg [4:0]  idex_rs1, idex_rs2, idex_rd;
    reg [2:0]  idex_f3;
    reg        idex_f7b5;
    reg        idex_reg_write, idex_mem_read, idex_mem_write, idex_alu_src;
    reg        idex_is_branch, idex_is_jal, idex_is_jalr, idex_is_lui, idex_is_auipc;
    reg        idex_valid;
    reg [6:0]  idex_op;

    wire bubble = stall; // Load-Use: Bubble in ID/EX einfuegen
    always @(posedge clk) begin
        if (!rstn || flush || bubble) begin
            idex_reg_write<=0; idex_mem_read<=0; idex_mem_write<=0;
            idex_is_branch<=0; idex_is_jal<=0; idex_is_jalr<=0;
            idex_is_lui<=0; idex_is_auipc<=0; idex_valid<=0;
            idex_rd<=5'd0; idex_op<=7'd0;
            idex_pc<=32'd0; idex_rv1<=32'd0; idex_rv2<=32'd0; idex_imm<=32'd0;
            idex_rs1<=5'd0; idex_rs2<=5'd0; idex_f3<=3'd0; idex_f7b5<=1'b0; idex_alu_src<=1'b1;
        end else begin
            idex_pc<=id_pc; idex_rv1<=rv1; idex_rv2<=rv2; idex_imm<=imm;
            idex_rs1<=rs1; idex_rs2<=rs2; idex_rd<=rd; idex_f3<=f3; idex_f7b5<=f7b5;
            idex_reg_write<=reg_write; idex_mem_read<=mem_read; idex_mem_write<=mem_write;
            idex_alu_src<=alu_src; idex_is_branch<=is_branch; idex_is_jal<=is_jal;
            idex_is_jalr<=is_jalr; idex_is_lui<=is_lui; idex_is_auipc<=is_auipc;
            idex_valid<=id_valid; idex_op<=op;
        end
    end

    // ======================================================================
    // EX – ALU, Branch/Jump  (KEIN Forwarding!)
    // Die Operanden kommen direkt aus dem Registerfile ueber ID/EX. Dass sie
    // gueltig sind, sichert der Interlock-Stall in ID (siehe unten). Dadurch
    // bleibt der EX-Pfad kurz (kein 3:1-Forward-Mux vor der ALU) -> hoher Takt.
    // ======================================================================
    reg  [31:0] exmem_alu;   reg [4:0] exmem_rd; reg exmem_reg_write;
    reg  [31:0] wb_data;     reg [4:0] memwb_rd; reg memwb_reg_write;

    wire [31:0] opA     = idex_rv1;
    wire [31:0] opB_reg = idex_rv2;
    wire [31:0] opB = idex_alu_src ? idex_imm : opB_reg; // Immediate oder rs2

    // ALU – bei Lade/Speicher-Befehlen auf ADD gezwungen, damit die Adresse
    // (rs1+imm) denselben einen Addierer benutzt wie die Arithmetik (kein
    // zweiter 32-Bit-Addierer -> kuerzerer Pfad, weniger LUTs).
    wire        is_addr = idex_mem_read || idex_mem_write;
    wire        sub = (idex_op==OP_REG) && idex_f7b5 && !is_addr; // nur R-Typ SUB
    wire [2:0]  alu_f3 = is_addr ? 3'b000 : idex_f3;
    wire [4:0]  shamt = opB[4:0];
    reg  [31:0] alu;
    always @* begin
        case (alu_f3)
            3'b000: alu = sub ? (opA-opB) : (opA+opB);
            3'b001: alu = opA << shamt;
            3'b010: alu = ($signed(opA) < $signed(opB)) ? 32'd1 : 32'd0;
            3'b011: alu = (opA < opB) ? 32'd1 : 32'd0;
            3'b100: alu = opA ^ opB;
            3'b101: alu = idex_f7b5 ? (({{32{opA[31]}},opA} >> shamt) & 32'hFFFFFFFF)
                                    : (opA >> shamt);
            3'b110: alu = opA | opB;
            3'b111: alu = opA & opB;
            default: alu = 32'd0;
        endcase
    end

    // Branch-Vergleich (benutzt ge-forwardete Operanden opA/opB_reg)
    reg take_branch;
    always @* begin
        case (idex_f3)
            3'b000: take_branch = (opA==opB_reg);
            3'b001: take_branch = (opA!=opB_reg);
            3'b100: take_branch = ($signed(opA) < $signed(opB_reg));
            3'b101: take_branch = ($signed(opA) >= $signed(opB_reg));
            3'b110: take_branch = (opA < opB_reg);
            3'b111: take_branch = (opA >= opB_reg);
            default: take_branch = 1'b0;
        endcase
    end

    wire do_branch = idex_valid && idex_is_branch && take_branch;
    wire do_jal    = idex_valid && idex_is_jal;
    wire do_jalr   = idex_valid && idex_is_jalr;
    assign flush   = do_branch || do_jal || do_jalr;
    assign branch_target = do_jalr ? ((opA + idex_imm) & ~32'd1)
                                   : (idex_pc + idex_imm);

    // EX-Ergebnis (ALU, oder PC+4 fuer JAL/JALR, oder U-Immediate/AUIPC)
    reg [31:0] ex_result;
    always @* begin
        if (idex_is_jal || idex_is_jalr) ex_result = idex_pc + 32'd4;
        else if (idex_is_lui)            ex_result = idex_imm;
        else if (idex_is_auipc)          ex_result = idex_pc + idex_imm;
        else                             ex_result = alu; // ALU; bei LOAD/STORE = rs1+imm (s.o.)
    end

    // ======================================================================
    // EX/MEM-Register
    // ======================================================================
    reg [31:0] exmem_wdata; reg [2:0] exmem_f3;
    reg        exmem_mem_read, exmem_mem_write, exmem_mem_to_reg;
    always @(posedge clk) begin
        if (!rstn) begin
            exmem_alu<=32'd0; exmem_rd<=5'd0; exmem_reg_write<=0;
            exmem_mem_read<=0; exmem_mem_write<=0; exmem_mem_to_reg<=0;
            exmem_wdata<=32'd0; exmem_f3<=3'd0;
        end else begin
            exmem_alu       <= ex_result;
            exmem_rd        <= idex_rd;
            exmem_reg_write <= idex_reg_write && idex_valid;
            exmem_mem_read  <= idex_mem_read  && idex_valid;
            exmem_mem_write <= idex_mem_write && idex_valid;
            exmem_mem_to_reg<= idex_mem_read;
            exmem_wdata     <= opB_reg;   // Store-Daten (rs2, direkt aus ID/EX)
            exmem_f3        <= idex_f3;
        end
    end

    // ======================================================================
    // MEM – Datenspeicher-Zugriff
    // ======================================================================
    always @* begin
        dmem_addr  = exmem_alu;
        dmem_wdata = exmem_wdata;
        dmem_wstrb = 4'b0000;
        if (exmem_mem_write) begin
            case (exmem_f3)
                3'b000: dmem_wstrb = 4'b0001 << exmem_alu[1:0];       // SB (vereinfacht)
                3'b001: dmem_wstrb = exmem_alu[1] ? 4'b1100:4'b0011;  // SH
                default: dmem_wstrb = 4'b1111;                        // SW
            endcase
        end
    end

    // ======================================================================
    // MEM/WB-Register
    // ======================================================================
    reg [31:0] memwb_alu; reg memwb_mem_to_reg;
    always @(posedge clk) begin
        if (!rstn) begin
            memwb_alu<=32'd0; memwb_rd<=5'd0; memwb_reg_write<=0; memwb_mem_to_reg<=0;
        end else begin
            memwb_alu        <= exmem_alu;
            memwb_rd         <= exmem_rd;
            memwb_reg_write  <= exmem_reg_write;
            memwb_mem_to_reg <= exmem_mem_to_reg;
        end
    end

    // ======================================================================
    // WB – Writeback
    // ======================================================================
    always @* wb_data = memwb_mem_to_reg ? dmem_rdata : memwb_alu;

    always @(posedge clk) begin
        if (memwb_reg_write && memwb_rd!=5'd0)
            regs[memwb_rd] <= wb_data;
    end
    assign dbg_wb = wb_data;

    // ======================================================================
    // Hazard-Erkennung: Interlock-Stall (ohne Forwarding!)
    // Ein Befehl in ID darf erst weiter, wenn JEDER noch in der Pipeline
    // schwebende Erzeuger seines rs1/rs2 bereits ins Registerfile zurueck-
    // geschrieben hat -> anhalten, solange ein passendes rd in ID/EX, EX/MEM
    // oder MEM/WB steht (reg_write, rd!=0). Bis zu 3 Bubbles je Abhaengigkeit:
    // das ist der Preis fuer den kurzen EX-Pfad (hoher Takt). Die Vergleiche
    // liegen in ID und speisen nur das Stall-Enable von PC/IF-ID, NICHT den
    // 32-Bit-Datenpfad -> sie kosten keinen Takt.
    // ======================================================================
    wire uses_rs1 = (op==OP_JALR)||(op==OP_BR)||(op==OP_LOAD)||
                    (op==OP_STORE)||(op==OP_IMM)||(op==OP_REG);
    wire uses_rs2 = (op==OP_BR)||(op==OP_STORE)||(op==OP_REG);

    wire hz1 = uses_rs1 && (rs1!=5'd0) && (
                 (idex_reg_write  && idex_valid && idex_rd ==rs1) ||
                 (exmem_reg_write &&               exmem_rd==rs1) ||
                 (memwb_reg_write &&               memwb_rd==rs1));
    wire hz2 = uses_rs2 && (rs2!=5'd0) && (
                 (idex_reg_write  && idex_valid && idex_rd ==rs2) ||
                 (exmem_reg_write &&               exmem_rd==rs2) ||
                 (memwb_reg_write &&               memwb_rd==rs2));
    assign stall = id_valid && (hz1 || hz2);

endmodule
