// soc_sdram_sd_board.v – Board-Top wie soc_sdram_board, zusaetzlich mit SD-Karten-
// Controller (ueber soc_sdlinux_top). Fuer "Kernel von SD laden": liest Image+DTB
// von der FAT32-microSD ins eingebettete SDRAM und springt nach S-Mode.
`default_nettype none

module soc_sdram_sd_board #(
    parameter BRAM_WORDS = 4096,
    parameter UART_DIV    = 469   // 54 MHz / 115200 ~= 468.75 -> 469 (uart2/SSH; CPU-Takt 54 MHz)
) (
    input  wire        clk27,
    output wire        uart_tx_pin,
    input  wire        uart_rx_pin,
    output wire        uart2_tx_pin,    // 2. UART (Serial-SSH)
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
    // microSD im SPI-Modus (CST: CLK=83, CMD/MOSI=82, D0/MISO=84, D3/CS=81)
    output wire        sdc_sck,
    output wire        sdc_mosi,
    output wire        sdc_cs,
    input  wire        sdc_miso,
    // HDMI/DVI-Textkonsole (TMDS-Paare, CST: 33..40) + PS/2-Tastatur (CST: 73/74)
    output wire        tmds_clk_p, tmds_clk_n,
    output wire        tmds_d0_p,  tmds_d0_n,
    output wire        tmds_d1_p,  tmds_d1_n,
    output wire        tmds_d2_p,  tmds_d2_n,
    inout  wire        ps2_clk,
    inout  wire        ps2_data,
    // Ethernet: SPI zum WIZnet W5500 (CST: SCK=76, MOSI=77, MISO=48, CS=49)
    output wire        eth_sck,
    output wire        eth_mosi,
    output wire        eth_cs,
    input  wire        eth_miso,
    // Zusatz-Peripherie (eigene MMIO-Module ab 0x0200A)
    output wire        ws2812_dout,     // WS2812/NeoPixel-Daten (CST: 79)
    inout  wire        onewire_dq,      // 1-Wire-Bus (open-drain, CST: 80, externer 4,7k-Pullup)
    input  wire        quad_a,          // Quadratur-Encoder A (CST: 85)
    input  wire        quad_b,          // Quadratur-Encoder B (CST: 86)
    input  wire        ir_rx            // IR-NEC-Empfaenger, aktiv-LOW (CST: 75)
);
    // 1-Wire open-drain: Master zieht nach LOW (ow_oe) oder gibt frei (Hi-Z, Pullup -> HIGH)
    wire ow_oe;
    assign onewire_dq = ow_oe ? 1'b0 : 1'bz;
    wire ow_in = onewire_dq;
    // ZWEI Taktdomaenen: clk_mem (36 MHz, bewiesen-stabil) taktet NUR das SDRAM;
    // clk_cpu (54 MHz = 27*2, +50%) taktet CPU + Cache + MMIO. Dazwischen die
    // CDC-Bruecke (cdc_sdram.v). So bleibt die kritische SDRAM-Read-Capture bei
    // 36 MHz, waehrend der Kern hochdreht (soc.clk-Fmax ~66 MHz gibt den Spielraum).
    wire clk_mem, sdramclk, pll_lock;    // SDRAM-Domaene (= bisheriger sysclk)
    wire clk_cpu, pll_cpu_lock;          // CPU-Domaene (neu)
    // rPLL-Reset-Puls auf clk27 (laeuft immer): haelt die PLL beim Start ~24us im
    // Reset und gibt sie dann frei -> sie lockt auch bei SRAM-Reconfig zuverlaessig
    // (ohne Puls blieb pll_lock nach Reconfig teils 0 -> resetn gesperrt -> Board stumm).
    reg [9:0] pll_rst_cnt = 10'd0;
    reg       pll_rst = 1'b1;
    always @(posedge clk27) begin
        if (pll_rst_cnt != 10'h3FF) pll_rst_cnt <= pll_rst_cnt + 10'd1;
        else pll_rst <= 1'b0;
    end
    // Systemtakt 36 MHz (= 27 * (FBDIV+1)/(IDIV+1) = 27*4/3). VCO = 36*16 = 576 MHz
    // (gueltiges 500..1250-MHz-Fenster), PFD = 27/3 = 9 MHz (gesund). CLKOUTP
    // (SDRAM-Takt) phasenverschoben (PSDA "0100"), laeuft mit 36 MHz mit.
    // GRENZTEST 36 MHz (+33%): zwischen 33,75 (stabil bis Login, verifiziert) und
    // 40,5 (reproduzierbar instabil: Illegal-Instruction-M-Trap beim Linux-Start,
    // GW2AR-SDRAM-Read-Capture kippt Bytes). NUR FLUECHTIG IN SRAM TESTEN.
    // DTB-Zeitbasis MUSS = Systemtakt sein. Teiler-Stufen (eigenkern.dts anpassen):
    //   27    MHz: IDIV_SEL(0) FBDIV_SEL(0) ODIV_SEL(32)   (sd_linux_27mhz.fs)
    //   33,75 MHz: IDIV_SEL(3) FBDIV_SEL(4) ODIV_SEL(16)   (stabil, sd_linux_3375.fs)
    //   36    MHz: IDIV_SEL(2) FBDIV_SEL(3) ODIV_SEL(16)   (Test)
    //   40,5  MHz: IDIV_SEL(1) FBDIV_SEL(2) ODIV_SEL(16)   (INSTABIL, nicht nutzen)
    rPLL #(
        .FCLKIN("27"), .IDIV_SEL(2), .FBDIV_SEL(3), .ODIV_SEL(16),
        .PSDA_SEL("0100"), .DYN_SDIV_SEL(2), .DEVICE("GW1N-9C")
    ) pll (
        .CLKIN(clk27), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(pll_rst),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .DUTYDA(4'd0), .PSDA(4'd0), .FDLY(4'd0),
        .CLKOUT(clk_mem), .CLKOUTP(sdramclk),
        .CLKOUTD(), .CLKOUTD3(), .LOCK(pll_lock));

    // 2. rPLL: CPU-Takt 54 MHz = 27 * (FBDIV+1)/(IDIV+1) = 27*2/1. VCO = 54*16 = 864 MHz
    // (gueltiges 500..1250-MHz-Fenster), PFD = 27/1 = 27 MHz (gesund). Keine Phase noetig.
    // Die beiden PLLs sind unabhaengig -> echte asynchrone Domaenen; die CDC-Bruecke
    // synchronisiert sauber. DTB timebase-/clock-frequency MUSS = 54 MHz sein.
    // CPU-Takt 48 MHz = 27 * 16/9. VCO = 48*16 = 768 MHz (gueltig), PFD = 27/9 = 3 MHz
    // (Minimum). Nach dem Zwei-Phasen-Dividierer-Umbau liegt der geroutete clk_cpu-Fmax
    // bei ~68,6 MHz -> 48 MHz hat Marge ~1,43 (54 war bei Fmax 66 marginal). SDRAM bleibt
    // unabhaengig bei 36 MHz. DTB timebase-/clock-frequency MUSS = 48 MHz sein.
    rPLL #(
        .FCLKIN("27"), .IDIV_SEL(8), .FBDIV_SEL(15), .ODIV_SEL(16),
        .DYN_SDIV_SEL(2), .DEVICE("GW1N-9C")
    ) pll_cpu (
        .CLKIN(clk27), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(pll_rst),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .DUTYDA(4'd0), .PSDA(4'd0), .FDLY(4'd0),
        .CLKOUT(clk_cpu), .CLKOUTP(),
        .CLKOUTD(), .CLKOUTD3(), .LOCK(pll_cpu_lock));

    assign O_sdram_clk = sdramclk;

    // Reset pro Domaene, beide erst frei, wenn BEIDE PLLs gelockt sind. Je ein
    // POR-Zaehler im eigenen Takt (saubere Reset-Synchronisation in jeder Domaene).
    wire both_locked = pll_lock & pll_cpu_lock;
    reg [7:0] por_m = 8'd0; reg resetn_mem = 1'b0;
    always @(posedge clk_mem) begin
        if (!both_locked) begin por_m <= 8'd0; resetn_mem <= 1'b0; end
        else if (por_m != 8'hFF) begin por_m <= por_m + 8'd1; resetn_mem <= 1'b0; end
        else resetn_mem <= 1'b1;
    end
    reg [7:0] por_c = 8'd0; reg resetn = 1'b0;   // resetn = CPU-Domaene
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
        .INIT_WAIT(4300), .REF_INTERVAL(135),  // 4300 @36MHz = 119us (>=100us Power-up); 135 @36MHz = 3,75us Refresh
        .USE_HDMI(0)                            // HDMI aus: 2. rPLL fuer den CPU-Takt frei (Konsole laeuft ueber UART)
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

    // ---- Diagnose-LEDs: zeigen den HART-WEDGE-Zustand, wenn die CPU keine Instruktion
    // mehr retiriert (keine UART/Firmware mehr moeglich). LED3..0 = FSM-Zustand beim
    // laengsten Stall (S_FETCH=0..S_TR_AD=11). LED4 = Fetch-Heartbeat (blinkt solange die
    // CPU Befehle holt; bleibt stehen = wedged). LED5 = PLL-Lock.
    wire [3:0] dbg_wedge_state; wire dbg_fetch_stb; wire vid_lock;
    reg [22:0] hb_ft = 23'd0;
    always @(posedge clk_cpu) if (dbg_fetch_stb) hb_ft <= hb_ft + 23'd1;
    assign led = ~{ both_locked, hb_ft[22], dbg_wedge_state };   // aktiv-low: {LED5,LED4,LED3..0}
endmodule
