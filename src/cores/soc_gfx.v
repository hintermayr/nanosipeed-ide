// soc_gfx – RISC-V + Grafik-HDMI (für den CPC-6128-Emulator) auf dem Tang Nano 20K.
// PicoRV32 + Framebuffer (320x200, 4 Farben) über HDMI + UART. Die Firmware (ein
// Z80-Emulator) zeichnet ins Framebuffer. Benötigt picorv32.v, soc_gfx_core.v,
// gfx_gen.v, tmds_encoder.v, oser10x.v, uart_tx.v, uart_rx.v, fb.hex, firmware.hex.
// Pins: HDMI wie hdmi.cst, uart_tx=69, uart_rx=70, LED 15-20.
`default_nettype none

module soc_gfx (
    input  wire clk27,
    output wire uart_tx_pin,
    input  wire uart_rx_pin,
    output wire sd_sck,  output wire sd_mosi,  input wire sd_miso,  output wire sd_cs,
    inout  wire ps2_clk,  inout  wire ps2_data,
    input  wire kbd_clk,  input  wire kbd_data,
    output wire tmds_clk_p,  output wire tmds_clk_n,
    output wire tmds_d0_p,   output wire tmds_d0_n,
    output wire tmds_d1_p,   output wire tmds_d1_n,
    output wire tmds_d2_p,   output wire tmds_d2_n,
    output wire [5:0] led
);
    wire serial_clk, pixel_clk, pll_lock;
    rPLL #(
        .FCLKIN("27"), .DYN_IDIV_SEL("false"), .IDIV_SEL(2),
        .DYN_FBDIV_SEL("false"), .FBDIV_SEL(13),
        .DYN_ODIV_SEL("false"), .ODIV_SEL(8),
        .PSDA_SEL("0000"), .DYN_DA_EN("true"), .DUTYDA_SEL("1000"),
        .CLKOUT_FT_DIR(1'b1), .CLKOUTP_FT_DIR(1'b1),
        .CLKOUT_DLY_STEP(0), .CLKOUTP_DLY_STEP(0),
        .CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"),
        .CLKOUTP_BYPASS("false"), .CLKOUTD_BYPASS("false"),
        .DYN_SDIV_SEL(2), .CLKOUTD_SRC("CLKOUT"), .CLKOUTD3_SRC("CLKOUT"),
        .DEVICE("GW2AR-18C")
    ) u_pll (
        .CLKOUT(serial_clk), .LOCK(pll_lock), .CLKOUTP(), .CLKOUTD(),
        .CLKOUTD3(), .RESET(1'b0), .RESET_P(1'b0), .CLKIN(clk27),
        .CLKFB(1'b0), .FBDSEL(6'b0), .IDSEL(6'b0), .ODSEL(6'b0),
        .PSDA(4'b0), .DUTYDA(4'b0), .FDLY(4'b0)
    );
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) u_div (
        .CLKOUT(pixel_clk), .HCLKIN(serial_clk), .RESETN(pll_lock), .CALIB(1'b0)
    );

    reg [7:0] rstcnt = 0;
    wire resetn = rstcnt[7];
    always @(posedge clk27) if (!resetn) rstcnt <= rstcnt + 8'd1;

    localparam HA=640, HFP=16, HSW=96, HTOT=800;
    localparam VA=480, VFP=10, VSW=2,  VTOT=525;
    reg [9:0] hc = 0, vc = 0;
    always @(posedge pixel_clk) begin
        if (hc == HTOT-1) begin hc <= 0; vc <= (vc == VTOT-1) ? 10'd0 : vc + 10'd1; end
        else hc <= hc + 10'd1;
    end
    wire de    = (hc < HA) && (vc < VA);
    wire hsync = ~((hc >= HA+HFP) && (hc < HA+HFP+HSW));
    wire vsync = ~((vc >= VA+VFP) && (vc < VA+VFP+VSW));

    wire [7:0] red, green, blue; wire de_t, hs_t, vs_t;
    soc_gfx_core #(.WORDS(12288), .DIVISOR(234)) u_core (
        .clk(clk27), .resetn(resetn),
        .pclk(pixel_clk), .hc(hc), .vc(vc), .de(de), .hs(hsync), .vs(vsync),
        .uart_rx_pin(uart_rx_pin), .uart_tx_pin(uart_tx_pin),
        .sd_sck(sd_sck), .sd_mosi(sd_mosi), .sd_miso(sd_miso), .sd_cs(sd_cs),
        .ps2_clk(ps2_clk), .ps2_data(ps2_data),
        .kbd_clk(kbd_clk), .kbd_data(kbd_data), .led(led),
        .red(red), .green(green), .blue(blue), .de_o(de_t), .hs_o(hs_t), .vs_o(vs_t)
    );

    wire [9:0] t_b, t_g, t_r;
    tmds_encoder enc_b (.clk(pixel_clk), .d(blue),  .c0(hs_t), .c1(vs_t), .de(de_t), .q(t_b));
    tmds_encoder enc_g (.clk(pixel_clk), .d(green), .c0(1'b0), .c1(1'b0), .de(de_t), .q(t_g));
    tmds_encoder enc_r (.clk(pixel_clk), .d(red),   .c0(1'b0), .c1(1'b0), .de(de_t), .q(t_r));

    wire s_clk, s_b, s_g, s_r;
    wire [9:0] t_c = 10'b0000011111;
    oser10x s0 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_c), .q(s_clk));
    oser10x s1 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_b), .q(s_b));
    oser10x s2 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_g), .q(s_g));
    oser10x s3 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_r), .q(s_r));

    TLVDS_OBUF ob_c (.I(s_clk), .O(tmds_clk_p), .OB(tmds_clk_n));
    TLVDS_OBUF ob_b (.I(s_b),   .O(tmds_d0_p),  .OB(tmds_d0_n));
    TLVDS_OBUF ob_g (.I(s_g),   .O(tmds_d1_p),  .OB(tmds_d1_n));
    TLVDS_OBUF ob_r (.I(s_r),   .O(tmds_d2_p),  .OB(tmds_d2_n));
endmodule
