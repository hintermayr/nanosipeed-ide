// spi_master.v – generischer SPI-Master (Mode 0, MSB zuerst) fuer die NanoSipeed IDE.
// Ein Byte pro Transfer: start pulst -> 8 Bit raus (MOSI) / 8 Bit rein (MISO), busy
// faellt am Ende. SCK-Halbperiode = DIV Takte. CS wird AUSSERHALB gesteuert (die
// Software baut die Rahmen, z.B. fuer den WIZnet W5500). Original-Implementierung.
`default_nettype none

module spi_master #(parameter DIV = 4) (
    input  wire       clk,
    input  wire       resetn,
    input  wire       start,      // 1 Takt: Byte 'tx' senden (wenn !busy)
    input  wire [7:0] tx,
    output reg  [7:0] rx,         // empfangenes Byte (gueltig wenn busy faellt)
    output reg        busy,
    output reg        sck,
    output reg        mosi,
    input  wire       miso
);
    reg [7:0]  txsh, rxsh;
    reg [4:0]  half;              // 0..15 Halbbit-Schritte (= 8 Bit)
    reg [15:0] cnt;
    initial begin busy=0; sck=0; mosi=0; rx=0; end

    always @(posedge clk) begin
        if (!resetn) begin busy<=0; sck<=0; half<=0; cnt<=0; mosi<=0; end
        else if (start && !busy) begin
            txsh <= tx; mosi <= tx[7]; rxsh <= 8'd0;
            busy <= 1'b1; sck <= 1'b0; half <= 5'd0; cnt <= 16'd0;
        end else if (busy) begin
            if (cnt != DIV-1) cnt <= cnt + 16'd1;
            else begin
                cnt <= 16'd0;
                if (half[0] == 1'b0) begin
                    sck  <= 1'b1;                       // steigende Flanke: MISO abtasten
                    rxsh <= {rxsh[6:0], miso};
                end else begin
                    sck  <= 1'b0;                       // fallende Flanke: naechstes MOSI-Bit
                    txsh <= {txsh[6:0], 1'b0};
                    mosi <= txsh[6];
                end
                if (half == 5'd15) begin busy <= 1'b0; sck <= 1'b0; rx <= rxsh; end
                half <= half + 5'd1;
            end
        end
    end
endmodule
