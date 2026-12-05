# K14 – HDMI/DVI Output in Code (TMDS, Pixel, Timing)

After the processor ([K1](K1-code-rv32i.md)) and the Bitcoin miner
([K13](K13-code-bitcoin-miner.md)), one thing is still missing: what you see with
your eyes – a **real picture on an HDMI monitor**. This chapter dissects the
project's video output right on the real source files – no graphics card, no
framebuffer chip, just a few counters, a 10-bit encoder and a serializer. We follow
the path of a pixel from its position on the screen to the differential lines of
the HDMI connector.

The top file is [`miner_hdmi.v`](../../../src/cores/miner_hdmi.v). It displays the
miner's statistics and uses three further cores for this, which we will also open:
[`tmds_encoder.v`](../../../src/cores/tmds_encoder.v) (TMDS encoding),
[`oser10x.v`](../../../src/cores/oser10x.v) (serialization) and
[`text_gen.v`](../../../src/cores/text_gen.v) (character → pixel). Besides these,
the repo contains the closely related variants `hdmi.v`, `text_hdmi.v`,
`gfx_gen.v`/`gfx_hdmi.v` and the larger `soc_hdmi.v`/`soc_gfx.v` (the same video
chain on a PicoRV32 SoC) – their internals are the same, only the picture content
differs.

## K14.1 How does a picture come about at all?

A monitor draws the picture line by line, pixel by pixel – like an old picture
tube. For this you need two counters: one for the **column** (horizontal) and one
for the **row** (vertical). Every clock of the **pixel clock** is exactly one
pixel. Besides the *visible* area there is the **blanking interval** – formerly the
time in which the electron beam flew back, today pure convention that tells the
monitor the line/frame boundaries. In the blanking interval lie the **sync pulses**
HSYNC/VSYNC, with the "porches" (front porch and back porch) before and after.

This is what a line looks like (640×480@60 Hz, the values below appear exactly like
this in the code):

```
         |<--------------------- HTOT = 800 Pixel --------------------->|
   hc:   0                             640   656        752            800(=0)
         |<----- HA = 640 ------------>|<FP>|<-- HSW -->|<--- BP ------>|
         |        sichtbares Bild      | 16 |    96     |      48       |
         |          de = 1             |         de = 0 (Austastung)     |
                                        hsync-Impuls: hc in [656 .. 752)
```

```
   Vertikal analog, aber in ganzen Zeilen gezählt (vc):
         |<----- VA = 480 ------------>|<FP>|<-- VSW -->|<--- BP ------>|
   vc:   0                           480   490        492            525(=0)
         |        sichtbare Zeilen      | 10 |    2     |      33       |
                                        vsync-Impuls: vc in [490 .. 492)
```

Front porch, sync width and back porch, together with the visible area, make up the
total length. The back porch does not appear in the code as a number of its own, but
is the remainder: `HTOT - HA - HFP - HSW = 800 - 640 - 16 - 96 = 48`.

## K14.2 The video timing as counters in code

Exactly these numbers and counters are found unchanged in `miner_hdmi.v`:

```verilog
    // ---------------- Video timing 640x480@60 ----------------
    localparam HA=640, HFP=16, HSW=96, HTOT=800;
    localparam VA=480, VFP=10, VSW=2,  VTOT=525;
    reg [9:0] hc = 0, vc = 0;
    always @(posedge pixel_clk) begin
        if (hc == HTOT-1) begin
            hc <= 0;
            vc <= (vc == VTOT-1) ? 10'd0 : vc + 10'd1;
        end else hc <= hc + 10'd1;
    end
```

`hc` is the **horizontal pixel counter** (0 … 799), `vc` the **vertical line
counter** (0 … 524). Both are clocked by `pixel_clk`. When `hc` is at the end of
the line (`HTOT-1`), it jumps to 0 and `vc` counts one line further; at the end of
the frame (`VTOT-1`) `vc` also starts again at 0. That is the complete "raster
scan" – two counters, nothing more.

From the counter values the code derives the three decisive video signals purely
combinationally:

```verilog
    wire de    = (hc < HA) && (vc < VA);
    wire hsync = ~((hc >= HA+HFP) && (hc < HA+HFP+HSW));
    wire vsync = ~((vc >= VA+VFP) && (vc < VA+VFP+VSW));
```

