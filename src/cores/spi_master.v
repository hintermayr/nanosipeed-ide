// spi_master – 8-Bit-SPI-Master (Mode 0) für die NanoSipeed IDE
// CPOL=0, CPHA=0: SCK ruht auf 0, MOSI wechselt mit fallender SCK-Flanke,
// MISO wird mit steigender SCK-Flanke übernommen. MSB zuerst.
// 'start' (1 Takt) überträgt ein Byte, wenn !busy. SCK-Periode = 2*DIV Takte.
`default_nettype none

module spi_master #(parameter DIV = 8) (
    input  wire       clk,
    input  wire       start,
    input  wire [7:0] tx,
    output reg  [7:0] rx,            // zuletzt empfangenes Byte
    output reg        busy,
    output reg        sck,
    output reg        mosi,
    input  wire       miso
);
    reg [15:0] dc = 0;              // halbe SCK-Periode
    reg [3:0]  bits = 0;           // verbleibende Bits
    reg [7:0]  shreg = 0;
    reg        run = 1'b0;

    initial begin rx = 8'h0; busy = 1'b0; sck = 1'b0; mosi = 1'b0; end

    always @(posedge clk) begin
        if (!run) begin
            sck <= 1'b0;
            if (start) begin
                shreg <= tx; mosi <= tx[7];
                bits <= 4'd8; dc <= DIV - 1; sck <= 1'b0;
                run <= 1'b1; busy <= 1'b1;
            end
        end else if (dc != 0) begin
            dc <= dc - 16'd1;
        end else begin
            dc <= DIV - 1;
            if (!sck) begin
                sck <= 1'b1;                       // steigende Flanke: MISO abtasten
                shreg <= {shreg[6:0], miso};
            end else begin
                sck <= 1'b0;                       // fallende Flanke: nächstes Bit ausgeben
                if (bits == 4'd1) begin
                    run <= 1'b0; busy <= 1'b0; mosi <= 1'b0;
                    rx <= shreg;                   // komplettes Byte (MISO eingeschoben)
                end else begin
                    bits <= bits - 4'd1;
                    mosi <= shreg[7];
                end
            end
        end
    end
endmodule
