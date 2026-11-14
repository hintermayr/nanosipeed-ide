// zx81 – ZX81-Rechner-Gerüst für das Tang Nano 20K (NanoSipeed IDE)
// =============================================================================
// GERÜST / INTEGRATION – noch kein lauffähiger Rechner:
//   * CPU: bindet einen EXTERNEN Open-Source-Z80-Core ein (Standard: `tv80s`
//     aus dem tv80-Projekt, BSD-Lizenz). Diese Core-Dateien musst du selbst
//     hinzufügen (siehe RETRO.md).
//   * ROM: das ZX81-ROM ist urheberrechtlich geschützt und NICHT enthalten.
//     Lege deinen eigenen 8-KiB-Dump als `zx81rom.hex` (ein Byte je Zeile, hex)
//     neben dieses Modul.
//   * Video: hier nur ein einfacher Sync-Generator als Platzhalter. Die echte
//     ZX81-ULA (CPU-getriebene Bilderzeugung, NMI/HSYNC) ist noch zu ergänzen;
//     ebenso ein HDMI-/VGA-Encoder für den Tang-Nano-20K-Ausgang.
//   * Tastatur: 8x5-Matrix, hier vereinfacht über die beiden Board-Taster.
// Speicheraufteilung: ROM 0x0000–0x3FFF (8K gespiegelt), RAM 0x4000–0x7FFF (16K).
`default_nettype none

module zx81 (
    input  wire       clk27,
    input  wire [1:0] btn,        // vereinfachte Tastatur
    output wire [5:0] led,        // Status/Debug
    output reg        video,      // Bildpunkt (1 bit, monochrom)
    output reg        hsync,
    output reg        vsync
);
    // ---- Reset (256 Takte) ----
    reg [7:0] rstcnt = 0;
    wire resetn = rstcnt[7];
    always @(posedge clk27) if (!resetn) rstcnt <= rstcnt + 8'd1;

    // ---- Z80-Takt (~3,25 MHz aus 27 MHz) ----
    reg [2:0] cdiv = 0;
    always @(posedge clk27) cdiv <= cdiv + 3'd1;
    wire cpu_clk = cdiv[2];

    // ---- Z80-Bus ----
    wire [15:0] A;
    wire [7:0]  Do;
    reg  [7:0]  Di;
    wire mreq_n, iorq_n, rd_n, wr_n, m1_n;

    // Externer Z80-Core (tv80s): diese Instanz erwartet die tv80-Dateien.
    tv80s cpu (
        .reset_n (resetn), .clk (cpu_clk), .wait_n (1'b1),
        .int_n (1'b1), .nmi_n (1'b1), .busrq_n (1'b1),
        .m1_n (m1_n), .mreq_n (mreq_n), .iorq_n (iorq_n),
        .rd_n (rd_n), .wr_n (wr_n), .rfsh_n (), .halt_n (), .busak_n (),
        .A (A), .di (Di), .do (Do)
    );

    // ---- ROM 8 KiB (vom Nutzer als zx81rom.hex) ----
    reg [7:0] rom [0:8191];
    initial $readmemh("zx81rom.hex", rom);

    // ---- RAM 16 KiB ----
    reg [7:0] ram [0:16383];

    wire is_rom = (A[15:14] == 2'b00);          // 0x0000–0x3FFF
    wire is_ram = (A[15:14] == 2'b01);          // 0x4000–0x7FFF

    // Tastatur (vereinfacht): aktive Zeilen -> gedrückte Tasten als 0
    wire [1:0] key = ~btn;
    wire [7:0] kbd = {3'b000, ~key[1], 3'b000, ~key[0]};  // Platzhalter-Belegung

    // Lesebus
    always @(*) begin
        Di = 8'hFF;
        if (!mreq_n && !rd_n) begin
            if      (is_rom) Di = rom[A[12:0]];
            else if (is_ram) Di = ram[A[13:0]];
        end else if (!iorq_n && !rd_n) begin
            Di = kbd;                             // IN-Port (Tastatur)
        end
    end

    // RAM-Schreibzugriff
    always @(posedge cpu_clk)
        if (!mreq_n && !wr_n && is_ram) ram[A[13:0]] <= Do;

    // ---- Video-Grundgerüst (Platzhalter-Sync, noch keine echte ULA) ----
    // ~320x240-ähnliches Timing nur zur Veranschaulichung.
    reg [9:0] hcnt = 0, vcnt = 0;
    always @(posedge clk27) begin
        if (hcnt == 10'd423) begin
            hcnt <= 0;
            vcnt <= (vcnt == 10'd312) ? 10'd0 : vcnt + 10'd1;
        end else hcnt <= hcnt + 10'd1;
        hsync <= (hcnt < 10'd32);
        vsync <= (vcnt < 10'd3);
        video <= 1'b0;                            // TODO: echte Bilderzeugung
    end

    // ---- Status-LEDs: laufende Adresse grob sichtbar ----
    assign led = ~A[13:8];
endmodule