- `de` (**Data Enable**) is 1 as long as we are in the visible area (`hc<640`
  **and** `vc<480`). Only then is real pixel color output.
- `hsync` is the line sync pulse: active (here **low**, hence the `~`) in the window
  `hc ∈ [HA+HFP, HA+HFP+HSW)` = `[656, 752)`.
- `vsync` likewise, but over the lines `vc ∈ [490, 492)`.

The negative polarity (`~…`) corresponds to the VESA specification for this mode:
both sync pulses are negative. The nice thing: timing does not "come about" by
configuring a chip, but through three comparisons on two counters.

## K14.3 Where the pixel clock comes from (PLL + divider)

640×480@60 Hz needs a pixel clock of ≈ 25.2 MHz (exactly: 800·525·60 ≈ 25.2 MHz).
The board, however, supplies only 27 MHz. The code generates both necessary clocks
from these 27 MHz with a Gowin **PLL** and a clock divider:

```verilog
    wire serial_clk, pixel_clk, pll_lock;
    rPLL #(
        .FCLKIN("27"), .IDIV_SEL(2),
        .FBDIV_SEL(13), .ODIV_SEL(8),
        // ...
        .DEVICE("GW2AR-18C")
    ) u_pll (
        .CLKOUT(serial_clk), .LOCK(pll_lock), .CLKIN(clk27),
        // ...
    );
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) u_div (
        .CLKOUT(pixel_clk), .HCLKIN(serial_clk), .RESETN(pll_lock), .CALIB(1'b0)
    );
```

The PLL computes `27 MHz / (IDIV+1) · (FBDIV+1) = 27 / 3 · 14 = 126 MHz` →
`serial_clk`. The `CLKDIV` with `DIV_MODE("5")` divides this by 5 → `pixel_clk` ≈
25.2 MHz. Important for K14: the **serial clock is five times as high as the pixel
clock**. Why exactly five (and not ten) becomes clear in K14.6. `pll_lock` reports
that the PLL has locked – this signal also ends up on an LED at the end.

## K14.4 DVI/HDMI via TMDS – why not just send the bits out?

You might think you just send the 8 bits of red, green, blue directly over eight
wires. That does not work for two reasons:

1. **Serial high speed.** HDMI transmits each color over **a single wire pair**, not
   in parallel. With a 25.2 MHz pixel clock and 10 bits per pixel (see below) that is
   252 Mbit/s per channel – this must go over a serial differential line.
2. **Signal quality.** Over such a fast line the receiver wants a signal with **as
   many zeros as ones** (DC balance, so that the coupling does not "drift away") and
   with **as few edges as possible** (less radiated interference, simpler clock
   recovery).

For this there is **TMDS** (*Transition Minimized Differential Signaling*): an
8b/10b-like encoding. From 8 data bits, **10 transmission bits** are made. The two
extra bits "cost" 25 % bandwidth, but buy exactly the two properties above –
minimized transitions and balanced DC component. The DVI 1.0 standard describes a
fixed algorithm for this, and exactly that is in `tmds_encoder.v`.

## K14.5 The `tmds_encoder` in real code

The module takes 8 data bits `d`, two control bits `c0`/`c1` and the data enable `de`
and delivers a 10-bit symbol `q`:

```verilog
module tmds_encoder (
    input  wire       clk,
    input  wire [7:0] d,       // 8-bit pixel channel
    input  wire       c0,      // control bit 0 (e.g. HSYNC on the blue channel)
    input  wire       c1,      // control bit 1 (e.g. VSYNC)
    input  wire       de,      // data enable (1 = active picture)
    output reg  [9:0] q = 0
);
```

**Stage 1 – minimize transitions.** First the number of ones in `d` is counted
(`n1d`). This decides whether the bits are chained by **XOR** or **XNOR**:

```verilog
    wire [3:0] n1d = d[0]+d[1]+d[2]+d[3]+d[4]+d[5]+d[6]+d[7];
    wire use_xnor = (n1d > 4'd4) || (n1d == 4'd4 && d[0] == 1'b0);
    wire [8:0] qm;
    assign qm[0] = d[0];
    assign qm[1] = use_xnor ? (qm[0] ~^ d[1]) : (qm[0] ^ d[1]);
    // ... qm[2] to qm[7] analogous ...
    assign qm[8] = use_xnor ? 1'b0 : 1'b1;
```

