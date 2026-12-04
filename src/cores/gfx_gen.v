// gfx_gen – Grafik-Framebuffer-Pixelerzeugung für den HDMI-Ausgang (NanoSipeed IDE)
// 320x200, 4 Farben (2 Bit/Pixel, 4 Pixel/Byte), auf 640x480 2x skaliert (640x400
// aktiv, oben/unten 40 px Rand). Lineares Framebuffer-Layout: addr = y*80 + x/4,
// Pixel-Bits von links: [7:6]=P0 [5:4]=P1 [3:2]=P2 [1:0]=P3. 4-Farben-Palette
// (eigene Werte). Schreibport in der CPU-Domäne (wclk). Reine Logik, simulierbar.
`default_nettype none

module gfx_gen (
    input  wire        pclk,
    input  wire [9:0]  hc,
    input  wire [9:0]  vc,
    input  wire        de,
    input  wire        hs,
    input  wire        vs,
    // Framebuffer-Schreibport (CPU-Domäne)
    input  wire        wclk,
    input  wire        we,
    input  wire [13:0] waddr,
    input  wire [7:0]  wdata,
    // Hardware-Mauszeiger (8x8-Pfeil, in der Pixel-Domäne eingeblendet)
    input  wire        cur_en,
    input  wire [8:0]  cur_x,
    input  wire [7:0]  cur_y,
    output reg  [7:0]  red,
    output reg  [7:0]  green,
    output reg  [7:0]  blue,
    output wire        de_o,
    output wire        hs_o,
    output wire        vs_o
);
    reg [7:0] fb [0:16383];
    initial $readmemh("fb.hex", fb);

    wire [8:0] cx = hc[9:1];                 // 0..319
    wire [7:0] cy = (vc - 10'd40) >> 1;      // gültig für 40<=vc<440
    wire active = de && (vc >= 10'd40) && (vc < 10'd440);
    wire [13:0] fbaddr = (cy << 6) + (cy << 4) + (cx >> 2);  // cy*80 + cx/4

    reg [7:0] fbb;
    reg [1:0] cx1;
    reg       a1, de1, hs1, vs1;

    always @(posedge wclk) if (we) fb[waddr] <= wdata;

    // --- Mauszeiger: 8x8-Pfeil (eigene Form), Hotspot oben links ---
    wire       hitx = cur_en && (cx >= cur_x) && (cx < cur_x + 9'd8);
    wire       hity = (cy >= cur_y) && (cy < cur_y + 8'd8);
    wire [2:0] cdx  = cx[2:0] - cur_x[2:0];
    wire [2:0] cdy  = cy[2:0] - cur_y[2:0];
    reg  [7:0] crow;
    always @(*) case (cdy)             // 1 = Zeiger-Pixel (von links, Bit7)
        3'd0: crow = 8'b11000000;
        3'd1: crow = 8'b11100000;
        3'd2: crow = 8'b11110000;
        3'd3: crow = 8'b11111000;
        3'd4: crow = 8'b11111100;
        3'd5: crow = 8'b11111110;
        3'd6: crow = 8'b11111000;
        default: crow = 8'b10011000;
    endcase
    wire cur_px = hitx && hity && crow[3'd7 - cdx];

    reg cur1;
    always @(posedge pclk) begin
        fbb <= fb[fbaddr];
        cx1 <= cx[1:0];
        a1  <= active;
        de1 <= de; hs1 <= hs; vs1 <= vs;
        cur1 <= cur_px;
    end

    wire [1:0] pix = (fbb >> ((3 - cx1) << 1)) & 2'b11;

    reg [23:0] rgb;
    always @(*) case (pix)                   // 4-Farben-Palette (eigene Werte)
        2'd0: rgb = 24'h101018;              // dunkelblau/schwarz
        2'd1: rgb = 24'h3050F0;              // blau
        2'd2: rgb = 24'hF0D040;              // gelb
        default: rgb = 24'hFFFFFF;           // weiß
    endcase

    always @(*) begin
        if (!de1)         begin red=8'd0;  green=8'd0;  blue=8'd0;  end
        else if (cur1 && a1) begin red=8'hFF; green=8'hFF; blue=8'hFF; end  // Mauszeiger
        else if (!a1)     begin red=8'h10; green=8'h10; blue=8'h30; end  // Rand
        else begin red=rgb[23:16]; green=rgb[15:8]; blue=rgb[7:0]; end
    end
    assign de_o = de1;
    assign hs_o = hs1;
    assign vs_o = vs1;
endmodule
