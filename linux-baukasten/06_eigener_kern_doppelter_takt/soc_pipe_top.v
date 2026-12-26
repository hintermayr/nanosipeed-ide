// soc_pipe_top.v – Minimaler SoC um rv32ima_mmu_pipe + soc_pipe_busadapter.
//
// Ziel: der Pipeline-Kern am ECHTEN Ein-Port-valid/ready-Bus des bestehenden
// SoC (mem_valid/mem_instr/mem_addr/mem_wdata/mem_wstrb -> mem_ready/mem_rdata),
// mit dem ECHTEN `clint.v` (Timer/Soft-IRQ), BRAM und einem Konsolen-Register.
// Beweist: Adapter + Pipeline-Kern treiben eine reale Peripherie (CLINT) ueber
// den SoC-Handshake korrekt, inklusive Timer-Interrupt. Adressabbildung wie im
// grossen SoC (soc_sdlinux_top.v): CLINT 0x0201_xxxx, Konsole 0x02008_xxx.
//
// (Noch OHNE SDRAM/CDC/L1/SD und die uebrigen Peripherien – das ist der naechste,
//  board-gekoppelte Schritt. Dieser Top ist fuer die Simulation.)
`default_nettype none
module soc_pipe_top #(
    parameter BRAM_WORDS = 4096,
    parameter REAL_SDRAM = 0       // 0 = sdram_stub (schnell), 1 = echtes sdram32+Modell
) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        ext_src,    // externe Interrupt-Leitung (-> PLIC-Quelle 1)
    output reg  [31:0] con_last    // zuletzt an die Konsole geschriebenes Wort
);
    // ---- Kern <-> Adapter ----
    wire [31:0] imem_addr, dmem_addr, dmem_wdata; wire [3:0] dmem_wstrb;
    wire        imem_valid, dmem_valid, amo_hold;
    wire [31:0] imem_rdata, dmem_rdata; wire mem_wait; wire [31:0] dbg_wb;
    wire        irq_timer, irq_soft, irq_ext;

    // ---- Adapter <-> SoC-Bus (EIN Port, wie soc_sdlinux_top) ----
    wire        mem_valid, mem_instr, mem_ready;
    wire [31:0] mem_addr, mem_wdata, mem_rdata; wire [3:0] mem_wstrb;

    rv32ima_mmu_pipe u_core(
        .clk(clk), .rstn(resetn),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata), .dmem_wstrb(dmem_wstrb),
        .dmem_rdata(dmem_rdata), .irq_timer(irq_timer), .irq_soft(irq_soft),
        .irq_ext(irq_ext), .mem_wait(mem_wait), .imem_valid(imem_valid),
        .dmem_valid(dmem_valid), .amo_hold(amo_hold), .dbg_wb(dbg_wb));

    soc_pipe_busadapter u_adap(
        .clk(clk), .rstn(resetn),
        .imem_addr(imem_addr), .imem_valid(imem_valid), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata), .dmem_wstrb(dmem_wstrb),
        .dmem_valid(dmem_valid), .dmem_rdata(dmem_rdata), .mem_wait(mem_wait),
        .bus_valid(mem_valid), .bus_instr(mem_instr), .bus_addr(mem_addr),
        .bus_wdata(mem_wdata), .bus_wstrb(mem_wstrb),
        .bus_ready(mem_ready), .bus_rdata(mem_rdata));

    // ---- Adressdekodierung (wie soc_sdlinux_top) ----
    wire is_sdram = (mem_addr[31] == 1'b1);
    wire is_clint = (mem_addr[31:16] == 16'h0201);
    wire is_plic  = (mem_addr[31:24] == 8'h0C);
    wire is_con   = (mem_addr[31:12] == 20'h02008);
    wire is_npu   = (mem_addr[31:12] == 20'h0200E);   // INT8-NPU-Beschleuniger
    wire is_ram   = !(is_sdram || is_clint || is_plic || is_con || is_npu);
    wire is_write = (mem_wstrb != 4'b0);

    // ---- valid/ready: sc-Pfad (BRAM/CLINT/PLIC/Konsole) = 1-Takt-Quittung;
    //      SDRAM-Pfad = L1-Cache-ready (variabel). mem_ready = sc | sdram. ----
    wire        l1_ready; wire [31:0] l1_rdata;   // vom L1-Cache (unten instanziiert)
    reg ready_r;
    always @(posedge clk) if (!resetn) ready_r <= 1'b0;
                          else          ready_r <= mem_valid && !is_sdram && !ready_r;
    wire sc_ready = ready_r;
    assign mem_ready = is_sdram ? l1_ready : sc_ready;
    wire sc_access = mem_valid && !is_sdram && !mem_ready;  // 1-Takt-Strobe (nur sc-Ziele)

    // ---- CLINT (echtes Modul aus 04-eigener-mmu-kern) ----
    wire        clint_wen = is_clint && sc_access && is_write;
    wire [31:0] clint_rdata;
    clint u_clint(.clk(clk), .resetn(resetn), .wen(clint_wen), .addr(mem_addr),
                  .wdata(mem_wdata), .rdata(clint_rdata), .mtip(irq_timer), .msip_o(irq_soft));

    // ---- PLIC (echtes Modul, NSRC=1 wie im Linux-SoC) ----
    wire        plic_wen = is_plic && sc_access && is_write;
    wire        plic_ren = is_plic && sc_access && !is_write;   // Claim-Seiteneffekt
    wire [31:0] plic_rdata;
    plic #(.NSRC(1)) u_plic(.clk(clk), .resetn(resetn), .ren(plic_ren), .wen(plic_wen),
                  .addr(mem_addr), .wdata(mem_wdata), .rdata(plic_rdata),
                  .src(ext_src), .meip(irq_ext));

    // ---- BRAM (registrierter Lesespeicher, 1-Takt-Latenz) ----
    reg [31:0] bram [0:BRAM_WORDS-1]; integer i;
    initial for (i=0;i<BRAM_WORDS;i=i+1) bram[i]=32'h00000013;
    wire [31:0] bidx = mem_addr >> 2;
    reg [31:0] bram_q;
    always @(posedge clk) begin
        if (is_ram && is_write && sc_access) begin
            if (mem_wstrb[0]) bram[bidx[11:0]][ 7: 0] <= mem_wdata[ 7: 0];
            if (mem_wstrb[1]) bram[bidx[11:0]][15: 8] <= mem_wdata[15: 8];
            if (mem_wstrb[2]) bram[bidx[11:0]][23:16] <= mem_wdata[23:16];
            if (mem_wstrb[3]) bram[bidx[11:0]][31:24] <= mem_wdata[31:24];
        end
        bram_q <= bram[bidx[11:0]];
    end

    // ---- Konsolen-Register ----
    always @(posedge clk) if (!resetn) con_last <= 32'd0;
                          else if (is_con && is_write && sc_access) con_last <= mem_wdata;

    // ---- INT8-NPU @ 0x0200E (gleiches Haus-Muster wie im grossen SoC) ----
    wire [31:0] npu_rdata; wire npu_irq;
    npu_soc u_npu (
        .clk(clk), .resetn(resetn),
        .wen(is_npu && sc_access && is_write), .ren(is_npu && sc_access && !is_write),
        .addr(mem_addr), .wdata(mem_wdata), .rdata(npu_rdata), .irq(npu_irq));

    // ---- SDRAM-Bereich (addr[31]) ueber L1-Cache + SDRAM-Stub ----
    localparam SDAW = 21;
    wire            sd_req, sd_we; wire [3:0] sd_wmask;
    wire [SDAW-1:0] sd_addr;    wire [31:0] sd_wdata, sd_rdata; wire sd_ready;
    wire [15:0]     sdto_count; wire [SDAW-1:0] sdto_addr; wire sdto_we;
    // SDRAM-Chip-Pins (nur bei REAL_SDRAM getrieben):
    wire sdc_cke, sdc_cs_n, sdc_ras_n, sdc_cas_n, sdc_we_n;
    wire [1:0] sdc_ba; wire [12:0] sdc_a; wire [3:0] sdc_dqm;
    l1cache #(.AW(SDAW)) u_l1 (
        .clk(clk), .resetn(resetn),
        .req(mem_valid && is_sdram), .we(is_write), .wstrb(mem_wstrb),
        .word_addr(mem_addr[SDAW+1:2]), .wdata(mem_wdata),
        .ready(l1_ready), .rdata(l1_rdata),
        .sd_req(sd_req), .sd_we(sd_we), .sd_wmask(sd_wmask), .sd_addr(sd_addr),
        .sd_wdata(sd_wdata), .sd_ready(sd_ready), .sd_rdata(sd_rdata),
        .sdto_count(sdto_count), .sdto_addr(sdto_addr), .sdto_we(sdto_we));
    generate
    if (REAL_SDRAM) begin : g_rsdram
        // ECHTER sdram32-Controller + DRAM-Chip-Modell (Sim-Geometrie 2^18 Worte).
        localparam RB=8, CB=8, BB=2, CAW=BB+RB+CB;  // CAW=18
        wire [31:0] dq;
        sdram32 #(.ROWBITS(RB), .COLBITS(CB), .BABITS(BB), .CL(2)) u_sd (
            .clk(clk), .resetn(resetn),
            .req(sd_req), .we(sd_we), .wmask(sd_wmask), .addr(sd_addr[CAW-1:0]),
            .wdata(sd_wdata), .ready(sd_ready), .rdata(sd_rdata),
            .sd_cke(sdc_cke), .sd_cs_n(sdc_cs_n), .sd_ras_n(sdc_ras_n),
            .sd_cas_n(sdc_cas_n), .sd_we_n(sdc_we_n), .sd_ba(sdc_ba), .sd_a(sdc_a),
            .sd_dqm(sdc_dqm), .sd_dq(dq));
        sdram32_model #(.ROWBITS(RB), .COLBITS(CB), .BABITS(BB), .CL(2)) u_sdmodel (
            .clk(clk), .cke(sdc_cke), .cs_n(sdc_cs_n), .ras_n(sdc_ras_n),
            .cas_n(sdc_cas_n), .we_n(sdc_we_n), .ba(sdc_ba), .a(sdc_a),
            .dqm(sdc_dqm), .dq(dq));
    end else begin : g_stub
        sdram_stub #(.AW(SDAW)) u_sdram (
            .clk(clk), .resetn(resetn),
            .sd_req(sd_req), .sd_we(sd_we), .sd_wmask(sd_wmask), .sd_addr(sd_addr),
            .sd_wdata(sd_wdata), .sd_ready(sd_ready), .sd_rdata(sd_rdata));
    end
    endgenerate

    // ---- Lese-Mux ----
    assign mem_rdata = is_sdram ? l1_rdata
                     : is_clint ? clint_rdata
                     : is_plic  ? plic_rdata
                     : is_npu   ? npu_rdata : bram_q;
endmodule
`default_nettype wire