The continuous XOR/XNOR chain ensures that the result `qm` has as *few* bit changes
as possible (hence "Transition Minimized"). The ninth bit `qm[8]` remembers whether
XOR (`1`) or XNOR (`0`) was used – the receiver can thus compute backwards.

**Stage 2 – DC balancing.** Now a running **disparity** `cnt` (surplus of ones since
the start) decides whether the symbol `qm` is sent normally or inverted, so that
zeros and ones balance out in the long run:

```verilog
    wire [3:0] n1 = qm[0]+qm[1]+qm[2]+qm[3]+qm[4]+qm[5]+qm[6]+qm[7];
    wire [3:0] n0 = 4'd8 - n1;
    wire signed [5:0] diff = $signed({2'b0, n1}) - $signed({2'b0, n0});   // N1-N0
    reg  signed [5:0] cnt = 0;                                            // running disparity
    // ...
    always @(posedge clk) begin
        if (de) begin
            if (cnt == 0 || n1 == n0) begin
                q[9]   <= ~qm[8];
                q[8]   <= qm[8];
                q[7:0] <= qm[8] ? qm[7:0] : ~qm[7:0];
                cnt    <= qm[8] ? (cnt + diff) : (cnt - diff);
            end else if ((cnt > 0 && n1 > n0) || (cnt < 0 && n0 > n1)) begin
                q[9]   <= 1'b1;            // invert
                q[8]   <= qm[8];
                q[7:0] <= ~qm[7:0];
                cnt    <= cnt + two_q8 - diff;
            end else begin
                q[9]   <= 1'b0;            // do not invert
                q[8]   <= qm[8];
                q[7:0] <= qm[7:0];
                cnt    <= cnt - two_nq8 + diff;
            end
        end else begin
            // blanking interval: fixed control symbols
```

`q[9]` is the invert bit, `q[8]` carries `qm[8]` onward. Depending on the sign of
`cnt` (too many ones or too many zeros sent), the symbol is inverted and `cnt`
updated – over many pixels the line thereby stays in balance.

**The blanking interval** (`de == 0`) sends no color, but one of four fixed
**control symbols**, encoded from the two control bits `c0`/`c1`:

```verilog
        end else begin
            cnt <= 0;
            case ({c1, c0})
                2'b00: q <= 10'b1101010100;
                2'b01: q <= 10'b0010101011;
                2'b10: q <= 10'b0101010100;
                default: q <= 10'b1010101011;
            endcase
        end
```

These four patterns are fixed in the DVI standard. They deliberately have *many*
transitions (the opposite of the data symbols) – this is how the monitor recognizes
that blanking is currently in progress, and finds its clock again. The running
disparity `cnt` is reset to 0 here because every active picture starts "neutral"
again.

## K14.6 Three RGB channels + clock, serially to the outside

In `miner_hdmi.v` there are **three** encoders – one each for blue, green, red. Only
the blue channel additionally carries the sync signals (this is DVI convention: the
control bits travel on the blue channel):

```verilog
    wire [9:0] t_b, t_g, t_r;
    tmds_encoder enc_b (.clk(pixel_clk), .d(blue),  .c0(hs_t), .c1(vs_t), .de(de_t), .q(t_b));
    tmds_encoder enc_g (.clk(pixel_clk), .d(green), .c0(1'b0), .c1(1'b0), .de(de_t), .q(t_g));
    tmds_encoder enc_r (.clk(pixel_clk), .d(red),   .c0(1'b0), .c1(1'b0), .de(de_t), .q(t_r));
```

`enc_b` receives `c0=hs_t` (HSYNC) and `c1=vs_t` (VSYNC); for green and red the
control bits are constant 0. Each `t_b/t_g/t_r` is a 10-bit symbol *per pixel
clock*.

Now these 10 bits must go **serially** over one line. This is done by the Gowin
serializer `OSER10`, wrapped here as `oser10x`:

```verilog
module oser10x (
    input  wire pclk, input  wire fclk,
    input  wire [9:0] d, output wire q
);
    OSER10 #(.GSREN("false"), .LSREN("true")) u (
        .Q(q), .D0(d[0]), .D1(d[1]), /* ... */ .D9(d[9]),
        .PCLK(pclk), .FCLK(fclk), .RESET(1'b0)
    );
endmodule
```

