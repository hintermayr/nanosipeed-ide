// hdmi – HDMI/DVI-Testbild (640x480@60) für das Tang Nano 20K über die offene
// Toolchain. Erzeugt mit rPLL den 5x-Serialtakt (126 MHz) und per CLKDIV den
// Pixeltakt (25,2 MHz), kodiert R/G/B per TMDS und serialisiert mit OSER10 auf
// die differenziellen HDMI-Pins (TLVDS_OBUF). Blau-Kanal trägt HSYNC/VSYNC.
// HDMI-TMDS-Pins (Tang Nano 20K): clk 33/34, data0 35/36, data1 37/38,
// data2 39/40 (je p/n). Benötigt tmds_encoder.v + Gowin-Primitive (apicula).
`default_nettype none

module hdmi (
    input  wire clk27,
    output wire tmds_clk_p,  output wire tmds_clk_n,
    output wire tmds_d0_p,   output wire tmds_d0_n,   // Blau
    output wire tmds_d1_p,   output wire tmds_d1_n,   // Grün
    output wire tmds_d2_p,   output wire tmds_d2_n,   // Rot
    output wire [5:0] led
);
    // ---- Takte: 27 MHz -> 126 MHz (x14/3), /5 -> 25,2 MHz ----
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

    // ---- Video-Timing 640x480@60 (negative Syncs) ----
    localparam HA=640, HFP=16, HSW=96, HBP=48, HTOT=800;
    localparam VA=480, VFP=10, VSW=2,  VBP=33, VTOT=525;
    reg [9:0] hc = 0;
    reg [9:0] vc = 0;
    always @(posedge pixel_clk) begin
        if (hc == HTOT-1) begin
            hc <= 0;
            vc <= (vc == VTOT-1) ? 10'd0 : vc + 10'd1;
        end else hc <= hc + 10'd1;
    end
    wire de    = (hc < HA) && (vc < VA);
    wire hsync = ~((hc >= HA+HFP) && (hc < HA+HFP+HSW));   // aktiv-low
    wire vsync = ~((vc >= VA+VFP) && (vc < VA+VFP+VSW));

    // ---- Testbild: Farbverlauf + Balken ----
    wire [7:0] red   = de ? hc[7:0] : 8'd0;
    wire [7:0] green = de ? vc[7:0] : 8'd0;
    wire [7:0] blue  = de ? {hc[5:3], vc[4:0]} : 8'd0;

    // ---- TMDS-Encoder (Blau trägt die Syncs) ----
    wire [9:0] t_b, t_g, t_r;
    tmds_encoder enc_b (.clk(pixel_clk), .d(blue),  .c0(hsync), .c1(vsync), .de(de), .q(t_b));
    tmds_encoder enc_g (.clk(pixel_clk), .d(green), .c0(1'b0),  .c1(1'b0),  .de(de), .q(t_g));
    tmds_encoder enc_r (.clk(pixel_clk), .d(red),   .c0(1'b0),  .c1(1'b0),  .de(de), .q(t_r));

    // ---- Serialisierung 10:1 (OSER10) + differenzielle Ausgänge ----
    wire s_clk, s_b, s_g, s_r;
    wire [9:0] t_c = 10'b0000011111;   // Taktmuster für den TMDS-Clock-Kanal

    oser10x s0 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_c), .q(s_clk));
    oser10x s1 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_b), .q(s_b));
    oser10x s2 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_g), .q(s_g));
    oser10x s3 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_r), .q(s_r));

    TLVDS_OBUF ob_c (.I(s_clk), .O(tmds_clk_p), .OB(tmds_clk_n));
    TLVDS_OBUF ob_b (.I(s_b),   .O(tmds_d0_p),  .OB(tmds_d0_n));
    TLVDS_OBUF ob_g (.I(s_g),   .O(tmds_d1_p),  .OB(tmds_d1_n));
    TLVDS_OBUF ob_r (.I(s_r),   .O(tmds_d2_p),  .OB(tmds_d2_n));

    // LED5 = PLL eingerastet; untere Bits zeigen die Zeile (Lebenszeichen)
    assign led = ~{pll_lock, vc[8:4]};
endmodule

// Kapselt OSER10 (10:1-Serializer, D0 zuerst)
module oser10x (
    input  wire       pclk,
    input  wire       fclk,
    input  wire [9:0] d,
    output wire       q
);
    OSER10 #(.GSREN("false"), .LSREN("true")) u (
        .Q(q), .D0(d[0]), .D1(d[1]), .D2(d[2]), .D3(d[3]), .D4(d[4]),
        .D5(d[5]), .D6(d[6]), .D7(d[7]), .D8(d[8]), .D9(d[9]),
        .PCLK(pclk), .FCLK(fclk), .RESET(1'b0)
    );
endmodule
