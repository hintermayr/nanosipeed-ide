// rv32ima_mmu_pipe.v – pipelined RV32IMA + Zicsr + Priv + Sv32-MMU (im Aufbau).
// Basis: rv32i_pipe (5-Stufen IF/ID/EX/MEM/WB, OHNE Forwarding, Interlock-Stall).
//
//   STUFE 1  (dieser Stand): + CSR/Zicsr, Traps + Interrupts, mret/sret,
//                            + korrekte Byte/Half-Load/Store-Formatierung.
//   STUFE 2  (folgt): M-Extension (MUL/DIV, mehrtaktig in EX).
//   STUFE 3  (folgt): A-Extension (LR/SC/AMO, Read-Modify-Write in MEM).
//   STUFE 4  (folgt): Sv32-MMU + vereinheitlichter valid/ready-Bus.
//
// PRAEZISE EXCEPTIONS: Alle Fehlerquellen (illegal, ecall/ebreak, misaligned,
// Interrupt) sind spaetestens am Ende der EX-Stufe bekannt. EX ist der
// Commit-Punkt: traept ein Befehl, wird SEIN eigenes Writeback/MEM unterdrueckt,
// die juengeren Befehle (ID/IF) werden geflusht, die aelteren (MEM/WB) laufen
// fertig -> der Trap ist praezise. CSR/priv aendern sich in-order in EX.
`default_nettype none

module rv32ima_mmu_pipe #(
    parameter [31:0] HARTID = 32'd0
) (
    input  wire        clk,
    input  wire        rstn,
    // --- Befehlsspeicher (synchroner Read, 1 Takt) ---
    output wire [31:0] imem_addr,
    input  wire [31:0] imem_rdata,
    // --- Datenspeicher (synchroner Read/Write, 1 Takt) ---
    output reg  [31:0] dmem_addr,
    output reg  [31:0] dmem_wdata,
    output reg  [3:0]  dmem_wstrb,
    input  wire [31:0] dmem_rdata,
    // --- Interrupts (von CLINT/PLIC) ---
    input  wire        irq_timer,
    input  wire        irq_soft,
    input  wire        irq_ext,
    // --- SoC-Bus: Pipeline-Freeze. 1 = ein Speicherzugriff (Fetch/Load/Store/
    //     AMO/PTW) ist am gemeinsamen valid/ready-Bus noch offen (!mem_ready) ->
    //     die GANZE Pipeline wird eingefroren. Der Bus-Adapter garantiert: in jedem
    //     Takt mit mem_wait=0 liegen imem_rdata UND dmem_rdata gueltig zu den
    //     aktuell praesentierten Adressen an. mem_wait=0 festverdrahtet => bit-
    //     identisch zum 1-Takt-Verhalten (alle Alt-Tests bleiben gruen). ---
    input  wire        mem_wait,
    // --- SoC-Bus: Zugriffs-Anforderungen fuer den Ein-Port-Adapter. ---
    //   imem_valid = Fetch-Zugriff aktiv (Kern braucht das Wort an imem_addr).
    //   dmem_valid = Datenport-Transaktion aktiv (Load/Store/AMO/PTW) – NUR dann
    //                darf der Adapter dmem_addr wirklich zugreifen (MMIO-Lese-
    //                Seiteneffekte!). Lesen/Schreiben unterscheidet dmem_wstrb.
    output wire        imem_valid,
    output wire        dmem_valid,
    // --- SoC-Bus-Hilfssignal: 1 = mitten in einem AMO (Load+Store unteilbar),
    //     der Bus-Arbiter muss den Grant halten (fuer die spaetere Bus-Integration). ---
    output wire        amo_hold,
    output wire [31:0] dbg_wb
);
    // ---------------- Registerfile ----------------
    reg [31:0] regs [0:31];
    integer k; initial for (k=0;k<32;k=k+1) regs[k]=32'd0;

    // ---------------- Privilege + CSR-Zustand ----------------
    localparam PRV_M=2'b11, PRV_S=2'b01, PRV_U=2'b00;
    reg [1:0] priv;
    reg [31:0] csr_mstatus, csr_mtvec, csr_mepc, csr_mcause, csr_mtval,
               csr_mscratch, csr_mie, csr_mip, csr_medeleg, csr_mideleg;
    reg [31:0] csr_stvec, csr_sepc, csr_scause, csr_stval, csr_sscratch, csr_satp;
    reg [63:0] cyclecnt;
    localparam [31:0] MISA_RV32IMA = 32'h40141101;
    localparam [31:0] SSTAT_MASK = 32'h000C0122;
    localparam [31:0] SI_MASK    = 32'h00000222;
    initial begin
        priv=PRV_M; csr_mstatus=0; csr_mtvec=0; csr_mepc=0; csr_mcause=0; csr_mtval=0;
        csr_mscratch=0; csr_mie=0; csr_mip=0; csr_medeleg=0; csr_mideleg=0;
        csr_stvec=0; csr_sepc=0; csr_scause=0; csr_stval=0; csr_sscratch=0; csr_satp=0;
        cyclecnt=0;
    end
    always @(posedge clk) if (!rstn) cyclecnt <= 64'd0; else cyclecnt <= cyclecnt + 64'd1;

    wire [31:0] mip_live = (csr_mip & ~32'h00000888)
                         | (irq_soft?32'h8:0) | (irq_timer?32'h80:0) | (irq_ext?32'h800:0);

    // ======================================================================
    // IF/ID – Front-End fuer synchronen Befehlsspeicher (1 Takt Latenz)
    // ======================================================================
    reg  [31:0] pc;
    reg  [31:0] id_pc;
    reg         id_valid;
    wire        stall;
    wire        ex_stall;           // EX haelt einen mehrtaktigen M-Befehl (MDU) fest
    wire        mem_stall;          // MEM haelt einen mehrtaktigen AMO/LR/SC fest (A-Extension)
    wire        flush;              // Redirect (Sprung/Trap/mret/sret/CSR) -> juengere leeren
    wire [31:0] redirect_pc;        // aus EX (Fetch-Ziel)
    wire [31:0] redirect_pc4;       // aus EX (= redirect_pc + 4, vorab berechnet)
    // Registrierter Trap-/System-Redirect (FMAX: haelt die EX-Kombinatorik aus
    // dem Fetch-Pfad). Wird in EX gesetzt, EINEN Takt spaeter angewendet.
    reg         trap_armed;
    reg  [31:0] trap_pc_r, trap_pc4_r;

    // iTLB (ein Eintrag, registriert -> billiger Fetch-Pfad). Gefuellt/geleert im
    // MMU-/PTW-Block. Fetch-Walk-Fehler schleust eine Fault-Instruktion ein.
    reg         itlb_v; reg [19:0] itlb_vpn, itlb_ppn; reg itlb_sup;
    reg         id_ifault;          // ID-Befehl ist eine Instruction-Page-Fault-Marke
    reg         ifault_pend;        // Fetch-Walk fehlgeschlagen -> Fault injizieren
    reg  [31:0] ifault_va;          // fehlerhafte (virtuelle) Fetch-Adresse
    wire        trans_i = csr_satp[31] && (priv != PRV_M);

    wire        front_hold = stall || ex_stall || mem_stall; // Front friert: Interlock, EX-Busy (M) ODER MEM-Busy (AMO)
    wire [31:0] fetch_addr = flush ? redirect_pc
                           : front_hold ? id_pc
                           :              pc;

    // ---- Fetch-Uebersetzung (Sv32, Fetchseite) ----
    // FMAX: iTLB-Vergleich getrennt fuer pc / id_pc / redirect_pc aus REGISTERN
    // rechnen (parallel), erst dann per flush/front_hold muxen. So haengt der
    // 20-Bit-Tag-Vergleich NICHT hinter der Hazard-/front_hold-Logik.
    // (Explizite Wires statt Funktion: eine Funktion in einem continuous assign
    //  wird NUR bei Argument-Aenderung neu bewertet, nicht bei itlb_v/itlb_vpn!)
    wire ihit_pc    = itlb_v && (itlb_sup ? (pc[31:22]         ==itlb_vpn[19:10]) : (pc[31:12]         ==itlb_vpn));
    wire ihit_idpc  = itlb_v && (itlb_sup ? (id_pc[31:22]      ==itlb_vpn[19:10]) : (id_pc[31:12]      ==itlb_vpn));
    wire ihit_redir = itlb_v && (itlb_sup ? (redirect_pc[31:22]==itlb_vpn[19:10]) : (redirect_pc[31:12]==itlb_vpn));
    wire itlb_match = flush ? ihit_redir : front_hold ? ihit_idpc : ihit_pc;
    wire ihit       = !trans_i || itlb_match;
    wire [31:0] ifetch_pa = itlb_sup ? {itlb_ppn[19:10], fetch_addr[21:0]}
                                     : {itlb_ppn,         fetch_addr[11:0]};
    assign imem_addr = trans_i ? ifetch_pa : fetch_addr;

    // if_miss gilt auch fuer das flush-Ziel (redirect_pc): verfehlt der Redirect die
    // iTLB, wird KEIN (untranslatierter) Befehl geholt, sondern gebubbelt + gewalkt.
    wire if_miss   = trans_i && !ihit;             // TLB-Fehltreffer auf fetch_addr
    wire if_inject = ifault_pend && !flush;        // Fault-Instruktion einschleusen

    always @(posedge clk) begin if (mem_wait && rstn) begin /*Bus-Wait: ganze Pipeline eingefroren*/ end else begin
        if (!rstn) begin
            pc <= 32'd0; id_pc <= 32'd0; id_valid <= 1'b0; id_ifault <= 1'b0;
        end else if (if_inject) begin
            id_pc <= ifault_va; id_valid <= 1'b1; id_ifault <= 1'b1;  // Fetch-Fault
            // pc wird ohnehin vom Trap umgeleitet
        end else begin
            id_pc    <= fetch_addr; id_ifault <= 1'b0;
            // Fehltreffer -> Bubble (auch beim flush-Ziel); sonst flush/normal = gueltig.
            id_valid <= if_miss ? 1'b0 : flush ? 1'b1 : front_hold ? id_valid : 1'b1;
            // flush-Ziel mit Fehltreffer: pc auf das ZIEL (nicht +4), damit der naechste
            // Fetch es nach dem Walk erneut versucht; sonst wie bisher.
            pc       <= flush ? (if_miss ? redirect_pc : redirect_pc4)
                      : (front_hold || if_miss) ? pc
                      :                           pc + 32'd4;
        end
        end
    end

    // ======================================================================
    // ID – Dekodieren, Registerfile lesen, Immediate
    // ======================================================================
    // Bei einer Fetch-Fault-Marke als harmloses NOP dekodieren (der Befehl traept
    // ohnehin in EX mit cause 12); sonst der geholte Befehl.
    wire [31:0] ir   = id_ifault ? 32'h00000013 : imem_rdata;
    wire [6:0]  op   = ir[6:0];
    wire [4:0]  rs1  = ir[19:15];
    wire [4:0]  rs2  = ir[24:20];
    wire [4:0]  rd   = ir[11:7];
    wire [2:0]  f3   = ir[14:12];
    wire        f7b5 = ir[30];

    wire [31:0] imm_i = {{20{ir[31]}}, ir[31:20]};
    wire [31:0] imm_s = {{20{ir[31]}}, ir[31:25], ir[11:7]};
    wire [31:0] imm_b = {{19{ir[31]}}, ir[31], ir[7], ir[30:25], ir[11:8], 1'b0};
    wire [31:0] imm_u = {ir[31:12], 12'd0};
    wire [31:0] imm_j = {{11{ir[31]}}, ir[31], ir[19:12], ir[20], ir[30:21], 1'b0};

    localparam OP_LUI=7'b0110111, OP_AUIPC=7'b0010111, OP_JAL=7'b1101111,
               OP_JALR=7'b1100111, OP_BR=7'b1100011, OP_LOAD=7'b0000011,
               OP_STORE=7'b0100011, OP_IMM=7'b0010011, OP_REG=7'b0110011,
               OP_FENCE=7'b0001111, OP_SYSTEM=7'b1110011, OP_AMO=7'b0101111;

    reg  [31:0] imm;
    reg         reg_write, mem_read, mem_write, alu_src, is_branch, is_jal, is_jalr, is_lui, is_auipc, is_amo;
    always @* begin
        imm=imm_i; reg_write=0; mem_read=0; mem_write=0; alu_src=1;
        is_branch=0; is_jal=0; is_jalr=0; is_lui=0; is_auipc=0; is_amo=0;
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
            OP_FENCE: ;                                          // FENCE/FENCE.I = NOP
            OP_SYSTEM:begin imm=imm_i; reg_write=(f3!=3'b000);   end // CSR schreibt rd
            OP_AMO:   begin imm=32'd0; reg_write=1; is_amo=1;    end // Adresse = rs1+0; rd = alter Wert / SC-Status
            default:  ;
        endcase
    end

    // WB-Register früh deklariert (vom Write-first-Bypass unten gebraucht; vollständige
    // Zuweisung erfolgt im WB-Block):
    reg  [31:0] wb_data;     reg [4:0] memwb_rd; reg memwb_reg_write;
    // Roh-Registerwerte; idex_data_va (dTLB-kritisch) nutzt NUR diese, ohne Bypass-Mux.
    wire [31:0] rv1_raw = (rs1==5'd0)?32'd0:regs[rs1];
    wire [31:0] rv2_raw = (rs2==5'd0)?32'd0:regs[rs2];
    // Write-first-Bypass: schreibt die WB-Stufe dieses Register GERADE zurück, liefere
    // den WB-Wert statt des alten Registerinhalts (behebt Read-during-Write am Regfile,
    // das sonst beim EX-Eintritt einen veralteten idex_rv-Wert einfängt, wenn der
    // Produzent genau in diesem Takt zurückschreibt und danach aus dem Forward-Fenster
    // exmem/memwb herausgelaufen ist – tritt bei mehrtaktigen MDU-Konsumenten auf).
    wire wb_hit1 = memwb_reg_write && (memwb_rd!=5'd0) && (memwb_rd==rs1);
    wire wb_hit2 = memwb_reg_write && (memwb_rd!=5'd0) && (memwb_rd==rs2);
    wire [31:0] rv1 = wb_hit1 ? wb_data : rv1_raw;
    wire [31:0] rv2 = wb_hit2 ? wb_data : rv2_raw;

    // ======================================================================
    // ID/EX-Register
    // ======================================================================
    reg [31:0] idex_pc, idex_ir, idex_rv1, idex_rv2, idex_imm;
    reg [31:0] idex_data_va;   // Lade/Speicher/AMO-Adresse rs1+imm, in ID vorberechnet
                               // (holt die 32-Bit-Carry-Kette aus dem kritischen EX-dTLB-Pfad)
    reg [4:0]  idex_rs1, idex_rs2, idex_rd;
    reg [2:0]  idex_f3;
    reg        idex_f7b5;
    reg        idex_reg_write, idex_mem_read, idex_mem_write, idex_alu_src;
    reg        idex_is_branch, idex_is_jal, idex_is_jalr, idex_is_lui, idex_is_auipc, idex_is_amo;
    reg        idex_ifault;   // Fetch-Fault-Marke -> Instruction-Page-Fault in EX
    reg        idex_valid;
    reg [6:0]  idex_op;

    wire bubble = stall;
    // ex_stall (M in EX) und mem_stall (AMO in MEM) halten den Befehl in EX fest:
    // dann NICHT bubblen und NICHT neu laden. Prioritaet:
    //   flush (Redirect) > halten (ex_stall || mem_stall) > bubble (Interlock).
    wire idex_freeze = ex_stall || mem_stall;
    always @(posedge clk) begin if (mem_wait && rstn) begin /*Bus-Wait: ganze Pipeline eingefroren*/ end else begin
        if (!rstn || flush || (bubble && !idex_freeze)) begin
            idex_reg_write<=0; idex_mem_read<=0; idex_mem_write<=0;
            idex_is_branch<=0; idex_is_jal<=0; idex_is_jalr<=0;
            idex_is_lui<=0; idex_is_auipc<=0; idex_is_amo<=0; idex_ifault<=0; idex_valid<=0;
            idex_rd<=5'd0; idex_op<=7'd0; idex_ir<=32'h00000013;
            idex_pc<=32'd0; idex_rv1<=32'd0; idex_rv2<=32'd0; idex_imm<=32'd0;
            idex_rs1<=5'd0; idex_rs2<=5'd0; idex_f3<=3'd0; idex_f7b5<=1'b0; idex_alu_src<=1'b1;
            idex_data_va<=32'd0;
        end else if (!idex_freeze) begin
            idex_pc<=id_pc; idex_ir<=ir; idex_rv1<=rv1; idex_rv2<=rv2; idex_imm<=imm;
            idex_data_va<=rv1_raw+imm; // Roh-rs1 (kein Bypass-Mux) -> dTLB-Pfad bleibt kurz;
                                       // Speicher-Ops laufen per vollem Interlock, daher
                                       // ist rv1_raw hier immer == rv1 (kein WB-Konflikt).
            idex_rs1<=rs1; idex_rs2<=rs2; idex_rd<=rd; idex_f3<=f3; idex_f7b5<=f7b5;
            idex_reg_write<=reg_write; idex_mem_read<=mem_read; idex_mem_write<=mem_write;
            idex_alu_src<=alu_src; idex_is_branch<=is_branch; idex_is_jal<=is_jal;
            idex_is_jalr<=is_jalr; idex_is_lui<=is_lui; idex_is_auipc<=is_auipc;
            idex_is_amo<=is_amo; idex_ifault<=id_ifault; idex_valid<=id_valid; idex_op<=op;
        end
        end
    end

    // ======================================================================
    // EX – ALU, Branch/Jump, CSR, Trap-Entscheidung  (KEIN Forwarding)
    // ======================================================================
    reg  [31:0] exmem_alu;   reg [4:0] exmem_rd; reg exmem_reg_write;
    // Weitere EX/MEM-Register frueh deklariert (vom MMU-Block als dport_free benoetigt):
    reg [31:0] exmem_wdata; reg [2:0] exmem_f3;
    reg        exmem_mem_read, exmem_mem_write, exmem_mem_to_reg;
    reg        exmem_is_amo; reg [4:0] exmem_amo_f5;

    // ---- EX-Forwarding (Variante 2: ALU/Branch/CSR/MDU; Speicher-Ops bleiben per
    // Interlock, damit idex_data_va aus ID gültig bleibt). Weiterleitung des rd-Werts
    // aus MEM (nur ALU-Produzenten: bei Load hält exmem_alu die Adresse, bei AMO wird
    // das Ergebnis erst am Retire injiziert) und aus WB (wb_data, enthält Load-Daten).
    // MEM hat Vorrang vor WB (neuer). Der Load-Use-Fall bleibt per Interlock (unten).
    wire fwd1_mem = exmem_reg_write && (exmem_rd!=5'd0) && (exmem_rd==idex_rs1)
                    && !exmem_mem_read && !exmem_is_amo;
    wire fwd1_wb  = memwb_reg_write && (memwb_rd!=5'd0) && (memwb_rd==idex_rs1);
    wire fwd2_mem = exmem_reg_write && (exmem_rd!=5'd0) && (exmem_rd==idex_rs2)
                    && !exmem_mem_read && !exmem_is_amo;
    wire fwd2_wb  = memwb_reg_write && (memwb_rd!=5'd0) && (memwb_rd==idex_rs2);
    wire [31:0] fwd_rv1 = fwd1_mem ? exmem_alu : (fwd1_wb ? wb_data : idex_rv1);
    wire [31:0] fwd_rv2 = fwd2_mem ? exmem_alu : (fwd2_wb ? wb_data : idex_rv2);

    wire [31:0] opA     = fwd_rv1;
    wire [31:0] opB_reg = fwd_rv2;
    wire [31:0] opB = idex_alu_src ? idex_imm : opB_reg;

    wire        is_addr   = idex_mem_read || idex_mem_write;        // nur Load/Store (Misalign)
    wire        force_add = is_addr || idex_is_amo;                 // ALU auf ADD: Load/Store/AMO-Adresse
    wire        sub = (idex_op==OP_REG) && idex_f7b5 && !force_add;
    wire [2:0]  alu_f3 = force_add ? 3'b000 : idex_f3;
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

    // ---- CSR lesen ----
    wire [11:0] csr_a = idex_ir[31:20];
    reg [31:0] csr_rdata;
    always @* case (csr_a)
        12'h300: csr_rdata=csr_mstatus; 12'h301: csr_rdata=MISA_RV32IMA;
        12'h302: csr_rdata=csr_medeleg; 12'h303: csr_rdata=csr_mideleg;
        12'h304: csr_rdata=csr_mie;     12'h305: csr_rdata=csr_mtvec;
        12'h340: csr_rdata=csr_mscratch;12'h341: csr_rdata=csr_mepc;
        12'h342: csr_rdata=csr_mcause;  12'h343: csr_rdata=csr_mtval;
        12'h344: csr_rdata=mip_live;    12'hF14: csr_rdata=HARTID;
        12'h100: csr_rdata=csr_mstatus&SSTAT_MASK; 12'h104: csr_rdata=csr_mie&SI_MASK;
        12'h105: csr_rdata=csr_stvec;   12'h140: csr_rdata=csr_sscratch;
        12'h141: csr_rdata=csr_sepc;    12'h142: csr_rdata=csr_scause;
        12'h143: csr_rdata=csr_stval;   12'h144: csr_rdata=mip_live&SI_MASK;
        12'h180: csr_rdata=csr_satp;
        12'hC00,12'hC01,12'hC02: csr_rdata=cyclecnt[31:0];
        12'hC80,12'hC81,12'hC82: csr_rdata=cyclecnt[63:32];
        default: csr_rdata=32'd0;
    endcase
    wire [4:0]  zimm   = idex_rs1;
    wire [31:0] csr_src = idex_f3[2] ? {27'd0,zimm} : opA;   // opA = geforwardetes rs1
    reg [31:0] csr_wval;
    always @* case (idex_f3[1:0])
        2'b01: csr_wval=csr_src; 2'b10: csr_wval=csr_rdata|csr_src;
        2'b11: csr_wval=csr_rdata&~csr_src; default: csr_wval=csr_rdata;
    endcase
    wire ex_is_system = (idex_op==OP_SYSTEM);
    wire ex_is_csr    = ex_is_system && (idex_f3!=3'b000);
    wire csr_do_wr    = ex_is_csr && !((idex_f3[1:0]!=2'b01)&&(idex_rs1==5'd0));

    // ---- System-Unterdecode (f3==0) ----
    wire sys_priv0 = ex_is_system && (idex_f3==3'b000);
    wire is_ecall  = sys_priv0 && (csr_a==12'h000);
    wire is_ebreak = sys_priv0 && (csr_a==12'h001);
    wire is_mret   = sys_priv0 && (csr_a==12'h302);
    wire is_sret   = sys_priv0 && (csr_a==12'h102);
    wire is_wfi    = sys_priv0 && (csr_a==12'h105);
    wire is_sfence = sys_priv0 && (idex_ir[31:25]==7'b0001001);
    wire sys_illegal = sys_priv0 && !(is_ecall||is_ebreak||is_mret||is_sret||is_wfi||is_sfence);

    // ---- bekannte Opcodes (sonst illegal) ----
    reg ex_known;
    always @* case (idex_op)
        OP_LUI,OP_AUIPC,OP_JAL,OP_JALR,OP_BR,OP_LOAD,OP_STORE,
        OP_IMM,OP_REG,OP_FENCE,OP_SYSTEM,OP_AMO: ex_known=1'b1;
        default: ex_known=1'b0;
    endcase

    // ======================================================================
    // M-Extension: mehrtaktige Multiplizier-/Dividier-Einheit (MDU)
    // Haelt die EX-Stufe an (ex_stall), bis das Ergebnis fertig ist; erst dann
    // committet der M-Befehl ins EX/MEM-Register. MUL: 1 Stall-Takt (Produkt
    // kombinatorisch aus gelatchten Operanden). DIV/REM: 2-Phasen-Dividierer
    // (halbe Carry-Kette je Takt, ~64 Takte) wie im Referenzkern.
    // ======================================================================
    wire is_mdu = idex_valid && (idex_op==OP_REG) && (idex_ir[31:25]==7'b0000001);

    reg        mdu_busy, md_is_div, md_fast;
    reg [31:0] md_a, md_b, md_fast_res;
    reg [2:0]  md_f3;
    reg [32:0] dvd_rem; reg [31:0] dvd_quo, dvd_div; reg [5:0] dvd_cnt;
    reg        dvd_neg_q, dvd_neg_r, dvd_is_rem;
    reg        div_ph; reg [32:0] dA_r2; reg [31:0] dA_q2; reg [16:0] dA_dlo; reg dA_bl;
    reg        dB_bh; reg [15:0] dB_dhi; reg [32:0] r2; reg [31:0] q2;

    wire sg_div = (idex_f3==3'b100)||(idex_f3==3'b110);
    wire [31:0] ua = (sg_div && opA[31])     ? (~opA+1'b1)     : opA;
    wire [31:0] ub = (sg_div && opB_reg[31]) ? (~opB_reg+1'b1) : opB_reg;

    wire [63:0]        p_uu = md_a * md_b;
    wire signed [63:0] p_ss = $signed(md_a) * $signed(md_b);
    wire signed [64:0] p_su = $signed(md_a) * $signed({1'b0,md_b});
    reg [31:0] mul_r;
    always @* case (md_f3)
        3'b000: mul_r = p_uu[31:0];  3'b001: mul_r = p_ss[63:32];
        3'b010: mul_r = p_su[63:32]; 3'b011: mul_r = p_uu[63:32];
        default: mul_r = p_uu[31:0];
    endcase

    wire mdu_ready = mdu_busy && ( !md_is_div || md_fast || (dvd_cnt==6'd0) );
    reg [31:0] mdu_result;
    always @* begin
        if      (!md_is_div) mdu_result = mul_r;
        else if (md_fast)    mdu_result = md_fast_res;
        else if (dvd_is_rem) mdu_result = dvd_neg_r ? (~dvd_rem[31:0]+1'b1) : dvd_rem[31:0];
        else                 mdu_result = dvd_neg_q ? (~dvd_quo+1'b1)       : dvd_quo;
    end

    // ex_stall wird weiter unten zugewiesen (MDU-Busy ODER MMU-Walk) – siehe MMU-Block.
    wire mdu_start  = is_mdu && !mdu_busy && !flush && !trap_armed;

    always @(posedge clk) begin if (mem_wait && rstn) begin /*Bus-Wait: ganze Pipeline eingefroren*/ end else begin
        if (!rstn || flush) begin mdu_busy<=1'b0; div_ph<=1'b0; end
        else if (mdu_start) begin
            mdu_busy<=1'b1; md_f3<=idex_f3; md_is_div<=idex_f3[2];
            md_a<=opA; md_b<=opB_reg; md_fast<=1'b0;
            if (idex_f3[2]) begin                        // DIV/REM
                dvd_is_rem<=idex_f3[1];
                dvd_neg_q<=sg_div&&(opA[31]^opB_reg[31]); dvd_neg_r<=sg_div&&opA[31];
                if (opB_reg==32'd0) begin                // Division durch 0
                    md_fast<=1'b1; md_fast_res<=idex_f3[1]?opA:32'hFFFFFFFF;
                end else if (sg_div && opA==32'h80000000 && opB_reg==32'hFFFFFFFF) begin
                    md_fast<=1'b1; md_fast_res<=idex_f3[1]?32'd0:32'h80000000; // signierter Ueberlauf
                end else begin
                    dvd_rem<=33'd0; dvd_quo<=ua; dvd_div<=ub; dvd_cnt<=6'd32; div_ph<=1'b0;
                end
            end
        end else if (mdu_busy) begin
            if (!md_is_div || md_fast) mdu_busy<=1'b0;   // MUL / DIV-Sonderfall: 1 Takt
            else if (dvd_cnt!=6'd0) begin
                if (!div_ph) begin
                    r2={dvd_rem[31:0],dvd_quo[31]}; q2={dvd_quo[30:0],1'b0};
                    dA_r2<=r2; dA_q2<=q2;
                    {dA_bl,dA_dlo} <= {1'b0,r2[16:0]} - {1'b0,dvd_div[16:0]};
                    div_ph<=1'b1;
                end else begin
                    {dB_bh,dB_dhi} = {1'b0,dA_r2[32:17]} - {1'b0,dvd_div[31:17]} - {16'd0,dA_bl};
                    q2 = dA_q2;
                    if (!dB_bh) begin q2[0]=1'b1; dvd_rem<={dB_dhi,dA_dlo}; end
                    else                          dvd_rem<=dA_r2;
                    dvd_quo<=q2; dvd_cnt<=dvd_cnt-6'd1; div_ph<=1'b0;
                end
            end else mdu_busy<=1'b0;                     // DIV fertig (dvd_cnt==0)
        end
        end
    end

    // ======================================================================
    // Sv32-MMU – Datenseite: Uebersetzung in EX (praezise Page-Faults als
    // EX-Exception), dTLB + gemeinsamer Page-Table-Walker am Datenport.
    // Fetch bleibt vorerst ohne Uebersetzung (Stufe 4b). Bare-Mode (satp.MODE=0
    // oder effektiv M-Mode) = Identitaet -> Verhalten wie bisher.
    // ======================================================================
    wire [31:0] data_va = idex_data_va;          // virtuelle Lade/Speicher/AMO-Adresse (in ID vorberechnet)
    wire is_data_mem = idex_valid && (idex_mem_read || idex_mem_write || idex_is_amo);
    wire [1:0] dacc = (idex_is_amo || idex_mem_write) ? 2'd2 : 2'd1;  // Store/AMO=2, Load=1

    wire        mprv  = csr_mstatus[17];
    wire [1:0]  eff_d = mprv ? csr_mstatus[12:11] : priv;
    wire        mmu_en_d = csr_satp[31] && (eff_d != PRV_M);

    // Rechtepruefung (acc 0=fetch 1=load 2=store), wie Referenzkern (MXR=[19], SUM=[18]).
    function perm_ok; input [31:0] pte; input [1:0] acc; input [1:0] ep;
        reg base, u;
        begin
            u = pte[4];
            base = (acc==2'd0) ? pte[3] : (acc==2'd2) ? pte[2] : (pte[1] | (csr_mstatus[19]&pte[3]));
            if (ep==PRV_U)      perm_ok = base & u;
            else if (ep==PRV_S) perm_ok = u ? (base & (acc!=2'd0) & csr_mstatus[18]) : base;
            else                perm_ok = base;    // M (nur per MPRV erreichbar)
        end
    endfunction

    // ---- dTLB (16 Eintraege, direkt-abgebildet, Index va[15:12]) ----
    localparam DTLBN=16;
    reg        dtlb_v   [0:DTLBN-1];
    reg [19:0] dtlb_tag [0:DTLBN-1];     // VPN = va[31:12]
    reg [31:0] dtlb_pte [0:DTLBN-1];     // Leaf-PTE (mit gesetzten A/D)
    reg [31:0] dtlb_pa  [0:DTLBN-1];     // phys. Adresse des Leaf-PTE (A/D-Rueckschreiben)
    reg        dtlb_sup [0:DTLBN-1];     // Superpage (4 MB)?
    integer kk; initial for (kk=0;kk<DTLBN;kk=kk+1)
        begin dtlb_v[kk]=0; dtlb_tag[kk]=0; dtlb_pte[kk]=0; dtlb_pa[kk]=0; dtlb_sup[kk]=0; end

    wire [3:0]  dti    = data_va[15:12];
    wire        dt_hit = dtlb_v[dti] && (dtlb_tag[dti]==data_va[31:12]);
    wire [31:0] dt_pte = dtlb_pte[dti];
    wire        dt_sup = dtlb_sup[dti];
    wire [31:0] dt_pa  = dt_sup ? {dt_pte[29:20], data_va[21:0]}
                                : {dt_pte[29:10], data_va[11:0]};
    wire        dt_perm  = perm_ok(dt_pte, dacc, eff_d);
    wire        dt_adok  = dt_pte[6] && ((dacc!=2'd2) || dt_pte[7]);
    wire        dt_usable = dt_hit && dt_perm && dt_adok;

    // Uebersetzte phys. Adresse fuer den Datenzugriff (Bare-Mode = VA):
    wire [31:0] mem_pa = mmu_en_d ? dt_pa : data_va;

    // ---- Page-Table-Walker (PTW) am Datenport (Daten- UND Fetch-Walks) ----
    localparam PTW_IDLE=3'd0, PTW_L1C=3'd1, PTW_L2R=3'd2, PTW_L2C=3'd3, PTW_ADR=3'd4, PTW_ADC=3'd5;
    reg [2:0]  ptw_state;
    reg [31:0] ptw_l1addr, ptw_l2addr, ptw_leafaddr, ptw_adpte, ptw_va_r;
    reg [1:0]  ptw_acc_r;
    reg        ptw_fault;      // Daten-Walk endete mit Fault (-> page_fault_d)
    reg        ptw_is_fetch;   // laufender Walk ist ein Fetch-Walk (fuellt iTLB)

    wire ptw_busy = (ptw_state != PTW_IDLE);
    wire dport_free = !mem_stall && !exmem_mem_read && !exmem_mem_write && !exmem_is_amo;

    wire dt_perm_fault = mmu_en_d && is_data_mem && dt_hit && !dt_perm;  // Treffer ohne Recht -> sofort
    wire page_fault_d  = dt_perm_fault || ptw_fault;                     // -> EX-Exception (Daten)
    wire need_walk     = mmu_en_d && is_data_mem && !dt_usable && !dt_perm_fault && !ptw_fault;

    // Daten-Walk hat Vorrang vor Fetch-Walk (aelterer Befehl); ein Walk gleichzeitig.
    wire ptw_start_data  = (ptw_state==PTW_IDLE) && need_walk && dport_free && !flush && !trap_armed;
    wire ptw_start_fetch = (ptw_state==PTW_IDLE) && if_miss && dport_free && !ptw_start_data
                           && !ifault_pend && !flush && !trap_armed;
    wire ptw_start       = ptw_start_data || ptw_start_fetch;
    wire [31:0] ptw_startva = ptw_start_data ? data_va : fetch_addr;

    // Fetch-Walk friert EX mit ein (ptw_busy), damit kein Load in MEM gelangt.
    assign ex_stall = (is_mdu && !mdu_ready) || ptw_busy || need_walk;

    wire [31:0] pte1_sel = {csr_satp[19:0],12'b0} + {20'b0, ptw_startva[31:22], 2'b0};

    // dTLB-Flush bei satp-Write / SFENCE.VMA. ex_trap wird hier bewusst NICHT
    // geprueft (ist erst spaeter definiert); ein evtl. zu frueher Flush ist
    // harmlos, weil die TLB nur ein Cache ist und bei Bedarf neu gefuellt wird.
    wire dtlb_flush = idex_valid && !mem_stall && !trap_armed &&
                      ((ex_is_csr && csr_do_wr && (csr_a==12'h180)) || is_sfence);

    // PTW-Override des Datenports (nur aus gelatchten Registern -> kurzer Pfad).
    reg [31:0] ptw_addr, ptw_wdata; reg [3:0] ptw_wstrb; reg ptw_drive;
    always @* begin
        ptw_drive=1'b0; ptw_addr=32'd0; ptw_wdata=32'd0; ptw_wstrb=4'd0;
        case (ptw_state)
            PTW_IDLE: if (ptw_start) begin ptw_drive=1'b1; ptw_addr=pte1_sel; end
            PTW_L2R:  begin ptw_drive=1'b1; ptw_addr=ptw_l2addr; end
            PTW_ADR:  begin ptw_drive=1'b1; ptw_addr=ptw_leafaddr; ptw_wdata=ptw_adpte; ptw_wstrb=4'hF; end
            default:  ;
        endcase
    end

    // Walk-Fault: fuer Fetch -> Instruction-Page-Fault einschleusen, sonst Daten-Fault.
    task ptw_fault_set; begin
        if (ptw_is_fetch) begin ifault_pend<=1'b1; ifault_va<=ptw_va_r; end
        else ptw_fault<=1'b1;
        ptw_state<=PTW_IDLE;
    end endtask

    task dtlb_commit; input [31:0] pte; input [31:0] pteaddr; input sup;
        reg [31:0] adpte;
        begin
        if (!perm_ok(pte, ptw_acc_r, ptw_is_fetch ? priv : eff_d)) ptw_fault_set;
        else begin
            adpte = pte | 32'h40 | ((ptw_acc_r==2'd2)?32'h80:32'h0);  // A immer, D bei Store/AMO
            if (ptw_is_fetch) begin                       // iTLB (ein Eintrag) fuellen
                itlb_v<=1'b1; itlb_vpn<=ptw_va_r[31:12]; itlb_ppn<=pte[29:10]; itlb_sup<=sup;
                if (!pte[6]) begin ptw_leafaddr<=pteaddr; ptw_adpte<=adpte; ptw_state<=PTW_ADR; end
                else ptw_state<=PTW_IDLE;                 // (D nie bei Fetch, acc=0)
            end else begin                                // dTLB fuellen
                dtlb_v  [ptw_va_r[15:12]] <= 1'b1;
                dtlb_tag[ptw_va_r[15:12]] <= ptw_va_r[31:12];
                dtlb_pte[ptw_va_r[15:12]] <= adpte;
                dtlb_pa [ptw_va_r[15:12]] <= pteaddr;
                dtlb_sup[ptw_va_r[15:12]] <= sup;
                if (!pte[6] || (ptw_acc_r==2'd2 && !pte[7])) begin
                    ptw_leafaddr<=pteaddr; ptw_adpte<=adpte; ptw_state<=PTW_ADR;
                end else ptw_state<=PTW_IDLE;
            end
        end
        end
    endtask

    always @(posedge clk) begin if (mem_wait && rstn) begin /*Bus-Wait: ganze Pipeline eingefroren*/ end else begin
        if (!rstn) begin
            ptw_state<=PTW_IDLE; ptw_fault<=1'b0; ptw_is_fetch<=1'b0;
            ifault_pend<=1'b0; itlb_v<=1'b0;
            for (kk=0;kk<DTLBN;kk=kk+1) dtlb_v[kk]<=1'b0;
        end else if (dtlb_flush) begin                      // satp-Write / SFENCE.VMA
            for (kk=0;kk<DTLBN;kk=kk+1) dtlb_v[kk]<=1'b0;
            itlb_v<=1'b0; ptw_state<=PTW_IDLE; ptw_fault<=1'b0;
        end else if (flush || trap_armed) begin
            ptw_state<=PTW_IDLE; ptw_fault<=1'b0; ifault_pend<=1'b0; // Redirect/Trap -> Walk/Fault-Pend aus
        end else begin
            case (ptw_state)
                PTW_IDLE: if (ptw_start) begin
                    ptw_va_r<=ptw_startva; ptw_acc_r<=(ptw_start_data?dacc:2'd0);
                    ptw_is_fetch<=ptw_start_fetch; ptw_l1addr<=pte1_sel;
                    ptw_state<=PTW_L1C;                      // L1-Lesen praesentiert (Override)
                end
                PTW_L1C: begin                               // Wurzel-PTE gueltig
                    if (!dmem_rdata[0] || (dmem_rdata[2] && !dmem_rdata[1])) ptw_fault_set;
                    else if (dmem_rdata[1] || dmem_rdata[3]) begin           // Leaf = 4-MB-Superpage
                        if (dmem_rdata[19:10]!=10'd0) ptw_fault_set;
                        else dtlb_commit(dmem_rdata, ptw_l1addr, 1'b1);
                    end else begin                                           // Zeiger -> Ebene 0
                        ptw_l2addr <= {dmem_rdata[29:10],12'b0} + {20'b0, ptw_va_r[21:12], 2'b0};
                        ptw_state  <= PTW_L2R;
                    end
                end
                PTW_L2R: ptw_state<=PTW_L2C;                 // L2-Lesen praesentiert (Override)
                PTW_L2C: begin
                    if (!dmem_rdata[0] || (dmem_rdata[2]&&!dmem_rdata[1]) || !(dmem_rdata[1]||dmem_rdata[3]))
                        ptw_fault_set;
                    else dtlb_commit(dmem_rdata, ptw_l2addr, 1'b0);
                end
                PTW_ADR: ptw_state<=PTW_ADC;                 // A/D-Rueckschreiben praesentiert
                PTW_ADC: ptw_state<=PTW_IDLE;                // fertig – TLB ist gefuellt
                default: ptw_state<=PTW_IDLE;
            endcase
        end
        end
    end

    // ---- EX-Ergebnis (normaler Writeback-Wert) ----
    reg [31:0] ex_result;
    always @* begin
        if (idex_is_jal || idex_is_jalr) ex_result = idex_pc + 32'd4;
        else if (idex_is_lui)            ex_result = idex_imm;
        else if (idex_is_auipc)          ex_result = idex_pc + idex_imm;
        else if (ex_is_csr)              ex_result = csr_rdata;     // csrr* -> alter CSR-Wert
        else if (is_mdu)                 ex_result = mdu_result;    // MUL/DIV/REM
        else if (is_data_mem)            ex_result = mem_pa;        // uebersetzte phys. Adresse
        else                             ex_result = alu;
    end

    // ---- Sprungziel + Instruction-Address-Misaligned ----
    wire do_branch = idex_valid && idex_is_branch && take_branch;
    wire do_jal    = idex_valid && idex_is_jal;
    wire do_jalr   = idex_valid && idex_is_jalr;
    wire ctrl_taken = do_branch || do_jal || do_jalr;
    wire [31:0] ctrl_target = do_jalr ? ((opA + idex_imm) & ~32'd1)
                                      : (idex_pc + idex_imm);
    // Misalign nur aus den untersten 2 Bits (2-Bit-Addierer, KEINE 32-Bit-
    // Carry-Kette und NICHT ueber den ex_result-Mux -> kurzer Pfad zum Trap-Reg).
    wire [1:0] ctgt_lo = idex_is_jalr ? (opA[1:0]+idex_imm[1:0])
                                      : (idex_pc[1:0]+idex_imm[1:0]);
    wire instr_misalign = ctrl_taken && (idex_is_jalr ? ctgt_lo[1] : (ctgt_lo!=2'b00));

    // ---- Lade/Speicher-Adresse + Misalignment ----
    // tval braucht die volle Adresse, aber NICHT ueber den ex_result-Mux -> eigener
    // Addierer (kuerzerer Pfad ins tr_tval-Register).
    wire [31:0] addr_ls = data_va;               // volle (virtuelle) Adresse NUR fuer tval
    wire [1:0]  addr_lo = idex_rv1[1:0] + idex_imm[1:0];   // Low-Bits fuer Misalign
    wire ls_half = (idex_f3[1:0]==2'b01);
    wire ls_word = (idex_f3[1:0]==2'b10);
    wire ex_misalign = is_addr && idex_valid &&
                       ((ls_word && addr_lo!=2'b00) || (ls_half && addr_lo[0]));
    wire mis_load  = ex_misalign && idex_mem_read;
    wire mis_store = ex_misalign && idex_mem_write;

    // ---- Interrupts (wie Referenzkern) ----
    wire gie_m=csr_mstatus[3], gie_s=csr_mstatus[1];
    wire [31:0] irq_act = mip_live & csr_mie;
    wire m_on=(priv<PRV_M)||(priv==PRV_M&&gie_m);
    wire [31:0] irq_m=irq_act&~csr_mideleg, irq_s=irq_act&csr_mideleg;
    wire s_on=(priv<PRV_S)||(priv==PRV_S&&gie_s);
    wire take_irq_m=m_on&&(irq_m!=0);
    wire take_irq_s=s_on&&(priv<=PRV_S)&&(irq_s!=0);
    wire take_irq_raw=take_irq_m||take_irq_s;
    reg [3:0] irq_num;
    always @* begin
        if(irq_m[11]) irq_num=11; else if(irq_m[3]) irq_num=3; else if(irq_m[7]) irq_num=7;
        else if(irq_s[9]) irq_num=9; else if(irq_s[1]) irq_num=1; else if(irq_s[5]) irq_num=5;
        else irq_num=0;
    end
    wire irq_to_s = take_irq_s && !take_irq_m;

    // ---- Exception-Bestimmung (synchron, fuer den Befehl in EX) ----
    reg [3:0]  exc_cause; reg [31:0] exc_tval; reg exc_valid;
    always @* begin
        exc_valid=1'b0; exc_cause=4'd0; exc_tval=32'd0;
        if (idex_valid) begin
            if (idex_ifault)   begin exc_valid=1; exc_cause=4'd12; exc_tval=idex_pc; end // Instruction-Page-Fault
            else if (!ex_known || sys_illegal) begin exc_valid=1; exc_cause=4'd2; exc_tval=idex_ir; end
            else if (is_ecall)  begin exc_valid=1; exc_cause=(priv==PRV_M)?4'd11:(priv==PRV_S)?4'd9:4'd8; exc_tval=32'd0; end
            else if (is_ebreak) begin exc_valid=1; exc_cause=4'd3;  exc_tval=idex_pc; end
            else if (instr_misalign) begin exc_valid=1; exc_cause=4'd0; exc_tval=ctrl_target; end
            else if (mis_load)  begin exc_valid=1; exc_cause=4'd4;  exc_tval=addr_ls; end
            else if (mis_store) begin exc_valid=1; exc_cause=4'd6;  exc_tval=addr_ls; end
            else if (page_fault_d) begin exc_valid=1;  // Sv32-Page-Fault (Daten)
                exc_cause=(dacc==2'd2)?4'd15:4'd13; exc_tval=addr_ls; end
        end
    end

    // Interrupt hat Vorrang vor synchroner Exception desselben Befehls.
    wire take_irq  = idex_valid && take_irq_raw && !mdu_busy && !mem_stall; // kein IRQ mitten in M (mdu_busy) oder waehrend ein AMO MEM haelt
    wire ex_trap   = take_irq || exc_valid;          // Trap in EX genommen
    // EX-Befehl committet NICHT, wenn er selbst traept (ex_trap) ODER wenn ein
    // bereits bewaffneter Trap-Redirect ihn diesen Takt verwirft (trap_armed).
    wire ex_squash = ex_trap || trap_armed;
    wire do_mret_v = idex_valid && is_mret && !ex_trap;
    wire do_sret_v = idex_valid && is_sret && !ex_trap;
    // CSR-Schreibzugriffe, die Fetch/Translation/priv beeinflussen -> juengere neu holen.
    wire csr_redir = idex_valid && ex_is_csr && csr_do_wr &&
                     ((csr_a==12'h180)||(csr_a==12'h300)||(csr_a==12'h100)) ;
    wire sfence_redir = idex_valid && is_sfence;

    // ---- System-Ereignis in EX: ueber ZWEI Takte verarbeitet ----
    // FMAX: Die tiefe Trap-Kombinatorik (Cause-Prioritaet -> medeleg-Lookup ->
    // Vektor-Auswahl) darf nicht am Takt T in den Fetch laufen. Darum:
    //   Takt T   : nur die rohen Zutaten (Cause/int/tval/epc/Delegation) latchen,
    //              trap_armed setzen; mret/sret/CSR-Writes committen HIER.
    //   Takt T+1 : aus den Registern Vektor + CSR-Trap-Update + Redirect (kurz).
    wire trap_is_int = take_irq;
    wire [3:0] trap_cause = take_irq ? irq_num : exc_cause;

    wire sys_event = !trap_armed && !mem_stall && idex_valid &&
                     (ex_trap || do_mret_v || do_sret_v || csr_redir || sfence_redir);
    // Ziel fuer die NICHT-Trap-Ereignisse (mret/sret/csr/sfence): flach, am Takt T.
    wire [31:0] sys_target_nt = do_mret_v ? csr_mepc
                              : do_sret_v ? csr_sepc
                              :             (idex_pc + 32'd4);

    // Rohe Trap-Register (am Takt T gelatcht):
    reg        tr_is_trap, tr_int, tr_to_s;
    reg [3:0]  tr_cause;
    reg [31:0] tr_tval, tr_epc;

    // Takt T+1: Delegation + Vektor aus Registern (kurzer Pfad -> Fetch).
    wire deleg_t1 = (priv<PRV_M) && (tr_int ? tr_to_s : csr_medeleg[tr_cause]);
    wire [31:0] trap_vec_t1 = deleg_t1 ? {csr_stvec[31:2],2'b00} : {csr_mtvec[31:2],2'b00};
    wire [31:0] t1_target = tr_is_trap ? trap_vec_t1 : trap_pc_r;

    // Branch/Jump bleiben KOMBINATORISCH (schneller Pfad wie im RV32I-Kern);
    // der registrierte Trap-Redirect (trap_armed) hat Vorrang.
    wire br_flush = ctrl_taken && !trap_armed && !mem_stall;
    assign flush  = br_flush || trap_armed;
    assign redirect_pc  = trap_armed ? t1_target          : ctrl_target;
    assign redirect_pc4 = trap_armed ? (t1_target+32'd4)  : (ctrl_target + 32'd4);

    always @(posedge clk) begin if (mem_wait && rstn) begin /*Bus-Wait: ganze Pipeline eingefroren*/ end else begin
        if (!rstn) trap_armed <= 1'b0;
        else if (sys_event) begin
            trap_armed <= 1'b1;
            tr_is_trap <= ex_trap;
            tr_int     <= trap_is_int;
            tr_to_s    <= irq_to_s;
            tr_cause   <= trap_cause;
            tr_tval    <= (take_irq ? 32'd0 : exc_tval);
            tr_epc     <= idex_pc;
            trap_pc_r  <= sys_target_nt;              // fuer mret/sret/csr
            trap_pc4_r <= sys_target_nt + 32'd4;      // (ungenutzt fuer Trap-Fall)
        end else trap_armed <= 1'b0;
        end
    end

    // ======================================================================
    // CSR / priv / Trap – sequentielle Aktualisierung (in-order in EX)
    // ======================================================================
    reg [31:0] ms_n;
    integer tc;
    always @(posedge clk) begin if (mem_wait && rstn) begin /*Bus-Wait: ganze Pipeline eingefroren*/ end else begin
        if (!rstn) begin
            priv<=PRV_M;
            csr_mstatus<=0; csr_mtvec<=0; csr_mepc<=0; csr_mcause<=0; csr_mtval<=0;
            csr_mscratch<=0; csr_mie<=0; csr_mip<=0; csr_medeleg<=0; csr_mideleg<=0;
            csr_stvec<=0; csr_sepc<=0; csr_scause<=0; csr_stval<=0; csr_sscratch<=0; csr_satp<=0;
        end else if (trap_armed) begin
            // Takt T+1: Trap-Fall wendet CSR an (mret/sret/csr liefen schon am Takt T).
            if (tr_is_trap) begin
                if (deleg_t1) begin
                    csr_sepc<=tr_epc; csr_scause<={tr_int,27'd0,tr_cause}; csr_stval<=tr_tval;
                    ms_n=csr_mstatus; ms_n[5]=ms_n[1]; ms_n[1]=1'b0; ms_n[8]=priv[0];
                    csr_mstatus<=ms_n; priv<=PRV_S;
                end else begin
                    csr_mepc<=tr_epc; csr_mcause<={tr_int,27'd0,tr_cause}; csr_mtval<=tr_tval;
                    ms_n=csr_mstatus; ms_n[7]=ms_n[3]; ms_n[3]=1'b0; ms_n[12:11]=priv;
                    csr_mstatus<=ms_n; priv<=PRV_M;
                end
            end
        end else if (!ex_trap && !mem_stall) begin   // Takt T: normaler Commit (nicht wenn traept / nicht waehrend MEM-Stall)
            if (do_mret_v) begin
                ms_n=csr_mstatus; priv<=ms_n[12:11]; ms_n[3]=ms_n[7]; ms_n[7]=1'b1; ms_n[12:11]=PRV_U;
                csr_mstatus<=ms_n;
            end else if (do_sret_v) begin
                ms_n=csr_mstatus; priv<={1'b0,ms_n[8]}; ms_n[1]=ms_n[5]; ms_n[5]=1'b1; ms_n[8]=1'b0;
                csr_mstatus<=ms_n;
            end else if (idex_valid && ex_is_csr && csr_do_wr) begin
                case (csr_a)
                    12'h300: csr_mstatus<=csr_wval; 12'h302: csr_medeleg<=csr_wval;
                    12'h303: csr_mideleg<=csr_wval; 12'h304: csr_mie<=csr_wval;
                    12'h305: csr_mtvec<=csr_wval;   12'h340: csr_mscratch<=csr_wval;
                    12'h341: csr_mepc<=csr_wval;    12'h342: csr_mcause<=csr_wval;
                    12'h343: csr_mtval<=csr_wval;   12'h344: csr_mip<=csr_wval;
                    12'h100: csr_mstatus<=(csr_mstatus&~SSTAT_MASK)|(csr_wval&SSTAT_MASK);
                    12'h104: csr_mie<=(csr_mie&~SI_MASK)|(csr_wval&SI_MASK);
                    12'h105: csr_stvec<=csr_wval;   12'h140: csr_sscratch<=csr_wval;
                    12'h141: csr_sepc<=csr_wval;    12'h142: csr_scause<=csr_wval;
                    12'h143: csr_stval<=csr_wval;   12'h144: csr_mip<=(csr_mip&~SI_MASK)|(csr_wval&SI_MASK);
                    12'h180: csr_satp<=csr_wval;    default: ;
                endcase
            end
        end
        end
    end

    // ======================================================================
    // EX/MEM-Register
    // ======================================================================
    // (exmem_wdata/f3/mem_read/mem_write/mem_to_reg/is_amo/amo_f5 oben deklariert)
    // mem_stall (AMO laeuft in MEM) HAELT das EX/MEM-Register fest, damit der AMO
    // drinbleibt, bis seine Speichersequenz fertig ist.
    always @(posedge clk) begin if (mem_wait && rstn) begin /*Bus-Wait: ganze Pipeline eingefroren*/ end else begin
        if (!rstn) begin
            exmem_alu<=32'd0; exmem_rd<=5'd0; exmem_reg_write<=0;
            exmem_mem_read<=0; exmem_mem_write<=0; exmem_mem_to_reg<=0;
            exmem_wdata<=32'd0; exmem_f3<=3'd0; exmem_is_amo<=0; exmem_amo_f5<=5'd0;
        end else if (!mem_stall) begin
            exmem_alu       <= ex_result;
            exmem_rd        <= idex_rd;
            exmem_reg_write <= idex_reg_write && idex_valid && !ex_squash && !ex_stall;
            exmem_mem_read  <= idex_mem_read  && idex_valid && !ex_squash && !ex_stall;
            exmem_mem_write <= idex_mem_write && idex_valid && !ex_squash && !ex_stall;
            exmem_mem_to_reg<= idex_mem_read;
            exmem_wdata     <= opB_reg;
            exmem_f3        <= idex_f3;
            exmem_is_amo    <= idex_is_amo && idex_valid && !ex_squash && !ex_stall;
            exmem_amo_f5    <= idex_ir[31:27];
        end
        end
    end

    // ======================================================================
    // A-Extension: AMO / LR / SC als Read-Modify-Write in MEM.
    // Der AMO bleibt im EX/MEM-Register (mem_stall), waehrend die Sequenz laeuft:
    //   AMO:    IDLE(lesen) -> RD(rechnen+schreiben) -> WR(retire, rd=alt)
    //   LR:     IDLE(lesen) -> RD(retire, Reservation setzen, rd=geladen)
    //   SC-hit: IDLE(rs2 schreiben) -> WR(retire, rd=0)
    //   SC-miss:IDLE(retire, rd=1)   (kein Speicherzugriff, 1 Takt)
    // Single-Hart: Reservation nur bei LR gesetzt, bei SC geloescht (wie Referenzkern).
    // Synchroner 1-Takt-Speicher: Adresse praesentieren -> Daten im Folgetakt.
    // ======================================================================
    localparam AMO_IDLE=2'd0, AMO_RD=2'd1, AMO_WR=2'd2;
    reg [1:0]  amo_state;
    reg [31:0] amo_old;                        // geladener Wert (-> rd bei AMO)
    reg        res_valid; reg [31:0] res_addr; // LR/SC-Reservation

    wire is_lr  = (exmem_amo_f5==5'b00010);
    wire is_sc  = (exmem_amo_f5==5'b00011);
    wire sc_hit = is_sc && res_valid && (res_addr==exmem_alu);

    function [31:0] amo_calc; input [4:0] f5; input [31:0] o; input [31:0] d;
        case (f5)
            5'b00001: amo_calc = d;                               // SWAP
            5'b00000: amo_calc = o + d;                           // ADD
            5'b00100: amo_calc = o ^ d;                           // XOR
            5'b01100: amo_calc = o & d;                           // AND
            5'b01000: amo_calc = o | d;                           // OR
            5'b10000: amo_calc = ($signed(o)<$signed(d)) ? o : d; // MIN
            5'b10100: amo_calc = ($signed(o)>$signed(d)) ? o : d; // MAX
            5'b11000: amo_calc = (o<d) ? o : d;                   // MINU
            5'b11100: amo_calc = (o>d) ? o : d;                   // MAXU
            default:  amo_calc = d;
        endcase
    endfunction

    // AMO verlaesst MEM (retire) in diesem Takt:
    wire amo_retire = exmem_is_amo && (
           (amo_state==AMO_IDLE && is_sc && !sc_hit) ||   // SC-miss
           (amo_state==AMO_RD   && is_lr)             ||   // LR fertig
           (amo_state==AMO_WR) );                          // AMO/SC-hit geschrieben
    assign mem_stall = exmem_is_amo && !amo_retire;

    // Rueckschreibwert fuer rd:
    reg [31:0] amo_wb_val;
    always @* begin
        if      (amo_state==AMO_IDLE) amo_wb_val = 32'd1;              // SC-miss -> Fehler
        else if (amo_state==AMO_RD)   amo_wb_val = dmem_rdata;         // LR -> geladener Wert
        else                          amo_wb_val = is_sc ? 32'd0 : amo_old; // SC-hit=0 / AMO=alt
    end

    // Schreibzugriff des AMO (sonst nur lesen = wstrb 0):
    wire amo_do_write = exmem_is_amo && (
           (amo_state==AMO_IDLE && sc_hit) ||                        // SC-hit: rs2 schreiben
           (amo_state==AMO_RD   && !is_lr && !is_sc) );              // AMO: Ergebnis schreiben
    wire [31:0] amo_wdata = (amo_state==AMO_IDLE) ? exmem_wdata      // SC: rs2
                          : amo_calc(exmem_amo_f5, dmem_rdata, exmem_wdata);

    always @(posedge clk) begin if (mem_wait && rstn) begin /*Bus-Wait: ganze Pipeline eingefroren*/ end else begin
        if (!rstn) begin amo_state<=AMO_IDLE; res_valid<=1'b0; end
        else if (exmem_is_amo) begin
            case (amo_state)
                AMO_IDLE: begin
                    if (is_sc) begin
                        res_valid <= 1'b0;                       // SC loescht Reservation immer
                        amo_state <= sc_hit ? AMO_WR : AMO_IDLE;
                    end else amo_state <= AMO_RD;                // AMO/LR: Lesen laeuft
                end
                AMO_RD: begin
                    amo_old <= dmem_rdata;
                    if (is_lr) begin res_valid<=1'b1; res_addr<=exmem_alu; amo_state<=AMO_IDLE; end
                    else amo_state <= AMO_WR;                    // AMO: Schreiben praesentiert
                end
                AMO_WR:  amo_state <= AMO_IDLE;
                default: amo_state <= AMO_IDLE;
            endcase
        end
        end
    end

    // ======================================================================
    // MEM – Datenspeicher-Zugriff (mit Byte/Half-Formatierung); AMO uebersteuert.
    // ======================================================================
    wire [1:0] sboff = exmem_alu[1:0];
    always @* begin
        dmem_addr  = exmem_alu;
        dmem_wdata = exmem_wdata;
        dmem_wstrb = 4'b0000;
        if (ptw_drive) begin                 // PTW hat Vorrang (Pipeline ist dann eingefroren)
            dmem_addr  = ptw_addr;
            dmem_wdata = ptw_wdata;
            dmem_wstrb = ptw_wstrb;
        end else if (exmem_is_amo) begin
            dmem_wdata = amo_wdata;
            dmem_wstrb = amo_do_write ? 4'b1111 : 4'b0000;
        end else begin
            case (exmem_f3)
                3'b000: dmem_wdata = {4{exmem_wdata[7:0]}};
                3'b001: dmem_wdata = {2{exmem_wdata[15:0]}};
                default: dmem_wdata = exmem_wdata;
            endcase
            if (exmem_mem_write) begin
                case (exmem_f3)
                    3'b000: dmem_wstrb = 4'b0001 << sboff;
                    3'b001: dmem_wstrb = sboff[1] ? 4'b1100 : 4'b0011;
                    default: dmem_wstrb = 4'b1111;
                endcase
            end
        end
    end

    // ======================================================================
    // MEM/WB-Register
    // ======================================================================
    reg [31:0] memwb_alu; reg memwb_mem_to_reg; reg [2:0] memwb_f3;
    always @(posedge clk) begin if (mem_wait && rstn) begin /*Bus-Wait: ganze Pipeline eingefroren*/ end else begin
        if (!rstn) begin
            memwb_alu<=32'd0; memwb_rd<=5'd0; memwb_reg_write<=0; memwb_mem_to_reg<=0; memwb_f3<=0;
        end else begin
            // AMO liefert seinen rd-Wert am Retire-Takt (mem_stall=0); waehrend der
            // AMO-Sequenz (mem_stall=1) ein Bubble, sonst normaler Durchlauf.
            memwb_alu        <= exmem_is_amo ? amo_wb_val : exmem_alu;
            memwb_rd         <= exmem_rd;
            memwb_reg_write  <= exmem_reg_write && !mem_stall;
            memwb_mem_to_reg <= exmem_is_amo ? 1'b0 : exmem_mem_to_reg;
            memwb_f3         <= exmem_f3;
        end
        end
    end

    // ======================================================================
    // WB – Writeback (Lade-Formatierung je nach f3)
    // ======================================================================
    wire [1:0]  lboff = memwb_alu[1:0];
    wire [7:0]  ld_b  = dmem_rdata[8*lboff +: 8];
    wire [15:0] ld_h  = lboff[1] ? dmem_rdata[31:16] : dmem_rdata[15:0];
    reg [31:0] ld_data;
    always @* case (memwb_f3)
        3'b000: ld_data={{24{ld_b[7]}},ld_b};
        3'b001: ld_data={{16{ld_h[15]}},ld_h};
        3'b010: ld_data=dmem_rdata;
        3'b100: ld_data={24'd0,ld_b};
        3'b101: ld_data={16'd0,ld_h};
        default: ld_data=dmem_rdata;
    endcase
    always @* wb_data = memwb_mem_to_reg ? ld_data : memwb_alu;

    always @(posedge clk) begin if (mem_wait && rstn) begin /*Bus-Wait: ganze Pipeline eingefroren*/ end else begin
        if (memwb_reg_write && memwb_rd!=5'd0)
            regs[memwb_rd] <= wb_data;
        end
    end
    assign dbg_wb = wb_data;
    // AMO belegt den Datenport ueber seine ganze Read-Modify-Write-Sequenz hinweg:
    assign amo_hold = exmem_is_amo;
    // Fetch ist immer aktiv (Kern praesentiert jeden Takt eine Befehlsadresse).
    assign imem_valid = 1'b1;
    // Datenport-Transaktion aktiv: PTW-Walk, normaler Load/Store oder AMO/LR/SC.
    assign dmem_valid = ptw_drive || exmem_mem_read || exmem_mem_write || exmem_is_amo;

    // ======================================================================
    // Hazard-Erkennung: Interlock-Stall (ohne Forwarding)
    // ======================================================================
    wire uses_rs1 = (op==OP_JALR)||(op==OP_BR)||(op==OP_LOAD)||
                    (op==OP_STORE)||(op==OP_IMM)||(op==OP_REG)||(op==OP_AMO)||
                    (op==OP_SYSTEM && f3!=3'b000 && !f3[2]);   // csrr*(nicht immediate)
    wire uses_rs2 = (op==OP_BR)||(op==OP_STORE)||(op==OP_REG)||(op==OP_AMO);

    // VOLLER Interlock (wie ohne Forwarding) – nur noch für Speicher-Ops nötig, weil
    // deren Adresse idex_data_va schon in ID aus dem Registerfile gerechnet wird und
    // daher ein finales rs1 braucht; Store-Daten (rs2) ebenso konservativ gehalten.
    wire hz1 = uses_rs1 && (rs1!=5'd0) && (
                 (idex_reg_write  && idex_valid && idex_rd ==rs1) ||
                 (exmem_reg_write &&               exmem_rd==rs1) ||
                 (memwb_reg_write &&               memwb_rd==rs1));
    wire hz2 = uses_rs2 && (rs2!=5'd0) && (
                 (idex_reg_write  && idex_valid && idex_rd ==rs2) ||
                 (exmem_reg_write &&               exmem_rd==rs2) ||
                 (memwb_reg_write &&               memwb_rd==rs2));

    // Load-Use: Produzent (Load oder AMO) steckt JETZT in EX -> sein rd-Wert ist weder
    // in MEM (exmem_alu=Adresse) noch WB verfügbar -> 1 Bubble; danach forwardet der
    // Konsument aus WB. Gilt für ALLE Konsumenten (auch ALU/Branch/CSR).
    wire ld_in_ex = idex_valid && idex_reg_write && (idex_mem_read || idex_is_amo);
    wire luse = ld_in_ex && (
                  (uses_rs1 && (rs1!=5'd0) && idex_rd==rs1) ||
                  (uses_rs2 && (rs2!=5'd0) && idex_rd==rs2));

    // Speicher-Ops (Load/Store/AMO): voller Interlock. Sonst: nur Load-Use; alle
    // übrigen Datenhazards löst das EX-Forwarding (fwd_rv1/fwd_rv2) auf.
    wire id_is_mem = (op==OP_LOAD) || (op==OP_STORE) || (op==OP_AMO);
    assign stall = id_valid && (id_is_mem ? (hz1 || hz2) : luse);

endmodule
