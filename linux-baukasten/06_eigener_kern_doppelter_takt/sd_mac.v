// sd_mac.v – memory-mapped SD-Karten-Controller (SPI-Modus) für den eigenen SoC.
// Kapselt sd_spi.v (aus src/cores) hinter Registern: Karte initialisieren, einen
// 512-Byte-Block lesen/schreiben, und auf den Blockpuffer zugreifen. Darauf setzt
// ein FAT-Treiber (FatFs) auf -> die Karte wird mountbar.
//
// Registerkarte (Basis z. B. 0x0200_4000, off = addr[7:0]):
//   0x00 W  CTRL     Bit0=init, Bit1=read, Bit2=write  (startet die Aktion)
//   0x00 R  STAT     Bit0=busy, Bit1=ready(Karte init), Bit2=error
//   0x04 W  BLK      Blocknummer (LBA, 512-Byte-Blöcke)
//   0x08 W  BUFPTR   Pufferzeiger (0..511) setzen
//   0x0C R  BUFDATA  Byte aus dem Lesepuffer (Pufferzeiger++ danach)
//   0x0C W  BUFDATA  Byte in den Schreibpuffer (Pufferzeiger++ danach)
//   0x14 RW DIV      SPI-Halbbit-Teiler (Reset=DIV, Init-langsam; nach Init klein=schnell)
`default_nettype none

module sd_mac #(parameter DIV = 34) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    // SD-Pins (an die Karte / das Modell)
    output wire        sd_sck, sd_mosi, sd_cs,
    input  wire        sd_miso
);
    wire [7:0] off = addr[7:0];

    reg        init_s, read_s, write_s;
    reg [31:0] blk;
    reg [8:0]  bufptr;
    reg        host_we; reg [8:0] host_waddr; reg [7:0] host_wdata;
    wire [7:0] host_rdata;
    wire       busy, ready, error;
    wire [7:0] dbg_r1, dbg_rxb, dbg_a41;
    wire [5:0] dbg_st;

    // Laufzeit-Teiler: Reset = DIV (Init-tauglich, langsam). Nach der Karten-Init
    // schreibt die Firmware (0x14) einen kleineren Wert -> schneller Datentransfer.
    reg [15:0] div_reg;

    sd_spi #(.DIV(DIV), .DYN(1)) u_sd (
        .clk(clk), .rst(~resetn), .div_run(div_reg),
        .init_start(init_s), .read_start(read_s),
        .write_start(write_s), .blk(blk),
        .host_we(host_we), .host_waddr(host_waddr), .host_wdata(host_wdata),
        .host_raddr(bufptr), .host_rdata(host_rdata),
        .busy(busy), .ready(ready), .error(error),
        .sck(sd_sck), .mosi(sd_mosi), .miso(sd_miso), .cs(sd_cs),
        .dbg_r1(dbg_r1), .dbg_st(dbg_st), .dbg_rxb(dbg_rxb), .dbg_a41(dbg_a41));

    wire rd_bufdata = ren && (off==8'h0C);
    always @(posedge clk) begin
        init_s<=1'b0; read_s<=1'b0; write_s<=1'b0; host_we<=1'b0;
        if (!resetn) begin blk<=0; bufptr<=0; div_reg<=DIV[15:0]; end
        else begin
            if (wen) case (off)
                8'h00: begin init_s<=wdata[0]; read_s<=wdata[1]; write_s<=wdata[2];
                             if (wdata[1]||wdata[2]) bufptr<=9'd0; end   // vor Transfer Zeiger auf 0
                8'h04: blk    <= wdata;
                8'h08: bufptr <= wdata[8:0];
                8'h0C: begin host_we<=1'b1; host_waddr<=bufptr; host_wdata<=wdata[7:0];
                             bufptr<=bufptr+9'd1; end                    // Schreibpuffer + ++
                8'h14: div_reg <= (wdata[15:0] < 16'd1) ? 16'd1 : wdata[15:0]; // SPI-Teiler
                default: ;
            endcase
            if (rd_bufdata) bufptr <= bufptr + 9'd1;                     // Lesepuffer ++ nach Lesen
        end
    end

    always @* begin
        case (off)
            8'h00: rdata = {29'b0, error, ready, busy};
            8'h0C: rdata = {24'b0, host_rdata};
            // Debug: [31:24]=rxb, [23:16]=ACMD41-Zaehler(lo), [13:8]=sd_spi-State, [7:0]=R1
            8'h10: rdata = {dbg_rxb, dbg_a41, 2'b0, dbg_st, dbg_r1};
            8'h14: rdata = {16'b0, div_reg};
            default: rdata = 32'd0;
        endcase
    end
endmodule
