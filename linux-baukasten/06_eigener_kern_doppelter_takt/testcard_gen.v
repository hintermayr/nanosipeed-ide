// testcard_gen - Diagnose-Testbild (640x480) als REINE Logik (simulierbar).
// Deckt die vier haeufigen DVI-Fehlerbilder ab:
//   * 1-px weisser Rand ganz aussen  -> Overscan/Beschnitt sichtbar (fehlt ein Rand,
//     schneidet der Monitor ab).
//   * 8x8-Gitter (gruene Linien)      -> Skalierung/Schraeglage sofort sichtbar
//     (ein exaktes Gitter wird wellig/schief, wenn der Monitor falsch abtastet).
//   * Farbbalken oben (8 Stueck)      -> Kanaele/Farbe (R/G/B vertauscht o. defekt?).
//   * feines Schachbrett unten (1 px) -> TMDS-Hochfrequenz-Stress (Verwischen?).
// Kombinatorisch aus hc/vc (0-Takt-Latenz) -> deckt sich mit dem tmds_encoder, der
// Farbe und de/sync im selben Takt bekommt. Keine Pipeline noetig.
`default_nettype none

module testcard_gen #(parameter HA = 640, parameter VA = 480) (
    input  wire [9:0] hc,
    input  wire [9:0] vc,
    input  wire       de,
    output reg  [7:0] red,
    output reg  [7:0] green,
    output reg  [7:0] blue
);
    wire [9:0] x = hc;
    wire [9:0] y = vc;
    wire border = (x == 0) || (x == HA-1) || (y == 0) || (y == VA-1);
    wire grid   = (x[2:0] == 3'd0) || (y[2:0] == 3'd0);   // 8x8-Raster
    wire chk = x[0] ^ y[0];                             // 1-px-Schachbrett

    // 8 Farbbalken je 80 px (Komparatorkette statt Division durch 80)
    reg [2:0] bar;
    always @(*) begin
        if      (x < 10'd80)  bar = 3'd0;
        else if (x < 10'd160) bar = 3'd1;
        else if (x < 10'd240) bar = 3'd2;
        else if (x < 10'd320) bar = 3'd3;
        else if (x < 10'd400) bar = 3'd4;
        else if (x < 10'd480) bar = 3'd5;
        else if (x < 10'd560) bar = 3'd6;
        else                  bar = 3'd7;
    end
    reg [23:0] barcol;
    always @(*) case (bar)                 // weiss, gelb, cyan, gruen, magenta, rot, blau, schwarz
        3'd0: barcol = 24'hFFFFFF;
        3'd1: barcol = 24'hFFFF00;
        3'd2: barcol = 24'h00FFFF;
        3'd3: barcol = 24'h00FF00;
        3'd4: barcol = 24'hFF00FF;
        3'd5: barcol = 24'hFF0000;
        3'd6: barcol = 24'h0000FF;
        default: barcol = 24'h000000;
    endcase

    reg [23:0] rgb;
    always @(*) begin
        if (!de)             rgb = 24'h000000;
        else if (border)     rgb = 24'hFFFFFF;          // Rand: weiss
        else if (y < 10'd64) rgb = barcol;              // oben: Farbbalken
        else if (y >= 10'd416) rgb = chk ? 24'hC0C0C0 : 24'h000000; // unten: Schachbrett
        else                 rgb = grid ? 24'h00C000 : 24'h000000;      // Mitte: 8x8-Gitter
    end

    always @(*) begin
        red   = rgb[23:16];
        green = rgb[15:8];
        blue  = rgb[7:0];
    end
endmodule
`default_nettype wire
