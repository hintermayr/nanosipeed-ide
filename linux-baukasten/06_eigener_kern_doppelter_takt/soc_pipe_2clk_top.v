// soc_pipe_2clk_top.v – ZWEI-TAKT-SoC: Pipeline-Kern + Adapter + L1 in der
// schnellen CPU-Domaene `clk`, der sdram32-Controller + DRAM-Modell in der
// langsamen SDRAM-Domaene `mclk`, verbunden ueber die CDC-Bruecke cdc_sdram.
// Das ist die eigentliche Board-Topologie (vgl. [[two-clock-48mhz]]): Kern darf
// hochdrehen, SDRAM bleibt im sicheren Takt. Hier in Simulation validiert.
`default_nettype none
module soc_pipe_2clk_top #(
    parameter BRAM_WORDS = 4096
) (
    input  wire        clk,         // CPU-Domaene (schnell)
    input  wire        resetn,
    input  wire        mclk,        // SDRAM-Domaene (langsam)
    input  wire        mresetn,
    input  wire        ext_src,
    output reg  [31:0] con_last
);
    wire [31:0] imem_addr, dmem_addr, dmem_wdata; wire [3:0] dmem_wstrb;
    wire        imem_valid, dmem_valid, amo_hold;
    wire [31:0] imem_rdata, dmem_rdata; wire mem_wait; wire [31:0] dbg_wb;
    wire        irq_timer, irq_soft, irq_ext;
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

    wire is_sdram = (mem_addr[31] == 1'b1);
    wire is_clint = (mem_addr[31:16] == 16'h0201);
    wire is_plic  = (mem_addr[31:24] == 8'h0C);
    wire is_con   = (mem_addr[31:12] == 20'h02008);
    wire is_ram   = !(is_sdram || is_clint || is_plic || is_con);
    wire is_write = (mem_wstrb != 4'b0);

    wire l1_ready; wire [31:0] l1_rdata;
    reg ready_r;
    always @(posedge clk) if (!resetn) ready_r <= 1'b0;
                          else          ready_r <= mem_valid && !is_sdram && !ready_r;
    wire sc_ready = ready_r;
    assign mem_ready = is_sdram ? l1_ready : sc_ready;
    wire sc_access = mem_valid && !is_sdram && !mem_ready;

    wire        clint_wen = is_clint && sc_access && is_write;
    wire [31:0] clint_rdata;
    clint u_clint(.clk(clk), .resetn(resetn), .wen(clint_wen), .addr(mem_addr),
                  .wdata(mem_wdata), .rdata(clint_rdata), .mtip(irq_timer), .msip_o(irq_soft));

    wire        plic_wen = is_plic && sc_access && is_write;
    wire        plic_ren = is_plic && sc_access && !is_write;
    wire [31:0] plic_rdata;
    plic #(.NSRC(1)) u_plic(.clk(clk), .resetn(resetn), .ren(plic_ren), .wen(plic_wen),
                  .addr(mem_addr), .wdata(mem_wdata), .rdata(plic_rdata),
                  .src(ext_src), .meip(irq_ext));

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

    always @(posedge clk) if (!resetn) con_last <= 32'd0;
                          else if (is_con && is_write && sc_access) con_last <= mem_wdata;

    // ---- SDRAM: L1 (clk) -> CDC-Bruecke -> sdram32 + Modell (mclk) ----
    localparam SDAW = 21;
    wire            sd_req, sd_we; wire [3:0] sd_wmask;
    wire [SDAW-1:0] sd_addr;    wire [31:0] sd_wdata, sd_rdata; wire sd_ready;
    wire [15:0]     sdto_count; wire [SDAW-1:0] sdto_addr; wire sdto_we;
    l1cache #(.AW(SDAW)) u_l1 (
        .clk(clk), .resetn(resetn),
        .req(mem_valid && is_sdram), .we(is_write), .wstrb(mem_wstrb),
        .word_addr(mem_addr[SDAW+1:2]), .wdata(mem_wdata),
        .ready(l1_ready), .rdata(l1_rdata),
        .sd_req(sd_req), .sd_we(sd_we), .sd_wmask(sd_wmask), .sd_addr(sd_addr),
        .sd_wdata(sd_wdata), .sd_ready(sd_ready), .sd_rdata(sd_rdata),
        .sdto_count(sdto_count), .sdto_addr(sdto_addr), .sdto_we(sdto_we));

    // CDC-Bruecke: CPU-Domaene (clk) <-> SDRAM-Domaene (mclk)
    localparam RB=8, CB=8, BB=2, CAW=BB+RB+CB;  // 18 Bit SDRAM-Adresse (Sim)
    wire            m_req, m_we; wire [3:0] m_wmask;
    wire [SDAW-1:0] m_addr;     wire [31:0] m_wdata, m_rdata; wire m_ready;
    cdc_sdram #(.AW(SDAW)) u_cdc (
        .clk(clk), .resetn(resetn),
        .c_req(sd_req), .c_we(sd_we), .c_wmask(sd_wmask), .c_addr(sd_addr),
        .c_wdata(sd_wdata), .c_ready(sd_ready), .c_rdata(sd_rdata),
        .mclk(mclk), .mresetn(mresetn),
        .m_req(m_req), .m_we(m_we), .m_wmask(m_wmask), .m_addr(m_addr),
        .m_wdata(m_wdata), .m_ready(m_ready), .m_rdata(m_rdata));

    wire sdc_cke, sdc_cs_n, sdc_ras_n, sdc_cas_n, sdc_we_n;
    wire [1:0] sdc_ba; wire [12:0] sdc_a; wire [3:0] sdc_dqm; wire [31:0] dq;
    sdram32 #(.ROWBITS(RB), .COLBITS(CB), .BABITS(BB), .CL(2)) u_sd (
        .clk(mclk), .resetn(mresetn),
        .req(m_req), .we(m_we), .wmask(m_wmask), .addr(m_addr[CAW-1:0]),
        .wdata(m_wdata), .ready(m_ready), .rdata(m_rdata),
        .sd_cke(sdc_cke), .sd_cs_n(sdc_cs_n), .sd_ras_n(sdc_ras_n),
        .sd_cas_n(sdc_cas_n), .sd_we_n(sdc_we_n), .sd_ba(sdc_ba), .sd_a(sdc_a),
        .sd_dqm(sdc_dqm), .sd_dq(dq));
    sdram32_model #(.ROWBITS(RB), .COLBITS(CB), .BABITS(BB), .CL(2)) u_sdmodel (
        .clk(mclk), .cke(sdc_cke), .cs_n(sdc_cs_n), .ras_n(sdc_ras_n),
        .cas_n(sdc_cas_n), .we_n(sdc_we_n), .ba(sdc_ba), .a(sdc_a),
        .dqm(sdc_dqm), .dq(dq));

    assign mem_rdata = is_sdram ? l1_rdata
                     : is_clint ? clint_rdata
                     : is_plic  ? plic_rdata : bram_q;
endmodule
`default_nettype wire
