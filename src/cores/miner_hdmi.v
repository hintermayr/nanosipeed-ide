// miner_hdmi – Bitcoin-Miner-Demo mit HDMI-Textanzeige (Tang Nano 20K)
// Instanziiert sha256d_miner (eigener Doppel-SHA256-Kern) und zeigt live auf dem
// 80x60-Textbildschirm: geprüfte Nonce, Anzahl Hashes, bestes Ergebnis
// (führende Null-Bits + zugehörige Nonce), den zuletzt berechneten Hash und
// einen „TREFFER"-Hinweis, sobald DIFFBITS niederwertige Null-Bits erreicht sind.
// Header = Bitcoin-Block #125552 (Demo-Vektor); Suche ab Nonce 0.
// Benötigt sha256d_miner.v, sha256.v, text_gen.v, tmds_encoder.v, oser10x.v,
// font.hex, screen.hex. Video/TMDS wie text_hdmi.v. Pins wie hdmi.cst.
// Lehr-/Demozweck – real chancenlos gegen ASIC-Miner.
`default_nettype none

module miner_hdmi (
    input  wire clk27,
    output wire tmds_clk_p,  output wire tmds_clk_n,
    output wire tmds_d0_p,   output wire tmds_d0_n,
    output wire tmds_d1_p,   output wire tmds_d1_n,
    output wire tmds_d2_p,   output wire tmds_d2_n,
    output wire [5:0] led
);
    // ---------------- Takt (PLL) ----------------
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

    // ---------------- Video-Timing 640x480@60 ----------------
    localparam HA=640, HFP=16, HSW=96, HTOT=800;
    localparam VA=480, VFP=10, VSW=2,  VTOT=525;
    reg [9:0] hc = 0, vc = 0;
    always @(posedge pixel_clk) begin
        if (hc == HTOT-1) begin
            hc <= 0;
            vc <= (vc == VTOT-1) ? 10'd0 : vc + 10'd1;
        end else hc <= hc + 10'd1;
    end
    wire de    = (hc < HA) && (vc < VA);
    wire hsync = ~((hc >= HA+HFP) && (hc < HA+HFP+HSW));
    wire vsync = ~((vc >= VA+VFP) && (vc < VA+VFP+VSW));

    // ---------------- Miner ----------------
    // Header Bitcoin-Block #125552 (kanonischer Demo-Vektor)
    localparam [511:0] B1  = 512'h01000000_81cd02ab_7e569e8b_cd9317e2_fe99f2de_44d49ab2_b8851ba4_a3080000_00000000_e320b6c2_fffc8d75_0423db8b_1eb942ae_710e951e_d797f7af_fc8892b0;
    localparam [95:0]  C96 = 96'hf1fc122b_c7f5d74d_f2b9441a;

    reg  [3:0] por = 4'd0;                 // Power-on-Reset für den Miner
    always @(posedge clk27) if (por != 4'hF) por <= por + 4'd1;
    wire rst_m = (por != 4'hF);

    wire [31:0]  m_nonce, m_best_nonce, m_found_nonce;
    wire [255:0] m_hash;
    wire         m_found;
    wire [6:0]   m_best_zeros;
    wire [47:0]  m_count;
    sha256d_miner #(.DIFFBITS(24)) u_miner (
        .clk(clk27), .rst(rst_m), .block1(B1), .const96(C96), .start_nonce(32'd0),
        .nonce(m_nonce), .hash_out(m_hash), .hash_valid(),
        .best_zeros(m_best_zeros), .best_nonce(m_best_nonce),
        .found(m_found), .found_nonce(m_found_nonce), .hash_count(m_count)
    );

    // ---------------- Text-Writer (schreibt Statistik in den Zeichen-RAM) ----------------
    function [7:0] hexd(input [3:0] n);
        hexd = (n < 4'd10) ? (8'h30 + {4'd0,n}) : (8'h41 + {4'd0,(n - 4'd10)});
    endfunction

    // Statische Beschriftungen (linksbündig, erstes Zeichen = MSB)
    localparam [8*34-1:0] T1       = "NANOSIPEED BITCOIN MINER  SHA-256d";
    localparam [8*35-1:0] T2       = "HEADER: BITCOIN BLOCK 125552 (DEMO)";
    localparam [8*10-1:0] S_NONCE  = "NONCE   0x";
    localparam [8*10-1:0] S_HASHES = "HASHES  0x";
    localparam [8*11-1:0] S_BEST   = "BEST ZEROS ";
    localparam [8*10-1:0] S_BNONCE = "  NONCE 0x";
    localparam [8*7-1:0]  S_HASH   = "HASH 0x";
    localparam [8*4-1:0]  S_DOTS   = " .. ";
    localparam [8*21-1:0] S_TREF   = "*** TREFFER! NONCE 0x";
    localparam [8*4-1:0]  S_TAIL   = " ***";

    wire [3:0] bz_tens = m_best_zeros / 7'd10;
    wire [3:0] bz_ones = m_best_zeros % 7'd10;

    localparam LAST = 5'd18;
    reg [4:0]  pc = 0;
    reg [5:0]  ci = 0;
    reg [5:0]  cur_len;
    reg [12:0] cur_base;
    reg [7:0]  cur_char;

    // Reihen-Basisadressen (row*80 + 4)
    localparam R2=13'd164, R4=13'd324, R7=13'd564, R8=13'd644,
               R9=13'd724, R10=13'd804, R12=13'd964;

    always @* begin
        cur_len = 6'd1; cur_base = 13'd0; cur_char = 8'h20;
        case (pc)
            5'd0:  begin cur_base=R2;        cur_len=6'd34; cur_char=T1[8*(34-1-ci)+:8]; end
            5'd1:  begin cur_base=R4;        cur_len=6'd35; cur_char=T2[8*(35-1-ci)+:8]; end
            5'd2:  begin cur_base=R7;        cur_len=6'd10; cur_char=S_NONCE[8*(10-1-ci)+:8]; end
            5'd3:  begin cur_base=R7+13'd10; cur_len=6'd8;  cur_char=hexd(m_nonce[4*(8-1-ci)+:4]); end
            5'd4:  begin cur_base=R8;        cur_len=6'd10; cur_char=S_HASHES[8*(10-1-ci)+:8]; end
            5'd5:  begin cur_base=R8+13'd10; cur_len=6'd12; cur_char=hexd(m_count[4*(12-1-ci)+:4]); end
            5'd6:  begin cur_base=R9;        cur_len=6'd11; cur_char=S_BEST[8*(11-1-ci)+:8]; end
            5'd7:  begin cur_base=R9+13'd11; cur_len=6'd2;  cur_char=(ci==0)?(8'h30+{4'd0,bz_tens}):(8'h30+{4'd0,bz_ones}); end
            5'd8:  begin cur_base=R9+13'd13; cur_len=6'd10; cur_char=S_BNONCE[8*(10-1-ci)+:8]; end
            5'd9:  begin cur_base=R9+13'd23; cur_len=6'd8;  cur_char=hexd(m_best_nonce[4*(8-1-ci)+:4]); end
            5'd10: begin cur_base=R10;        cur_len=6'd7; cur_char=S_HASH[8*(7-1-ci)+:8]; end
            5'd11: begin cur_base=R10+13'd7;  cur_len=6'd8; cur_char=hexd(m_hash[255-4*ci-:4]); end
            5'd12: begin cur_base=R10+13'd15; cur_len=6'd8; cur_char=hexd(m_hash[223-4*ci-:4]); end
            5'd13: begin cur_base=R10+13'd23; cur_len=6'd4; cur_char=S_DOTS[8*(4-1-ci)+:8]; end
            5'd14: begin cur_base=R10+13'd27; cur_len=6'd8; cur_char=hexd(m_hash[63-4*ci-:4]); end
            5'd15: begin cur_base=R10+13'd35; cur_len=6'd8; cur_char=hexd(m_hash[31-4*ci-:4]); end
            5'd16: begin cur_base=R12;        cur_len=6'd21; cur_char=m_found?S_TREF[8*(21-1-ci)+:8]:8'h20; end
            5'd17: begin cur_base=R12+13'd21; cur_len=6'd8;  cur_char=m_found?hexd(m_found_nonce[4*(8-1-ci)+:4]):8'h20; end
            5'd18: begin cur_base=R12+13'd29; cur_len=6'd4;  cur_char=m_found?S_TAIL[8*(4-1-ci)+:8]:8'h20; end
            default: begin cur_len=6'd1; cur_base=13'd0; cur_char=8'h20; end
        endcase
    end

    reg        we_r = 0;
    reg [12:0] waddr_r = 0;
    reg [7:0]  wdata_r = 0;
    always @(posedge clk27) begin
        we_r    <= 1'b1;
        waddr_r <= cur_base + {7'd0, ci};
        wdata_r <= cur_char;
        if (ci == cur_len - 6'd1) begin
            ci <= 6'd0;
            pc <= (pc == LAST) ? 5'd0 : pc + 5'd1;
        end else ci <= ci + 6'd1;
    end

    // ---------------- Textgenerator -> RGB ----------------
    wire [7:0] red, green, blue;
    wire de_t, hs_t, vs_t;
    text_gen u_txt (
        .pclk(pixel_clk), .hc(hc), .vc(vc), .de(de), .hs(hsync), .vs(vsync),
        .wclk(clk27), .we(we_r), .waddr(waddr_r), .wdata(wdata_r),
        .cwe(1'b0), .cwaddr(13'd0), .cwdata(8'd0),
        .red(red), .green(green), .blue(blue), .de_o(de_t), .hs_o(hs_t), .vs_o(vs_t)
    );

    // ---------------- TMDS + Serialisierung ----------------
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

    assign led = ~{pll_lock, m_found, m_count[25:22]};
endmodule