`OSER10` shifts out 10 bits per pixel clock, **D0 first**. It is clocked with `fclk`
(= `serial_clk`, 126 MHz) in **DDR mode** (double data rate): at five times the
clock and two bits per clock edge, 10 bits are processed in exactly one pixel
clock. *That* is the reason why the PLL "only" has to produce 5× instead of 10× –
the doubling is done by the double edge.

The four serializers – three data plus one **clock channel** – and the differential
output drivers:

```verilog
    wire s_clk, s_b, s_g, s_r;
    wire [9:0] t_c = 10'b0000011111;            // fixed clock "pixel": 5 zeros, 5 ones
    oser10x s0 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_c), .q(s_clk));
    oser10x s1 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_b), .q(s_b));
    oser10x s2 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_g), .q(s_g));
    oser10x s3 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_r), .q(s_r));

    TLVDS_OBUF ob_c (.I(s_clk), .O(tmds_clk_p), .OB(tmds_clk_n));
    TLVDS_OBUF ob_b (.I(s_b),   .O(tmds_d0_p),  .OB(tmds_d0_n));
    TLVDS_OBUF ob_g (.I(s_g),   .O(tmds_d1_p),  .OB(tmds_d1_n));
    TLVDS_OBUF ob_r (.I(s_r),   .O(tmds_d2_p),  .OB(tmds_d2_n));
```

The **clock channel** sends no encoded symbol, but the fixed pattern
`10'b0000011111` – five zeros, five ones. Output serially, this yields exactly one
square wave at pixel-clock frequency: the monitor gets its reference clock
delivered directly. The `TLVDS_OBUF` are the FPGA's **differential output drivers**:
each `…_p`/`…_n` pair is one TMDS line. The port names `tmds_d0/d1/d2` follow the
HDMI pinout (d0=blue, d1=green, d2=red).

```mermaid
flowchart LR
    subgraph pix["Pixel clock domain (25.2 MHz)"]
        TG["text_gen<br/>red/green/blue (8 bit)"]
        EB["tmds_encoder enc_b<br/>+ hs_t/vs_t"]
        EG["tmds_encoder enc_g"]
        ER["tmds_encoder enc_r"]
        TG -->|blue| EB
        TG -->|green| EG
        TG -->|red| ER
    end
    subgraph ser["Serial clock domain (126 MHz, DDR)"]
        S1["oser10x s1"]
        S2["oser10x s2"]
        S3["oser10x s3"]
        S0["oser10x s0<br/>t_c = 0000011111"]
    end
    EB -->|t_b 10b| S1 --> OB["TLVDS_OBUF ob_b"] --> D0(["tmds_d0_p/n  (blue)"])
    EG -->|t_g 10b| S2 --> OG["TLVDS_OBUF ob_g"] --> D1(["tmds_d1_p/n  (green)"])
    ER -->|t_r 10b| S3 --> OR["TLVDS_OBUF ob_r"] --> D2(["tmds_d2_p/n  (red)"])
    S0 --> OC["TLVDS_OBUF ob_c"] --> DC(["tmds_clk_p/n  (clock)"])
```

This is how the HDMI connector sees the four differential pairs:

```
   FPGA                          HDMI-Buchse / DVI-D
   ----                          -------------------
   tmds_d2_p / tmds_d2_n  ===>   TMDS Kanal 2 : ROT     (+ nichts extra)
   tmds_d1_p / tmds_d1_n  ===>   TMDS Kanal 1 : GRÜN
   tmds_d0_p / tmds_d0_n  ===>   TMDS Kanal 0 : BLAU    (+ HSYNC/VSYNC)
   tmds_clk_p / tmds_clk_n ==>   TMDS CLOCK   : Pixeltakt
```

## K14.7 From characters to pixels: `text_gen` and the hex display

Where do the 8-bit color values `red/green/blue` that the encoder receives come
from? From `text_gen.v`. This core turns a **character RAM** (80×60 characters), a
**font ROM** (8×8-pixel glyphs) and a **color RAM** into a picture. In
`miner_hdmi.v` it is instantiated like this:

