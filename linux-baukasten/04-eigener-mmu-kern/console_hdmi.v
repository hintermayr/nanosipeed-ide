// console_hdmi.v – memory-mapped Textkonsole über HDMI/DVI + PS/2-Tastatur.
//
// Die SBI-Firmware (boot_sd.c) schreibt Zeichen ins Text-RAM (Cursor + Scrolling
// macht die Firmware in Software) und liest PS/2-Scancodes. Damit erscheint die
// komplette hvc0-Konsole am Monitor und nimmt die PS/2-Tastatur an – OHNE eine
// Linux-Treiber-Änderung (die Konsole läuft ja über SBI, und SBI ist die Firmware).
//
// Textmodus 80x60 Zeichen (8x8-Font) auf 640x480@60, grün auf schwarz (Attribut
// 0x03). Eigener Video-PLL (27 -> 126 MHz Serial, /5 -> 25,2 MHz Pixel), TMDS wie
// in text_hdmi.v. Der Zeichen-RAM-Schreibport liegt in der CPU-Taktdomäne (clk);
// das Dual-Port-RAM in text_gen erledigt den Taktdomänen-Übergang zur Pixeldomäne.
//
// Registerkarte (Basis 0x0200_8000, off = addr[7:0]):
//   0x00 RW ADDR   Schreib-/Cursor-Adresse (Zelle = row*80 + col, 0..4799)
//   0x04 W  CHAR   Zeichencode -> charram[ADDR], colram[ADDR]=ATTR, dann ADDR++
//   0x08 RW ATTR   Farbattribut (Bit[3:0]=Vordergrund, Bit[7:4]=Hintergrund)
//   0x0C R  KEY    {valid, 23'b0, scancode}; Lesen löscht valid (Pop)
//
// Abhängigkeiten: text_gen.v, tmds_encoder.v, oser10x.v, ps2_host.v (src/cores)
// + font.hex, screen.hex im Build-Verzeichnis. Gowin-Primitive -> nur Synthese
// (nicht in iverilog simulierbar), am Board verifiziert.
`default_nettype none

module console_hdmi (
    input  wire        clk,         // CPU-Takt (sysclk)
    input  wire        resetn,
    input  wire        clk27,       // Referenz für den Video-PLL
    // CPU-Bus (wie sd_mac)
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    // HDMI/DVI (TMDS, True-LVDS-Paare)
    output wire        tmds_clk_p,  output wire tmds_clk_n,
    output wire        tmds_d0_p,   output wire tmds_d0_n,
    output wire        tmds_d1_p,   output wire tmds_d1_n,
    output wire        tmds_d2_p,   output wire tmds_d2_n,
    // PS/2-Tastatur (Open-Drain, Pull-Up am Pin)
    inout  wire        ps2_clk,
    inout  wire        ps2_data,
    output wire        vid_lock     // PLL-Lock (für Diagnose-LED)
);
    // ---------------- CPU-Domäne: Register + Schreibport ----------------
    wire [7:0] off = addr[7:0];
    reg  [12:0] waddr;              // nächste Schreib-/Cursor-Zelle
    reg  [12:0] w_cell;             // Zelle, die GERADE geschrieben wird (1 Takt gehalten)
    reg  [7:0]  attr;               // aktuelles Farbattribut
    reg  [7:0]  char_d;             // zu schreibender Zeichencode
    reg         we_c, cwe_c;        // 1-Takt-Schreibpulse (Zeichen / Farbe)
    reg  [5:0]  scroll_base;        // Hardware-Scroll: physische Zeile ganz oben (0..59)
    reg         scroll_tog;         // toggelt bei jedem SCROLL-Schreibzugriff (CDC-Handshake)

    wire [7:0] ps2_sc; wire ps2_rv; // PS/2-Empfang
    reg  [7:0] key_data; reg key_valid;

    always @(posedge clk) begin
        we_c <= 1'b0; cwe_c <= 1'b0;
        if (!resetn) begin
            waddr <= 13'd0; attr <= 8'h03; key_valid <= 1'b0; w_cell <= 13'd0;
            scroll_base <= 6'd0; scroll_tog <= 1'b0;
        end else begin
            if (ps2_rv) begin key_data <= ps2_sc; key_valid <= 1'b1; end
            if (wen) case (off)
                8'h00: waddr <= wdata[12:0];
                8'h04: begin
                    char_d <= wdata[7:0]; w_cell <= waddr;   // alte Adresse halten
                    we_c <= 1'b1; cwe_c <= 1'b1;
                    waddr <= (waddr >= 13'd4799) ? 13'd0 : waddr + 13'd1;
                end
                8'h08: attr <= wdata[7:0];
                8'h10: begin scroll_base <= wdata[5:0]; scroll_tog <= ~scroll_tog; end
                default: ;
            endcase
            if (ren && off == 8'h0C) key_valid <= 1'b0;      // Pop beim Lesen
        end
    end

    always @* begin
        case (off)
            8'h00: rdata = {19'b0, waddr};
            8'h08: rdata = {24'b0, attr};
            8'h0C: rdata = {key_valid, 23'b0, key_data};
            8'h10: rdata = {26'b0, scroll_base};
            default: rdata = 32'd0;
        endcase
    end

    // ---------------- PS/2-Empfänger (CPU-Takt, nur RX) ----------------
    ps2_host u_ps2 (
        .clk(clk), .ps2_clk(ps2_clk), .ps2_data(ps2_data),
        .tx_start(1'b0), .tx_byte(8'd0), .tx_busy(),
        .rx_data(ps2_sc), .rx_valid(ps2_rv)
    );

    // ---------------- Video-PLL: 27 -> 126 MHz Serial, /5 -> 25,2 MHz Pixel ----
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
    assign vid_lock = pll_lock;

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

    // ---------------- Hardware-Scroll: Lese-Offset in der Pixeldomäne ----------
    // Die CPU verschiebt nur scroll_base (physische Zeile ganz oben); der Video-
    // Leseport wird um base*8 Pixelzeilen (= base Zeichenzeilen) mit Umlauf bei
    // 480 versetzt. So entfällt das Vollbild-Neuschreiben beim Scrollen (vorher
    // ~4800 Zellen/Zeile) und damit das Read-during-Write-Tearing.
    // CDC CPU->Pixel: Toggle-Handshake (base ist zwischen Schreibzugriffen stabil,
    // wird nach erkanntem Toggle kohärent in base_hold übernommen). base_px wird
    // pro SCANZEILE im H-Blank (hc==HA) nachgeführt: so folgt das Lese-Mapping dem
    // Schreib-Mapping der Firmware dicht (Latenz <= 1 Zeile << Scroll-Abstand), auch
    // wenn beim Boot-Spam viele Male pro Frame gescrollt wird -> keine Zerstückelung.
    // Innerhalb einer Zeile (hc=0..HA-1) bleibt base_px konstant -> kein Intra-Zeilen-
    // Tear; nur an Zeilengrenzen kann bei sehr schnellem Scrollen eine 1-Zeilen-Naht
    // entstehen (normales Scroll-Verhalten, lesbar).
    reg [2:0] tog_s;                         // 3-FF-Synchronisierer für scroll_tog
    reg [5:0] base_hold = 6'd0, base_px = 6'd0;
    always @(posedge pixel_clk) begin
        tog_s <= {tog_s[1:0], scroll_tog};
        if (tog_s[2] ^ tog_s[1]) base_hold <= scroll_base;   // base jetzt stabil -> übernehmen
        // base_px NUR einmal pro Frame im V-Blank uebernehmen -> im GESAMTEN sichtbaren
        // Frame KONSTANT. Sonst (pro Scanzeile) aendert base_px sich mitten im Bild,
        // wenn die Firmware beim Boot-Spam mehrmals pro Frame scrollt -> verschiedene
        // Bildzeilen mappen mit verschiedenem base auf verschiedene phys. Zeilen ->
        // ZERSTUECKELUNG. Pro Frame konstant = konsistenter Snapshot = flues. Scrollen.
        if (vc == VA && hc == 10'd0) base_px <= base_hold;    // Start des V-Blanks
    end
    wire [10:0] vc_sh = {1'b0, vc} + {base_px, 3'b0};        // vc + base*8
    wire [10:0] vc_wrap = (vc_sh >= VA) ? (vc_sh - VA) : vc_sh;
    wire [9:0]  vc_rd = (vc < VA) ? vc_wrap[9:0] : vc;        // nur im sichtbaren Bereich umlaufen

    // ---------------- Textgenerator (Pixel liest, CPU schreibt) ----------------
    wire [7:0] red, green, blue;
    wire de_t, hs_t, vs_t;
    text_gen u_txt (
        .pclk(pixel_clk), .hc(hc), .vc(vc_rd), .de(de), .hs(hsync), .vs(vsync),
        .wclk(clk), .we(we_c),  .waddr(w_cell), .wdata(char_d),
        .cwe(cwe_c), .cwaddr(w_cell), .cwdata(attr),
        .red(red), .green(green), .blue(blue), .de_o(de_t), .hs_o(hs_t), .vs_o(vs_t)
    );

    // ---------------- TMDS-Encodierung + Serialisierung ----------------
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
