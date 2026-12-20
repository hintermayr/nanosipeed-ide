// rv32ima_mmu_core.v – eigener RV32IMA + Zicsr + Priv + Sv32-MMU (Milestone M5).
// = rv32ima_priv_core (M1-M4) + virtuelle Adressierung: Hardware-Page-Table-
// Walker (2 Ebenen), 4-KB- und 4-MB-Seiten, Rechteprüfung (R/W/X/U, SUM/MXR),
// A/D-Bit-Update (Rückschreiben) und Page-Faults (Fetch=12, Load=13, Store=15).
// Jeder Zugriff (Befehlsholung + Daten) wird bei satp.MODE=1 und Priv<M über-
// setzt. Kleine direkt-abgebildete TLB (32 Eintraege) cacht Leaf-PTEs und spart
// bei einem Treffer den kompletten 2-stufigen Walk (2 SDRAM-Lesezugriffe).
// Flush bei SFENCE.VMA und bei jedem satp-Schreibzugriff.
// Selbstprüfend verifiziert. Letzter ISA-Baustein vor CLINT/PLIC (M6) + SDRAM.
`default_nettype none

module rv32ima_mmu_core #(
    parameter [31:0] HARTID = 32'd0   // Wert von mhartid (CSR 0xF14); fuer Multicore je Kern eindeutig
) (
    input  wire        clk,
    input  wire        resetn,
    output reg         mem_valid,
    output reg         mem_instr,
    output reg  [31:0] mem_addr,
    output reg  [31:0] mem_wdata,
    output reg  [3:0]  mem_wstrb,
    input  wire        mem_ready,
    input  wire [31:0] mem_rdata,
    input  wire        irq_timer,
    input  wire        irq_soft,
    input  wire        irq_ext,
    output wire        amo_hold,  // 1 = mitten in einem AMO (Load+Store unteilbar) -> Bus-Arbiter haelt den Grant
    output wire [3:0]  dbg_state, // DIAGNOSE: aktueller FSM-Zustand (S_FETCH=0..S_TR_AD=11)
    output wire [31:0] dbg_pc     // DIAGNOSE: aktueller Programmzaehler
);
    reg [31:0] regs [0:31];
    integer i;
    initial for (i = 0; i < 32; i = i + 1) regs[i] = 32'd0;

    reg [31:0] pc, ir;
    localparam S_FETCH=0, S_FWAIT=1, S_EXEC=2, S_LWAIT=3, S_SWAIT=4, S_DIV=5,
               S_AMO_LD=6, S_AMO_ST=7, S_SC_ST=8, S_TR_L1W=9, S_TR_L2W=10, S_TR_AD=11,
               S_TR_LOOK=12;
    reg [3:0] state;
    // Debug-Ausgaenge (optional; unverbundene Instanzen ignorieren sie)
    assign dbg_state = state;
    assign dbg_pc    = pc;
    // Unteilbarkeits-Signal: waehrend eines AMO liest der Kern erst (S_AMO_LD) und
    // schreibt dann (S_AMO_ST) zurueck. Zwischen beiden darf im Multicore KEIN anderer
    // Hart denselben Speicher anfassen -> der Arbiter haelt den Grant, solange amo_hold=1.
    assign amo_hold = (state==S_AMO_LD) || (state==S_AMO_ST);

    localparam PRV_M=2'b11, PRV_S=2'b01, PRV_U=2'b00;
    reg [1:0] priv;

    reg [31:0] csr_mstatus, csr_mtvec, csr_mepc, csr_mcause, csr_mtval,
               csr_mscratch, csr_mie, csr_mip, csr_medeleg, csr_mideleg;
    reg [31:0] csr_stvec, csr_sepc, csr_scause, csr_stval, csr_sscratch, csr_satp;
    reg [63:0] cyclecnt;   // 64-bit: Low = cycle/time/instret (0xC00-C02), High = *h (0xC80-C82)
    localparam [31:0] MISA_RV32IMA = 32'h40141101;

    initial begin
        state=S_FETCH; pc=0; ir=0; mem_valid=0; mem_instr=0; mem_addr=0; mem_wdata=0; mem_wstrb=0;
        priv=PRV_M; csr_mstatus=0; csr_mtvec=0; csr_mepc=0; csr_mcause=0; csr_mtval=0;
        csr_mscratch=0; csr_mie=0; csr_mip=0; csr_medeleg=0; csr_mideleg=0;
        csr_stvec=0; csr_sepc=0; csr_scause=0; csr_stval=0; csr_sscratch=0; csr_satp=0;
        cyclecnt=0;
    end
    // WICHTIG: mit demselben resetn gaten wie die CLINT-mtime (clint.v: if(!resetn) mtime<=0).
    // Sonst laeuft rdtime (time-CSR) um die Reset-Dauer VOR der CLINT-mtime -> Clocksource
    // (rdtime) und Timer-Deadlines (CLINT-mtime/mtimecmp) driften -> Linux haengt beim
    // Clocksource-Umschalten (timekeeping_notify). So sind beide Zaehler bit-identisch.
    always @(posedge clk) if (!resetn) cyclecnt <= 64'd0; else cyclecnt <= cyclecnt + 64'd1;

    wire [31:0] mip_live = (csr_mip & ~32'h00000888)
                         | (irq_soft?32'h8:0) | (irq_timer?32'h80:0) | (irq_ext?32'h800:0);
    localparam [31:0] SSTAT_MASK = 32'h000C0122;
    localparam [31:0] SI_MASK    = 32'h00000222;

    wire [6:0] opcode = ir[6:0];
    wire [4:0] rd     = ir[11:7];
    wire [2:0] f3     = ir[14:12];
    wire [4:0] rs1    = ir[19:15];
    wire [4:0] rs2    = ir[24:20];
    wire [6:0] f7     = ir[31:25];
    wire [4:0] f5     = ir[31:27];
    wire [11:0] csr_a = ir[31:20];
    wire [31:0] x_rs1 = (rs1==5'd0)?32'd0:regs[rs1];
    wire [31:0] x_rs2 = (rs2==5'd0)?32'd0:regs[rs2];

    wire [31:0] imm_i = {{20{ir[31]}}, ir[31:20]};
    wire [31:0] imm_s = {{20{ir[31]}}, ir[31:25], ir[11:7]};
    wire [31:0] imm_b = {{19{ir[31]}}, ir[31], ir[7], ir[30:25], ir[11:8], 1'b0};
    wire [31:0] imm_u = {ir[31:12], 12'd0};
    wire [31:0] imm_j = {{11{ir[31]}}, ir[31], ir[19:12], ir[20], ir[30:21], 1'b0};

    wire is_op     = (opcode==7'b0110011);
    wire is_opimm  = (opcode==7'b0010011);
    wire is_muldiv = is_op && (f7==7'b0000001);
    wire is_amo    = (opcode==7'b0101111);
    wire is_system = (opcode==7'b1110011);
    wire is_csr    = is_system && (f3!=3'b000);

    wire [4:0]  shamt  = is_opimm ? ir[24:20] : x_rs2[4:0];
    wire [31:0] opnd_b = is_opimm ? imm_i : x_rs2;
    reg [31:0] alu;
    always @* case (f3)
        3'b000: alu = (is_op&&f7[5]) ? (x_rs1-x_rs2) : (x_rs1+opnd_b);
        3'b001: alu = x_rs1 << shamt;
        3'b010: alu = ($signed(x_rs1)<$signed(opnd_b))?32'd1:32'd0;
        3'b011: alu = (x_rs1<opnd_b)?32'd1:32'd0;
        3'b100: alu = x_rs1 ^ opnd_b;
        // SRA/SRL. SRA synthese-sicher: 64-Bit vorzeichenerweitern, logisch schieben, [31:0].
        // ($signed(x)>>>shamt) ist in Sim korrekt, aber synth_gowin erzeugt daraus einen
        // LOGISCHEN Shifter (Vorzeichen geht bei Zuweisung an unsigned reg verloren)
        // -> auf Silizium kam 0x00FFFFFF statt 0xFFFFFFFF bei SRA negativer Werte,
        //    was Linux' vsnprintf (24-bit-signed-Bitfeld field_width=-1) haengen liess.
        3'b101: alu = f7[5] ? (({{32{x_rs1[31]}}, x_rs1} >> shamt) & 32'hFFFFFFFF)
                            : (x_rs1>>shamt);
        3'b110: alu = x_rs1 | opnd_b;
        3'b111: alu = x_rs1 & opnd_b;
        default: alu = 32'd0;
    endcase
    wire [63:0]        m_uu = x_rs1 * x_rs2;
    wire signed [63:0] m_ss = $signed(x_rs1) * $signed(x_rs2);
    wire signed [64:0] m_su = $signed(x_rs1) * $signed({1'b0,x_rs2});
    reg [31:0] mul_res;
    always @* case (f3)
        3'b000: mul_res=m_uu[31:0]; 3'b001: mul_res=m_ss[63:32];
        3'b010: mul_res=m_su[63:32]; 3'b011: mul_res=m_uu[63:32];
        default: mul_res=32'd0;
    endcase
    reg take_branch;
    always @* case (f3)
        3'b000: take_branch=(x_rs1==x_rs2); 3'b001: take_branch=(x_rs1!=x_rs2);
        3'b100: take_branch=($signed(x_rs1)<$signed(x_rs2));
        3'b101: take_branch=($signed(x_rs1)>=$signed(x_rs2));
        3'b110: take_branch=(x_rs1<x_rs2); 3'b111: take_branch=(x_rs1>=x_rs2);
        default: take_branch=1'b0;
    endcase
    wire [31:0] addr_ls = (opcode==7'b0100011) ? (x_rs1+imm_s) : (x_rs1+imm_i);
    wire [1:0]  boff    = addr_ls[1:0];
    reg [31:0] st_wdata; reg [3:0] st_wstrb;
    always @* begin
        st_wdata=x_rs2; st_wstrb=4'b0000;
        case (f3)
            3'b000: begin st_wdata={4{x_rs2[7:0]}};  st_wstrb=(4'b0001<<boff); end
            3'b001: begin st_wdata={2{x_rs2[15:0]}}; st_wstrb=boff[1]?4'b1100:4'b0011; end
            default:begin st_wdata=x_rs2;            st_wstrb=4'b1111; end
        endcase
    end
    wire [7:0]  ld_b = mem_rdata[8*boff +: 8];
    wire [15:0] ld_h = boff[1]?mem_rdata[31:16]:mem_rdata[15:0];
    reg [31:0] ld_data;
    always @* case (f3)
        3'b000: ld_data={{24{ld_b[7]}},ld_b}; 3'b001: ld_data={{16{ld_h[15]}},ld_h};
        3'b010: ld_data=mem_rdata; 3'b100: ld_data={24'd0,ld_b}; 3'b101: ld_data={16'd0,ld_h};
        default: ld_data=mem_rdata;
    endcase

    reg [32:0] dvd_rem; reg [31:0] dvd_quo,dvd_div; reg [5:0] dvd_cnt;
    reg dvd_neg_q,dvd_neg_r,dvd_is_rem; reg [4:0] dvd_rd; reg [32:0] r2; reg [31:0] q2;
    // FMAX: Dividierer-Subtraktion ueber ZWEI Takte gesplittet (17-Bit-Low + 16-Bit-High
    // mit durchgereichtem Borrow) -> halbe Carry-Kette pro Takt. DIV/REM: 64 statt 32 Takte.
    reg        div_ph;          // 0 = Phase A (Low-Haelfte), 1 = Phase B (High-Haelfte)
    reg [32:0] dA_r2;           // geschobener Rest, in Phase A gelatcht
    reg [31:0] dA_q2;           // geschobener Quotient
    reg [16:0] dA_dlo;          // Low-Haelften-Differenz (Bit[16:0])
    reg        dA_bl;           // Borrow aus der Low-Haelfte
    reg        dB_bh; reg [15:0] dB_dhi;   // Phase-B-Zwischenwerte (High-Haelfte, kombinatorisch)
    wire sg=(f3==3'b100)||(f3==3'b110);
    wire [31:0] ua=(sg&&x_rs1[31])?(~x_rs1+1'b1):x_rs1;
    wire [31:0] ub=(sg&&x_rs2[31])?(~x_rs2+1'b1):x_rs2;
    reg [4:0] amo_f5,amo_rd; reg [31:0] amo_addr,amo_data,amo_vaddr;
    reg res_valid; reg [31:0] res_addr;
    function [31:0] amo_compute(input [4:0] op,input [31:0] o,input [31:0] d);
        case (op)
            5'b00001: amo_compute=d; 5'b00000: amo_compute=o+d; 5'b00100: amo_compute=o^d;
            5'b01100: amo_compute=o&d; 5'b01000: amo_compute=o|d;
            5'b10000: amo_compute=($signed(o)<$signed(d))?o:d;
            5'b10100: amo_compute=($signed(o)>$signed(d))?o:d;
            5'b11000: amo_compute=(o<d)?o:d; 5'b11100: amo_compute=(o>d)?o:d;
            default: amo_compute=d;
        endcase
    endfunction

    // ---- CSR lesen ----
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
        12'hC00,12'hC01,12'hC02: csr_rdata=cyclecnt[31:0];    // cycle/time/instret (Low)
        12'hC80,12'hC81,12'hC82: csr_rdata=cyclecnt[63:32];   // cycleh/timeh/instreth (High, RV32)
        default: csr_rdata=32'd0;
    endcase
    wire [4:0]  zimm=rs1;
    wire [31:0] csr_src = f3[2] ? {27'd0,zimm} : x_rs1;
    reg [31:0] csr_wval;
    always @* case (f3[1:0])
        2'b01: csr_wval=csr_src; 2'b10: csr_wval=csr_rdata|csr_src;
        2'b11: csr_wval=csr_rdata&~csr_src; default: csr_wval=csr_rdata;
    endcase
    wire csr_do_wr = is_csr && !((f3[1:0]!=2'b01)&&(rs1==5'd0));

    // ---- Interrupts ----
    wire gie_m=csr_mstatus[3], gie_s=csr_mstatus[1];
    wire [31:0] irq_act = mip_live & csr_mie;
    wire m_on=(priv<PRV_M)||(priv==PRV_M&&gie_m);
    wire [31:0] irq_m=irq_act&~csr_mideleg, irq_s=irq_act&csr_mideleg;
    wire s_on=(priv<PRV_S)||(priv==PRV_S&&gie_s);
    wire take_irq_m=m_on&&(irq_m!=0);
    wire take_irq_s=s_on&&(priv<=PRV_S)&&(irq_s!=0);
    wire take_irq=take_irq_m||take_irq_s;
    reg [3:0] irq_num;
    always @* begin
        if(irq_m[11]) irq_num=11; else if(irq_m[3]) irq_num=3; else if(irq_m[7]) irq_num=7;
        else if(irq_s[9]) irq_num=9; else if(irq_s[1]) irq_num=1; else if(irq_s[5]) irq_num=5;
        else irq_num=0;
    end
    wire irq_to_s = take_irq_s && !take_irq_m;

    // ---- MMU ----
    wire        mprv   = csr_mstatus[17];
    wire [1:0]  eff_d  = mprv ? csr_mstatus[12:11] : priv;
    wire        trans_i = csr_satp[31] && (priv != PRV_M);
    wire        trans_d = csr_satp[31] && (eff_d != PRV_M);
    function [31:0] pte1_addr(input [31:0] va);
        pte1_addr = {csr_satp[19:0],12'b0} + {20'b0, va[31:22], 2'b0};
    endfunction
    // Rechteprüfung: acc 0=fetch 1=load 2=store
    function perm_ok(input [31:0] pte, input [1:0] acc, input [1:0] ep);
        reg base, u;
        begin
            u = pte[4];
            base = (acc==2'd0)? pte[3] : (acc==2'd2)? pte[2] : (pte[1] | (csr_mstatus[19]&pte[3]));
            if (ep==PRV_U)      perm_ok = base & u;
            else if (ep==PRV_S) perm_ok = u ? (base & (acc!=2'd0) & csr_mstatus[18]) : base;
            else                perm_ok = base;  // M (nur mit MPRV erreichbar)
        end
    endfunction

    reg [31:0] tr_va; reg [2:0] tr_after; reg [1:0] tr_acc,tr_eff;
    reg [31:0] tr_leafaddr, tr_pa_reg;
    localparam TA_FETCH=0,TA_LOAD=1,TA_STORE=2,TA_AMO=3,TA_SC=4;

    // ---- kleine TLB (32 Eintraege, direkt-abgebildet, Index = va[16:12]) ----
    // Ein Treffer liefert das Leaf-PTE sofort -> der 2-stufige Sv32-Walk (zwei
    // SDRAM-Lesezugriffe) entfaellt. Eintraege tragen die A/D-Bits, die der
    // erzeugende Zugriff gesetzt hat. Reicht ein Treffer nicht aus (z.B. Store auf
    // eine zuvor nur gelesene Seite -> D fehlt), wird das PTE direkt aus dem
    // gecachten Eintrag A/D-aktualisiert und zurueckgeschrieben (Walk gespart);
    // dafuer merkt sich die TLB die PTE-Adresse (tlb_pteaddr).
    localparam TLBN=32;
    reg        tlb_val[0:TLBN-1];
    reg [19:0] tlb_tag[0:TLBN-1];     // VPN = va[31:12]
    reg [31:0] tlb_pte[0:TLBN-1];     // Leaf-PTE
    reg [31:0] tlb_pteaddr[0:TLBN-1]; // phys. Adresse des Leaf-PTE (fuer A/D-Rueckschreiben)
    reg        tlb_sup[0:TLBN-1];     // Superpage (4 MB)?
    initial for (i=0;i<TLBN;i=i+1) begin tlb_val[i]=1'b0; tlb_tag[i]=20'd0; tlb_pte[i]=32'd0; tlb_pteaddr[i]=32'd0; tlb_sup[i]=1'b0; end
    wire [4:0]  tlb_idx  = tr_va[16:12];
    wire        tlb_hit  = tlb_val[tlb_idx] && (tlb_tag[tlb_idx]==tr_va[31:12]);
    wire [31:0] tlb_hpte = tlb_pte[tlb_idx];
    wire        tlb_hsup = tlb_sup[tlb_idx];
    wire        tlb_adok = tlb_hpte[6] && ((tr_acc!=2'd2) || tlb_hpte[7]); // A da, bei Store auch D
    wire [31:0] tlb_hpa  = tlb_hsup ? {tlb_hpte[29:20], tr_va[21:0]}
                                    : {tlb_hpte[29:10], tr_va[11:0]};
    wire [31:0] tlb_hpteaddr = tlb_pteaddr[tlb_idx];
    wire [31:0] tlb_adpte = tlb_hpte | 32'h40 | ((tr_acc==2'd2)?32'h80:32'h0); // Treffer-PTE mit A/D
    reg tlb_flush;                     // in S_EXEC gesetzt (SFENCE.VMA / satp-Write)

    reg trap_req; reg [3:0] trap_cause; reg [31:0] trap_tval,trap_epc; reg trap_is_int;
    reg do_mret,do_sret; reg [31:0] wb; reg wb_en; reg [31:0] npc; reg [31:0] ms_n; reg deleg;

    task apply_trap; begin
        deleg = (priv<PRV_M) && (trap_is_int?csr_mideleg[trap_cause]:csr_medeleg[trap_cause]);
        if (deleg) begin
            csr_sepc<=trap_epc; csr_scause<={trap_is_int,27'd0,trap_cause}; csr_stval<=trap_tval;
            ms_n=csr_mstatus; ms_n[5]=ms_n[1]; ms_n[1]=1'b0; ms_n[8]=priv[0];
            csr_mstatus<=ms_n; priv<=PRV_S; pc<={csr_stvec[31:2],2'b00};
        end else begin
            csr_mepc<=trap_epc; csr_mcause<={trap_is_int,27'd0,trap_cause}; csr_mtval<=trap_tval;
            ms_n=csr_mstatus; ms_n[7]=ms_n[3]; ms_n[3]=1'b0; ms_n[12:11]=priv;
            csr_mstatus<=ms_n; priv<=PRV_M; pc<={csr_mtvec[31:2],2'b00};
        end
        mem_valid<=1'b0; mem_wstrb<=4'b0; state<=S_FETCH;
    end endtask

    task page_fault(input [1:0] acc, input [31:0] va); begin
        trap_is_int=1'b0; trap_tval=va; trap_epc=pc;
        trap_cause = (acc==2'd0)?4'd12:(acc==2'd2)?4'd15:4'd13;
        apply_trap;
    end endtask

    task do_dispatch(input [31:0] pa); begin
        case (tr_after)
            TA_FETCH: begin mem_valid<=1;mem_instr<=1;mem_addr<=pa;mem_wstrb<=0; state<=S_FWAIT; end
            TA_LOAD:  begin mem_valid<=1;mem_instr<=0;mem_addr<=pa;mem_wstrb<=0; state<=S_LWAIT; end
            TA_STORE: begin mem_valid<=1;mem_instr<=0;mem_addr<=pa;mem_wdata<=st_wdata;mem_wstrb<=st_wstrb; state<=S_SWAIT; end
            TA_AMO:   begin amo_addr<=pa; mem_valid<=1;mem_instr<=0;mem_addr<=pa;mem_wstrb<=0; state<=S_AMO_LD; end
            TA_SC:    begin mem_valid<=1;mem_instr<=0;mem_addr<=pa;mem_wdata<=amo_data;mem_wstrb<=4'hF; state<=S_SC_ST; end
            default:  state<=S_FETCH;
        endcase
    end endtask

    // Leaf-Verarbeitung: Rechte prüfen, A/D ggf. rückschreiben, sonst dispatch
    task leaf_finish(input [31:0] pte, input [31:0] pteaddr, input [31:0] pa, input is_sup); begin
        if (!perm_ok(pte, tr_acc, tr_eff)) page_fault(tr_acc, tr_va);
        else begin
            // TLB fuellen – mit den A/D-Bits, die wir fuer diesen Zugriff setzen
            // (A immer, D bei Store). So ist der Eintrag sofort wieder trefferfaehig.
            tlb_val[tr_va[16:12]] <= 1'b1;
            tlb_tag[tr_va[16:12]] <= tr_va[31:12];
            tlb_pte[tr_va[16:12]] <= pte | 32'h40 | ((tr_acc==2'd2)?32'h80:32'h0);
            tlb_pteaddr[tr_va[16:12]] <= pteaddr;
            tlb_sup[tr_va[16:12]] <= is_sup;
            if (!pte[6] || (tr_acc==2'd2 && !pte[7])) begin   // A/D setzen -> rückschreiben
                mem_valid<=1; mem_instr<=0; mem_addr<=pteaddr; mem_wstrb<=4'hF;
                mem_wdata<= pte | 32'h40 | ((tr_acc==2'd2)?32'h80:32'h0);
                tr_pa_reg<=pa; state<=S_TR_AD;
            end else do_dispatch(pa);
        end
    end endtask

    task write_csr; begin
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
    end endtask

    always @(posedge clk) begin
        if (!resetn) begin
            state<=S_FETCH; pc<=32'd0; mem_valid<=1'b0; mem_wstrb<=4'b0; mem_instr<=1'b0;
            res_valid<=1'b0; priv<=PRV_M;
            for (i=0;i<TLBN;i=i+1) tlb_val[i]<=1'b0;
        end else case (state)
            S_FETCH: begin
                if (take_irq) begin
                    deleg=irq_to_s;
                    if (deleg) begin
                        csr_sepc<=pc; csr_scause<={1'b1,27'd0,irq_num}; csr_stval<=0;
                        ms_n=csr_mstatus; ms_n[5]=ms_n[1]; ms_n[1]=0; ms_n[8]=priv[0];
                        csr_mstatus<=ms_n; priv<=PRV_S; pc<={csr_stvec[31:2],2'b00};
                    end else begin
                        csr_mepc<=pc; csr_mcause<={1'b1,27'd0,irq_num}; csr_mtval<=0;
                        ms_n=csr_mstatus; ms_n[7]=ms_n[3]; ms_n[3]=0; ms_n[12:11]=priv;
                        csr_mstatus<=ms_n; priv<=PRV_M; pc<={csr_mtvec[31:2],2'b00};
                    end
                    state<=S_FETCH;
                end else if (trans_i) begin
                    tr_va<=pc; tr_after<=TA_FETCH; tr_acc<=2'd0; tr_eff<=priv;
                    state<=S_TR_LOOK;
                end else begin
                    mem_valid<=1; mem_instr<=1; mem_addr<=pc; mem_wstrb<=0; state<=S_FWAIT;
                end
            end
            S_FWAIT: if (mem_ready) begin ir<=mem_rdata; mem_valid<=0; mem_instr<=0; state<=S_EXEC; end

            S_EXEC: begin
                wb_en=0; wb=0; npc=pc+32'd4;
                trap_req=0; trap_cause=0; trap_tval=0; trap_epc=pc; trap_is_int=0; do_mret=0; do_sret=0; tlb_flush=0;
                case (opcode)
                    7'b0110111: begin wb=imm_u;    wb_en=1; end
                    7'b0010111: begin wb=pc+imm_u; wb_en=1; end
                    7'b0010011: begin wb=alu;      wb_en=1; end
                    7'b0110011: begin wb=is_muldiv?mul_res:alu; wb_en=1; end
                    7'b1101111: begin wb=pc+32'd4; wb_en=1; npc=pc+imm_j; end
                    7'b1100111: begin wb=pc+32'd4; wb_en=1; npc=(x_rs1+imm_i)&~32'd1; end
                    7'b1100011: if (take_branch) npc=pc+imm_b;
                    7'b0001111: ;
                    7'b0000011,7'b0100011,7'b0101111: ;
                    7'b1110011: begin
                        if (f3==3'b000) begin
                            case (csr_a)
                                12'h000: begin trap_req=1; trap_cause=(priv==PRV_M)?4'd11:(priv==PRV_S)?4'd9:4'd8; end
                                12'h001: begin trap_req=1; trap_cause=4'd3; trap_tval=pc; end
                                12'h302: do_mret=1; 12'h102: do_sret=1; 12'h105: ;
                                default: if (f7==7'b0001001) tlb_flush=1; else begin trap_req=1; trap_cause=4'd2; trap_tval=ir; end
                            endcase
                        end else begin wb=csr_rdata; wb_en=(rd!=5'd0); end
                    end
                    default: begin trap_req=1; trap_cause=4'd2; trap_tval=ir; end
                endcase

                if (opcode==7'b0000011) begin                     // LOAD
                    if (trans_d) begin
                        tr_va<=addr_ls; tr_after<=TA_LOAD; tr_acc<=2'd1; tr_eff<=eff_d; state<=S_TR_LOOK;
                    end else begin mem_valid<=1; mem_addr<=addr_ls; mem_wstrb<=0; state<=S_LWAIT; end
                end else if (opcode==7'b0100011) begin             // STORE
                    if (trans_d) begin
                        tr_va<=addr_ls; tr_after<=TA_STORE; tr_acc<=2'd2; tr_eff<=eff_d; state<=S_TR_LOOK;
                    end else begin
                        mem_valid<=1; mem_addr<=addr_ls; mem_wdata<=st_wdata; mem_wstrb<=st_wstrb; state<=S_SWAIT;
                    end
                end else if (is_amo) begin
                    amo_f5<=f5; amo_rd<=rd; amo_vaddr<=x_rs1; amo_data<=x_rs2;
                    if (f5==5'b00011) begin                        // SC.W
                        if (res_valid && res_addr==x_rs1) begin
                            if (trans_d) begin
                                tr_va<=x_rs1; tr_after<=TA_SC; tr_acc<=2'd2; tr_eff<=eff_d; state<=S_TR_LOOK;
                            end else begin
                                mem_valid<=1; mem_addr<=x_rs1; mem_wdata<=x_rs2; mem_wstrb<=4'hF; state<=S_SC_ST;
                            end
                        end else begin
                            if (rd!=5'd0) regs[rd]<=32'd1; res_valid<=1'b0; pc<=npc; state<=S_FETCH;
                        end
                    end else begin                                 // LR/AMO
                        if (trans_d) begin
                            tr_va<=x_rs1; tr_after<=TA_AMO; tr_acc<=(f5==5'b00010)?2'd1:2'd2; tr_eff<=eff_d; state<=S_TR_LOOK;
                        end else begin
                            amo_addr<=x_rs1; mem_valid<=1; mem_addr<=x_rs1; mem_wstrb<=0; state<=S_AMO_LD;
                        end
                    end
                end else if (is_muldiv && f3[2]) begin
                    if (x_rs2==32'd0) begin
                        if (rd!=5'd0) regs[rd]<=f3[1]?x_rs1:32'hFFFFFFFF; pc<=npc; state<=S_FETCH;
                    end else if (sg && x_rs1==32'h80000000 && x_rs2==32'hFFFFFFFF) begin
                        if (rd!=5'd0) regs[rd]<=f3[1]?32'd0:32'h80000000; pc<=npc; state<=S_FETCH;
                    end else begin
                        dvd_rem<=33'd0; dvd_quo<=ua; dvd_div<=ub; dvd_cnt<=6'd32;
                        dvd_neg_q<=sg&&(x_rs1[31]^x_rs2[31]); dvd_neg_r<=sg&&x_rs1[31];
                        dvd_is_rem<=f3[1]; dvd_rd<=rd; div_ph<=1'b0; state<=S_DIV;
                    end
                end else if (trap_req) apply_trap;
                else if (do_mret) begin
                    ms_n=csr_mstatus; priv<=ms_n[12:11]; ms_n[3]=ms_n[7]; ms_n[7]=1'b1; ms_n[12:11]=PRV_U;
                    csr_mstatus<=ms_n; pc<=csr_mepc; state<=S_FETCH;
                end else if (do_sret) begin
                    ms_n=csr_mstatus; priv<={1'b0,ms_n[8]}; ms_n[1]=ms_n[5]; ms_n[5]=1'b1; ms_n[8]=1'b0;
                    csr_mstatus<=ms_n; pc<=csr_sepc; state<=S_FETCH;
                end else begin
                    if (is_csr && csr_do_wr) write_csr;
                    if (wb_en && rd!=5'd0) regs[rd]<=wb;
                    // TLB leeren bei SFENCE.VMA oder satp-Wechsel (Adressraum aendert sich)
                    if (tlb_flush || (is_csr && csr_do_wr && csr_a==12'h180))
                        for (i=0;i<TLBN;i=i+1) tlb_val[i]<=1'b0;
                    pc<=npc; state<=S_FETCH;
                end
            end

            // ---- Page-Table-Walk ----
            S_TR_L1W: if (mem_ready) begin
                mem_valid<=1'b0;
                if (!mem_rdata[0] || (mem_rdata[2] && !mem_rdata[1]))
                    page_fault(tr_acc, tr_va);
                else if (mem_rdata[1] || mem_rdata[3]) begin           // Leaf (4-MB-Superpage)
                    if (mem_rdata[19:10] != 10'd0) page_fault(tr_acc, tr_va);  // misaligned
                    else leaf_finish(mem_rdata, tr_leafaddr, {mem_rdata[29:20], tr_va[21:0]}, 1'b1);
                end else begin                                          // Zeiger -> Ebene 0
                    tr_leafaddr <= {mem_rdata[29:10],12'b0} + {20'b0, tr_va[21:12], 2'b0};
                    mem_valid<=1; mem_instr<=0; mem_wstrb<=0;
                    mem_addr<= {mem_rdata[29:10],12'b0} + {20'b0, tr_va[21:12], 2'b0};
                    state<=S_TR_L2W;
                end
            end
            S_TR_L2W: if (mem_ready) begin
                mem_valid<=1'b0;
                if (!mem_rdata[0] || (mem_rdata[2] && !mem_rdata[1]) || !(mem_rdata[1]||mem_rdata[3]))
                    page_fault(tr_acc, tr_va);
                else leaf_finish(mem_rdata, tr_leafaddr, {mem_rdata[29:10], tr_va[11:0]}, 1'b0);
            end
            S_TR_AD: if (mem_ready) begin
                mem_valid<=1'b0; mem_wstrb<=4'b0; do_dispatch(tr_pa_reg);
            end

            // ---- TLB-Nachschlagen (1 Takt) ----
            // Treffer mit ausreichenden A/D-Bits -> Rechte pruefen und sofort
            // dispatchen (Walk gespart). Sonst den 2-stufigen Walk starten.
            S_TR_LOOK: begin
                if (tlb_hit) begin
                    if (!perm_ok(tlb_hpte, tr_acc, tr_eff)) page_fault(tr_acc, tr_va);
                    else if (tlb_adok) do_dispatch(tlb_hpa);     // A/D ausreichend -> sofort
                    else begin
                        // Treffer, aber A/D fehlt (z.B. Store auf nur-gelesene Seite):
                        // PTE direkt A/D-aktualisieren + zurueckschreiben, kein Walk.
                        tlb_pte[tlb_idx] <= tlb_adpte;
                        mem_valid<=1; mem_instr<=0; mem_wstrb<=4'hF;
                        mem_addr<=tlb_hpteaddr; mem_wdata<=tlb_adpte;
                        tr_pa_reg<=tlb_hpa; state<=S_TR_AD;
                    end
                end else begin
                    tr_leafaddr<=pte1_addr(tr_va);
                    mem_valid<=1; mem_instr<=0; mem_wstrb<=0; mem_addr<=pte1_addr(tr_va);
                    state<=S_TR_L1W;
                end
            end

            S_AMO_LD: if (mem_ready) begin
                mem_valid<=1'b0;
                if (amo_rd!=5'd0) regs[amo_rd]<=mem_rdata;
                if (amo_f5==5'b00010) begin res_valid<=1'b1; res_addr<=amo_vaddr; pc<=pc+32'd4; state<=S_FETCH; end
                else begin
                    mem_wdata<=amo_compute(amo_f5,mem_rdata,amo_data);
                    mem_valid<=1; mem_addr<=amo_addr; mem_wstrb<=4'hF; state<=S_AMO_ST;
                end
            end
            S_AMO_ST: if (mem_ready) begin mem_valid<=0; mem_wstrb<=0; pc<=pc+32'd4; state<=S_FETCH; end
            S_SC_ST: if (mem_ready) begin
                mem_valid<=0; mem_wstrb<=0; if (amo_rd!=5'd0) regs[amo_rd]<=32'd0;
                res_valid<=1'b0; pc<=pc+32'd4; state<=S_FETCH;
            end
            S_DIV: begin
                if (dvd_cnt!=6'd0) begin
                    if (!div_ph) begin
                        // Phase A: Rest/Quotient schieben, Low-Haelfte (17 Bit) subtrahieren.
                        r2={dvd_rem[31:0],dvd_quo[31]}; q2={dvd_quo[30:0],1'b0};
                        dA_r2<=r2; dA_q2<=q2;
                        {dA_bl,dA_dlo} <= {1'b0,r2[16:0]} - {1'b0,dvd_div[16:0]};  // 18-Bit-Subtraktion
                        div_ph<=1'b1;
                    end else begin
                        // Phase B: High-Haelfte (16 Bit) mit Borrow-in; dB_bh=1 -> r2<dvd_div.
                        // B = {1'b0,dvd_div} -> High-Haelfte B[32:17] = {1'b0,dvd_div[31:17]}.
                        {dB_bh,dB_dhi} = {1'b0,dA_r2[32:17]} - {1'b0,dvd_div[31:17]} - {16'd0,dA_bl};
                        q2 = dA_q2;
                        if (!dB_bh) begin q2[0]=1'b1; dvd_rem<={dB_dhi,dA_dlo}; end
                        else                          dvd_rem<=dA_r2;
                        dvd_quo<=q2; dvd_cnt<=dvd_cnt-6'd1; div_ph<=1'b0;
                    end
                end else begin
                    if (dvd_rd!=5'd0) begin
                        if (dvd_is_rem) regs[dvd_rd]<=dvd_neg_r?(~dvd_rem[31:0]+1'b1):dvd_rem[31:0];
                        else            regs[dvd_rd]<=dvd_neg_q?(~dvd_quo+1'b1):dvd_quo;
                    end
                    pc<=pc+32'd4; state<=S_FETCH;
                end
            end
            S_LWAIT: if (mem_ready) begin
                if (rd!=5'd0) regs[rd]<=ld_data; mem_valid<=0; pc<=pc+32'd4; state<=S_FETCH;
            end
            S_SWAIT: if (mem_ready) begin mem_valid<=0; mem_wstrb<=0; pc<=pc+32'd4; state<=S_FETCH; end
            default: state<=S_FETCH;
        endcase
    end
endmodule