```verilog
    wire [7:0] red, green, blue;
    wire de_t, hs_t, vs_t;
    text_gen u_txt (
        .pclk(pixel_clk), .hc(hc), .vc(vc), .de(de), .hs(hsync), .vs(vsync),
        .wclk(clk27), .we(we_r), .waddr(waddr_r), .wdata(wdata_r),
        .cwe(1'b0), .cwaddr(13'd0), .cwdata(8'd0),
        .red(red), .green(green), .blue(blue), .de_o(de_t), .hs_o(hs_t), .vs_o(vs_t)
    );
```

On the left the timing signals (`hc/vc/de/hsync/vsync`) come in, on the right color
and *delayed* timing (`de_t/hs_t/vs_t`) fall out – delayed, because `text_gen` has a
two-stage pipeline internally and the timing has to "run along". At the core of
`text_gen`, character and pixel are derived from column/row:

```verilog
    wire [6:0] col  = hc[9:3];   // which of the 80 columns (8 pixels wide)
    wire [2:0] cpix = hc[2:0];   // which pixel column within the character
    wire [6:0] row  = vc[9:3];   // which of the 60 rows
    wire [2:0] rpix = vc[2:0];   // which pixel row within the character
    wire [12:0] caddr = row*COLS + col;
    // ...
    cc   <= charram[caddr];              // character code at this cell
    frow <= fontrom[{cc, rpix1}];        // the 8 pixels of this font row
    // ...
    wire       px  = frow[7 - cpix2];    // is this pixel set?
    wire [3:0] idx = px ? colb1[3:0] : colb1[7:4];  // foreground or background color
```

Through `hc[9:3]`/`hc[2:0]` the pixel column is split into **character column**
(÷8) and **pixel column within the character** (mod 8). The character code `cc`,
together with the pixel row, addresses the font ROM; the delivered byte `frow` is
an 8-pixel row of the glyph. The single pixel bit `px` selects between foreground
and background color from a 16-color palette – and that becomes `red/green/blue`.

**The text itself** is generated in `miner_hdmi.v`. A small function converts a
4-bit nibble into its ASCII hex character:

```verilog
    function [7:0] hexd(input [3:0] n);
        hexd = (n < 4'd10) ? (8'h30 + {4'd0,n}) : (8'h41 + {4'd0,(n - 4'd10)});
    endfunction
```

`hexd` returns for 0…9 the code `'0'…'9'` (0x30+n) and for 10…15 `'A'…'F'`
(0x41+n−10) – this is how numbers become readable on the screen. The labels are
present as fixed strings:

```verilog
    localparam [8*34-1:0] T1       = "NANOSIPEED BITCOIN MINER  SHA-256d";
    localparam [8*35-1:0] T2       = "HEADER: BITCOIN BLOCK 125552 (DEMO)";
    localparam [8*10-1:0] S_NONCE  = "NONCE   0x";
    localparam [8*10-1:0] S_HASHES = "HASHES  0x";
    localparam [8*11-1:0] S_BEST   = "BEST ZEROS ";
    // ...
    localparam [8*21-1:0] S_TREF   = "*** TREFFER! NONCE 0x";
```

A small **writer** (a mini state machine of its own with `pc` and `ci`) writes these
texts and the miner values character by character into the character RAM. For each
"line" of the writer, a `case` table defines base address, length and the current
character, e.g. the nonce as 8 hex digits:

```verilog
        5'd2:  begin cur_base=R7;        cur_len=6'd10; cur_char=S_NONCE[8*(10-1-ci)+:8]; end
        5'd3:  begin cur_base=R7+13'd10; cur_len=6'd8;  cur_char=hexd(m_nonce[4*(8-1-ci)+:4]); end
```

Line `5'd2` writes the fixed label "NONCE 0x", line `5'd3` right behind it the 8 hex
digits of `m_nonce` – the nonce currently being checked by the miner. Analogously
follow `m_count` (number of hashes), `m_best_zeros`/`m_best_nonce` (best result),
`m_hash` (most recently computed hash) and – if `m_found` is set – the "TREFFER!"
(hit!) line. The actual write access runs on `clk27`:

