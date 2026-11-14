// text_gen – Farbiger Textmodus für den HDMI-Ausgang (NanoSipeed IDE)
// 80x60 Zeichen (8x8-Font) auf 640x480. Zeichencode aus dem Zeichen-RAM
// (screen.hex), Pixelzeile aus dem Font-ROM (font.hex), Farbe aus dem Farb-RAM
// (je Zelle 1 Byte: Bit[3:0]=Vordergrund, Bit[7:4]=Hintergrund; 16-Farben-
// Palette). 2-stufige Pipeline. Getrennte Schreibports für Zeichen und Farbe
// (CPU-Domäne wclk). Reine Logik – simulierbar.
`default_nettype none

module text_gen #(parameter COLS = 80, parameter ROWS = 60) (
    input  wire       pclk,
    input  wire [9:0] hc,
    input  wire [9:0] vc,
    input  wire       de,
    input  wire       hs,
    input  wire       vs,
    // Schreibport Zeichen-RAM (CPU-Domäne)
    input  wire        wclk,
    input  wire        we,
    input  wire [12:0] waddr,
    input  wire [7:0]  wdata,
    // Schreibport Farb-RAM (CPU-Domäne)
    input  wire        cwe,
    input  wire [12:0] cwaddr,
    input  wire [7:0]  cwdata,
    output reg  [7:0] red,
    output reg  [7:0] green,
    output reg  [7:0] blue,
    output wire       de_o,
    output wire       hs_o,
    output wire       vs_o
);
    reg [7:0] charram [0:COLS*ROWS-1];
    reg [7:0] colram  [0:COLS*ROWS-1];
    reg [7:0] fontrom [0:2047];
    integer k;
    initial begin
        $readmemh("screen.hex", charram);
        $readmemh("font.hex", fontrom);
        for (k = 0; k < COLS*ROWS; k = k + 1) colram[k] = 8'h03;  // Vordergrund 3 (grün), Hintergrund 0
    end

    wire [6:0] col  = hc[9:3];
    wire [2:0] cpix = hc[2:0];
    wire [6:0] row  = vc[9:3];
    wire [2:0] rpix = vc[2:0];
    wire [12:0] caddr = row*COLS + col;

    reg [7:0] cc, colb, colb1, frow;
    reg [2:0] rpix1, cpix1, cpix2;
    reg       de1, de2, hs1, hs2, vs1, vs2;

    always @(posedge wclk) if (we)  charram[waddr]  <= wdata;
    always @(posedge wclk) if (cwe) colram[cwaddr]  <= cwdata;

    always @(posedge pclk) begin
        cc    <= charram[caddr];
        colb  <= colram[caddr];
        colb1 <= colb;
        rpix1 <= rpix;
        frow  <= fontrom[{cc, rpix1}];
        cpix1 <= cpix; cpix2 <= cpix1;
        de1 <= de; de2 <= de1;
        hs1 <= hs; hs2 <= hs1;
        vs1 <= vs; vs2 <= vs1;
    end

    wire       px  = frow[7 - cpix2];
    wire [3:0] idx = px ? colb1[3:0] : colb1[7:4];

    // 16-Farben-Palette (eigene RGB-Werte)
    reg [23:0] rgb;
    always @(*) case (idx)
        4'h0: rgb = 24'h000000; 4'h1: rgb = 24'hFFFFFF;
        4'h2: rgb = 24'hC03030; 4'h3: rgb = 24'h30D040;
        4'h4: rgb = 24'h3040E0; 4'h5: rgb = 24'h30C0C0;
        4'h6: rgb = 24'hC040C0; 4'h7: rgb = 24'hD0D040;
        4'h8: rgb = 24'hD08020; 4'h9: rgb = 24'h805020;
        4'hA: rgb = 24'hFF8080; 4'hB: rgb = 24'h505050;
        4'hC: rgb = 24'h909090; 4'hD: rgb = 24'h90F090;
        4'hE: rgb = 24'h90A0FF; default: rgb = 24'hC0C0C0;
    endcase

    always @(*) begin
        if (de2) begin red = rgb[23:16]; green = rgb[15:8]; blue = rgb[7:0]; end
        else     begin red = 8'd0;       green = 8'd0;      blue = 8'd0;     end
    end
    assign de_o = de2;
    assign hs_o = hs2;
    assign vs_o = vs2;
endmodule
