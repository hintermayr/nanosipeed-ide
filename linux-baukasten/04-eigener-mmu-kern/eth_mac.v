// eth_mac.v – Memory-mapped SPI-Master fuer ein WIZnet W5500 Ethernet-Modul.
// Das W5500 erledigt den kompletten TCP/IP-Stack in Hardware und wird ueber SPI
// (Modus 0, MSB zuerst) angesprochen. Dieser Block gibt der CPU drei Register:
//   0x00 DATA : Schreiben startet eine 8-Bit-Uebertragung (wdata[7:0]);
//               Lesen liefert das zuletzt empfangene Byte.
//   0x04 CS   : Bit0 steuert die Chip-Select-Leitung (1 = CS aktiv/low).
//   0x08 STAT : Bit0 = busy (Uebertragung laeuft).
// Die CPU setzt also CS aktiv, schiebt die W5500-Frame-Bytes (2 Adressbytes +
// Kontrollbyte + Daten) einzeln durch und nimmt CS wieder zurueck. SPI-Halbbit =
// DIV Takte. Eigene Entwicklung (keine Fremd-IP).
`default_nettype none
module eth_mac #(parameter DIV = 4) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    // SPI-Leitungen zum W5500
    output reg         eth_sck,
    output reg         eth_mosi,
    input  wire        eth_miso,
    output reg         eth_cs
);
    wire [7:0] off = addr[7:0];

    // -------- SPI-Byte-Engine (Modus 0, MSB zuerst) --------
    reg  [7:0] shreg;
    reg  [3:0] bbit;
    reg [15:0] bdiv;
    reg        brun;
    reg        bstart;
    reg  [7:0] txbyte;
    reg  [7:0] rxb;
    reg        busy;

    always @(posedge clk) begin
        if (!resetn) begin
            eth_sck <= 1'b0; eth_mosi <= 1'b1; eth_cs <= 1'b1;
            brun <= 1'b0; busy <= 1'b0; bstart <= 1'b0;
        end else begin
            bstart <= 1'b0;
            // --- Registerzugriffe ---
            if (wen) begin
                case (off)
                8'h00: begin txbyte <= wdata[7:0]; bstart <= 1'b1; busy <= 1'b1; end
                8'h04: eth_cs <= ~wdata[0];          // Bit0=1 -> CS aktiv (low)
                default: ;
                endcase
            end
            // --- Byte-Engine ---
            if (bstart) begin
                shreg <= txbyte; eth_mosi <= txbyte[7];
                bbit <= 4'd8; bdiv <= DIV[15:0]-16'd1; eth_sck <= 1'b0; brun <= 1'b1;
            end else if (brun) begin
                if (bdiv != 16'd0) bdiv <= bdiv - 16'd1;
                else begin
                    bdiv <= DIV[15:0]-16'd1;
                    if (!eth_sck) begin
                        eth_sck <= 1'b1; shreg <= {shreg[6:0], eth_miso};  // steigende Flanke: abtasten
                    end else begin
                        eth_sck <= 1'b0;
                        if (bbit == 4'd1) begin
                            brun <= 1'b0; rxb <= shreg; eth_mosi <= 1'b1; busy <= 1'b0;
                        end else begin
                            bbit <= bbit - 4'd1; eth_mosi <= shreg[7];
                        end
                    end
                end
            end
        end
    end

    always @(*) begin
        rdata = 32'd0;
        if (ren) begin
            case (off)
            8'h00: rdata = {24'd0, rxb};
            8'h08: rdata = {31'd0, busy};
            default: rdata = 32'd0;
            endcase
        end
    end
endmodule