```verilog
    always @(posedge clk27) begin
        we_r    <= 1'b1;
        waddr_r <= cur_base + {7'd0, ci};
        wdata_r <= cur_char;
        if (ci == cur_len - 6'd1) begin
            ci <= 6'd0;
            pc <= (pc == LAST) ? 5'd0 : pc + 5'd1;
        end else ci <= ci + 6'd1;
    end
```

The writer runs endlessly in a circle and thereby keeps the display continuously up
to date. Important: it is clocked with `clk27` (the miner domain), the video side
with `pixel_clk` – the character RAM in `text_gen` therefore has **two separate
ports** (`wclk` write port, `pclk` read port).

## K14.8 Project relevance: the hash on the screen

`miner_hdmi.v` is the **display shell** around the double-SHA-256 miner from
[K13](K13-code-bitcoin-miner.md). The miner is instantiated at the top of the same
module:

```verilog
    sha256d_miner #(.DIFFBITS(24)) u_miner (
        .clk(clk27), .rst(rst_m), .block1(B1), .const96(C96), .start_nonce(32'd0),
        .nonce(m_nonce), .hash_out(m_hash), .hash_valid(),
        .best_zeros(m_best_zeros), .best_nonce(m_best_nonce),
        .found(m_found), .found_nonce(m_found_nonce), .hash_count(m_count)
    );
```

Its output signals `m_nonce`, `m_hash`, `m_count`, `m_best_zeros`, `m_found` are
exactly the values that the writer from K14.7 writes to the text screen. On real
hardware, the bitstream is flashed via the HDMI-capable build (pins from
`miner_hdmi.cst`), and the monitor shows live how the miner tries out nonces – the
hash rate rises, the "best" result improves, and on a hit the "TREFFER!" line
appears. In addition, six LEDs mirror the state:

```verilog
    assign led = ~{pll_lock, m_found, m_count[25:22]};
```

So you can already see from the LEDs whether the PLL has locked, whether there is a
hit and – by four running counter bits – that computation is happening at all. How
HDMI, keyboard and SD together would make a "full computer" is put into context by
[E3](E3-grafik-tastatur-sd.md).

## K14.9 ⚠️ Honestly: timing is the hard part

The Verilog text looks manageable – but the **physical** side is demanding, and
this is where replicas most often fail:

- **Serial rate.** Per pixel, 10 bits go over the line, i.e. **10 times the pixel
  clock**: 25.2 MHz × 10 = 252 Mbit/s **per channel**. The serializer manages this
  only because `serial_clk` = 5 × `pixel_clk` runs with DDR (double edge). If the
  PLL ratio is not exact, either the frame rate is off or the serializer cannot keep
  up.
- **Clock phases.** Data and clock channels must match each other; the phases of the
  PLL/`CLKDIV` are no coincidence but tuned (hence the many PLL parameters in K14.3).
- **Two clock domains.** Writer (`clk27`) and video (`pixel_clk`) share the
  character RAM – without the separate ports there would be metastability.
- **Monitor tolerance.** 640×480@60 is the most good-natured mode there is; almost
  every monitor accepts it. Higher resolutions would need higher clocks and quickly
  hit the limits of the small FPGA and its LVDS drivers.

In short: the logic is textbook, the timing is engineering craft.

## K14.10 Summary

- A picture arises from **two counters** (`hc`, `vc`) and three derived signals
  (`de`, `hsync`, `vsync`) – the visible area plus blanking interval with front
  porch, sync and back porch.
- **TMDS** encodes 8 data bits into 10 transmission bits (`tmds_encoder`): stage 1
  minimizes transitions (XOR/XNOR), stage 2 balances the DC component via a running
  disparity; in the blanking interval fixed control symbols are sent.
- Three data channels (blue/green/red, sync on blue) plus one clock channel go out
  via `oser10x` (Gowin `OSER10`, DDR) and `TLVDS_OBUF` as **differential TMDS
  pairs**.
- `text_gen` makes pixels from character RAM + font ROM; `miner_hdmi.v` fills the
  character RAM with the miner's live statistics (`hexd`, labels, writer FSM).
- The **timing** (serial rate = 10× pixel clock) is the demanding part.

---

*Cross-references: the displayed miner in [K13 – Bitcoin Miner](K13-code-bitcoin-miner.md),
the classification of graphics/keyboard/SD in [E3](E3-grafik-tastatur-sd.md). Back to the
[table of contents](00-index.md).*
