// text_gen – Textmodus-Pixelerzeugung für den HDMI-Ausgang (NanoSipeed IDE)
// 80x60 Zeichen (8x8-Font) auf 640x480. Liest Zeichencode aus dem Zeichen-RAM
// (screen.hex) und die Pixelzeile aus dem Font-ROM (font.hex), 2-stufige
// Pipeline. Grün auf Schwarz. Ein Schreibport für den Zeichen-RAM (für eine
// spätere CPU). Reine Logik – ohne Gowin-Primitive, daher simulierbar.
`default_nettype none

module text_gen #(parameter COLS = 80, parameter ROWS = 60) (
    input  wire       pclk,
    input  wire [9:0] hc,          // Pixelspalte 0..799
    input  wire [9:0] vc,          // Pixelzeile 0..524
    input  wire       de,          // aktives Bild
    input  wire       hs,
    input  wire       vs,
    // Schreibport Zeichen-RAM (eigener Takt -> CPU-Domäne; we=0 im Anzeige-Betrieb)
    input  wire        wclk,
    input  wire        we,
    input  wire [12:0] waddr,
    input  wire [7:0]  wdata,
    output wire [7:0] red,
    output wire [7:0] green,
    output wire [7:0] blue,
    output wire       de_o,
    output wire       hs_o,
    output wire       vs_o
);
    reg [7:0] charram [0:COLS*ROWS-1];
    reg [7:0] fontrom [0:2047];
    initial begin
        $readmemh("screen.hex", charram);
        $readmemh("font.hex", fontrom);
    end

    wire [6:0] col  = hc[9:3];
    wire [2:0] cpix = hc[2:0];
    wire [6:0] row  = vc[9:3];
    wire [2:0] rpix = vc[2:0];
    wire [12:0] caddr = row*COLS + col;

    reg [7:0] cc;
    reg [7:0] frow;
    reg [2:0] rpix1, cpix1, cpix2;
    reg       de1, de2, hs1, hs2, vs1, vs2;

    // Schreiben in der CPU-Domäne (wclk), Lesen in der Pixel-Domäne (pclk):
    // zweitaktiges BSRAM (semi dual port).
    always @(posedge wclk) if (we) charram[waddr] <= wdata;

    always @(posedge pclk) begin
        cc    <= charram[caddr];
        rpix1 <= rpix;
        frow  <= fontrom[{cc, rpix1}];
        cpix1 <= cpix; cpix2 <= cpix1;
        de1 <= de; de2 <= de1;
        hs1 <= hs; hs2 <= hs1;
        vs1 <= vs; vs2 <= vs1;
    end

    wire px = frow[7 - cpix2];
    assign red   = 8'd0;
    assign green = (de2 && px) ? 8'hFF : 8'd0;    // Grün-auf-Schwarz
    assign blue  = 8'd0;
    assign de_o  = de2;
    assign hs_o  = hs2;
    assign vs_o  = vs2;
endmodule
