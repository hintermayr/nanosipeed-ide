// soc_sdram_sd_board_pipe.v – Board-Top fuer den PIPELINE-Kern-Linux-SoC.
// Kopie von 04-.../soc_sdram_sd_board.v mit GENAU ZWEI Aenderungen:
//   1) Modulname -> soc_sdram_sd_board_pipe (Multi-Cycle-Baseline bleibt unberuehrt).
//   2) CPU-rPLL von 48 MHz auf 43,875 MHz, weil der Pipeline-Kern im Full-SoC nur
//      ~44,41 MHz schliesst (Limiter: dTLB-Lookup, s. NOTES-fmax-pipeline.md).
// Der CPU-Kern selbst kommt via Drop-in soc_pipe_coreswap.v (Modul heisst
// rv32ima_mmu_core) -> soc_sdlinux_top bleibt UNVERAENDERT.
//
// !!! DTB: timebase-frequency / clock-frequency MUSS = 43875000 sein (CLINT-mtime
//     taktet mit clk_cpu). Sonst falsche Linux-Zeit. Das ist eine Aenderung an der
//     BOARD.DTB auf der SD-Karte (eigenkern.dts neu bauen) – hier NICHT enthalten.
`default_nettype none

module soc_sdram_sd_board_pipe #(
    parameter BRAM_WORDS = 4096,
    parameter UART_DIV    = 381   // 43,875 MHz / 115200 ~= 380.9 -> 381 (uart2/SSH)
) (
    input  wire        clk27,
    output wire        uart_tx_pin,
    input  wire        uart_rx_pin,
    output wire        uart2_tx_pin,
    input  wire        uart2_rx_pin,
    output wire [5:0]  led,
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_wen_n,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    output wire [3:0]  O_sdram_dqm,
    inout  wire [31:0] IO_sdram_dq,
    output wire        sdc_sck,
    output wire        sdc_mosi,
    output wire        sdc_cs,
    input  wire        sdc_miso,
    output wire        tmds_clk_p, tmds_clk_n,
    output wire        tmds_d0_p,  tmds_d0_n,
    output wire        tmds_d1_p,  tmds_d1_n,
    output wire        tmds_d2_p,  tmds_d2_n,
    inout  wire        ps2_clk,
    inout  wire        ps2_data,
    output wire        eth_sck,
    output wire        eth_mosi,
    output wire        eth_cs,
    input  wire        eth_miso,
    output wire        ws2812_dout,
    inout  wire        onewire_dq,
    input  wire        quad_a,
    input  wire        quad_b,
    input  wire        ir_rx
);
    wire ow_oe;
    assign onewire_dq = ow_oe ? 1'b0 : 1'bz;
    wire ow_in = onewire_dq;

    wire clk_mem, sdramclk, pll_lock;
    wire clk_cpu, pll_cpu_lock;
    reg [9:0] pll_rst_cnt = 10'd0;
    reg       pll_rst = 1'b1;
    always @(posedge clk27) begin
        if (pll_rst_cnt != 10'h3FF) pll_rst_cnt <= pll_rst_cnt + 10'd1;
        else pll_rst <= 1'b0;
    end

    // SDRAM-Takt 36 MHz (unveraendert): 27 * 4/3, VCO 576 MHz.
    rPLL #(
        .FCLKIN("27"), .IDIV_SEL(2), .FBDIV_SEL(3), .ODIV_SEL(16),
        .PSDA_SEL("0100"), .DYN_SDIV_SEL(2), .DEVICE("GW1N-9C")
    ) pll (
        .CLKIN(clk27), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(pll_rst),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .DUTYDA(4'd0), .PSDA(4'd0), .FDLY(4'd0),
        .CLKOUT(clk_mem), .CLKOUTP(sdramclk),
        .CLKOUTD(), .CLKOUTD3(), .LOCK(pll_lock));

    // CPU-Takt 43,875 MHz = 27 * (FBDIV+1)/(IDIV+1) = 27*13/8. VCO = 43,875*16 =
    // 702 MHz (gueltiges 500..1250-Fenster), PFD = 27/8 = 3,375 MHz (>=3 ok).
    // Der Pipeline-Kern schliesst im Full-SoC bei 44,41 MHz -> 43,875 hat ~0,5 MHz
    // Marge. (Multi-Cycle-Baseline lief hier mit 48 MHz = 16/9.)
    rPLL #(
        .FCLKIN("27"), .IDIV_SEL(7), .FBDIV_SEL(12), .ODIV_SEL(16),
        .DYN_SDIV_SEL(2), .DEVICE("GW1N-9C")
    ) pll_cpu (
        .CLKIN(clk27), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(pll_rst),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .DUTYDA(4'd0), .PSDA(4'd0), .FDLY(4'd0),
        .CLKOUT(clk_cpu), .CLKOUTP(),
        .CLKOUTD(), .CLKOUTD3(), .LOCK(pll_cpu_lock));

    assign O_sdram_clk = sdramclk;

    wire both_locked = pll_lock & pll_cpu_lock;
    reg [7:0] por_m = 8'd0; reg resetn_mem = 1'b0;
    always @(posedge clk_mem) begin
        if (!both_locked) begin por_m <= 8'd0; resetn_mem <= 1'b0; end
        else if (por_m != 8'hFF) begin por_m <= por_m + 8'd1; resetn_mem <= 1'b0; end
        else resetn_mem <= 1'b1;
    end
    reg [7:0] por_c = 8'd0; reg resetn = 1'b0;
    always @(posedge clk_cpu) begin
        if (!both_locked) begin por_c <= 8'd0; resetn <= 1'b0; end
        else if (por_c != 8'hFF) begin por_c <= por_c + 8'd1; resetn <= 1'b0; end
        else resetn <= 1'b1;
    end

    wire [12:0] sd_a_full;
    assign O_sdram_addr = sd_a_full[10:0];

    soc_sdlinux_top #(
        .UART_DIV(UART_DIV), .BRAM_WORDS(BRAM_WORDS),
        .ROWBITS(11), .COLBITS(8), .BABITS(2),
        .T_RCD(2), .T_RP(2), .CL(2), .T_RFC(4), .T_MRD(2),
        .INIT_WAIT(4300), .REF_INTERVAL(135),
        .USE_HDMI(0)
    ) soc (
        .clk(clk_cpu), .resetn(resetn),
        .clk_mem(clk_mem), .resetn_mem(resetn_mem), .clk27(clk27),
        .uart_txd(uart_tx_pin), .uart_rxd(uart_rx_pin),
        .uart2_txd(uart2_tx_pin), .uart2_rxd(uart2_rx_pin),
        .sd_cke(O_sdram_cke), .sd_cs_n(O_sdram_cs_n), .sd_ras_n(O_sdram_ras_n),
        .sd_cas_n(O_sdram_cas_n), .sd_we_n(O_sdram_wen_n),
        .sd_ba(O_sdram_ba), .sd_a(sd_a_full), .sd_dqm(O_sdram_dqm), .sd_dq(IO_sdram_dq),
        .sdc_sck(sdc_sck), .sdc_mosi(sdc_mosi), .sdc_cs(sdc_cs), .sdc_miso(sdc_miso),
        .tmds_clk_p(tmds_clk_p), .tmds_clk_n(tmds_clk_n),
        .tmds_d0_p(tmds_d0_p), .tmds_d0_n(tmds_d0_n),
        .tmds_d1_p(tmds_d1_p), .tmds_d1_n(tmds_d1_n),
        .tmds_d2_p(tmds_d2_p), .tmds_d2_n(tmds_d2_n),
        .ps2_clk(ps2_clk), .ps2_data(ps2_data), .vid_lock(vid_lock),
        .eth_sck(eth_sck), .eth_mosi(eth_mosi), .eth_cs(eth_cs), .eth_miso(eth_miso),
        .ws_dout(ws2812_dout), .ow_oe(ow_oe), .ow_in(ow_in),
        .quad_a(quad_a), .quad_b(quad_b), .ir_in(ir_rx),
        .dbg_wedge_state(dbg_wedge_state), .dbg_fetch_stb(dbg_fetch_stb));

    wire [3:0] dbg_wedge_state; wire dbg_fetch_stb; wire vid_lock;
    reg [22:0] hb_ft = 23'd0;
    always @(posedge clk_cpu) if (dbg_fetch_stb) hb_ft <= hb_ft + 23'd1;
    assign led = ~{ both_locked, hb_ft[22], dbg_wedge_state };
endmodule
`default_nettype wire
