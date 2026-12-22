// can_mac.v – memory-mapped CAN-2.0A-Controller für den eigenen RISC-V-SoC.
// Kapselt can_tx.v + can_rx.v (aus src/cores) hinter einem einfachen Registersatz.
// Für einen echten Bus an einen CAN-Transceiver (can_tx_o -> TXD, can_rx_i <- RXD);
// in der Simulation werden mehrere Knoten per wired-AND zum Bus verbunden.
//
// Registerkarte (Basis z. B. 0x0200_2000, off = addr[7:0]):
//   0x00 W  TX_ID      [10:0] CAN-ID (Standard, 11 Bit)
//   0x04 W  TX_DLC     [3:0]  Datenlänge 0..8
//   0x08 W  TX_DATA_LO Bytes 0..3  (Byte0 = [7:0])
//   0x0C W  TX_DATA_HI Bytes 4..7
//   0x10 W  TX_START   Schreiben startet das Senden (wenn !busy)
//   0x10 R  TX_STAT    Bit0 = tx_busy
//   0x14 R  RX_STAT    Bit0 = rx_pending, Bit1 = crcok, Bit2 = rx_busy
//   0x18 R  RX_ID      [10:0]
//   0x1C R  RX_DLC     [3:0]
//   0x20 R  RX_DATA_LO Bytes 0..3
//   0x24 R  RX_DATA_HI Bytes 4..7
//   0x28 W  RX_ACK     Schreiben quittiert/löscht rx_pending
`default_nettype none

module can_mac #(parameter DIV = 8) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    output wire        can_tx_o,     // -> Transceiver TXD (bzw. Sim-Bus)
    input  wire        can_rx_i      // <- Transceiver RXD (bzw. Sim-Bus)
);
    wire [7:0] off = addr[7:0];

    // ---- Sender ----
    reg  [10:0] tx_id;
    reg  [3:0]  tx_dlc;
    reg  [63:0] tx_data;
    reg         tx_start;
    wire        tx_busy, tx_done, tx_can, tx_bitstb;
    can_tx #(.DIV(DIV)) u_tx (
        .clk(clk), .rst(~resetn), .start(tx_start), .id(tx_id), .dlc(tx_dlc),
        .data(tx_data), .can(tx_can), .busy(tx_busy), .done(tx_done), .bitstb(tx_bitstb));
    assign can_tx_o = tx_can;

    // ---- Empfänger ----
    wire [10:0] rx_id_w; wire [3:0] rx_dlc_w; wire [63:0] rx_data_w;
    wire        rx_valid, rx_crcok, rx_busy;
    can_rx #(.DIV(DIV)) u_rx (
        .clk(clk), .rst(~resetn), .canrx(can_rx_i),
        .rid(rx_id_w), .rdlc(rx_dlc_w), .rdata(rx_data_w),
        .valid(rx_valid), .crcok(rx_crcok), .busy(rx_busy));

    reg [10:0] rx_id; reg [3:0] rx_dlc; reg [63:0] rx_data;
    reg        rx_pending, rx_crc;

    always @(posedge clk) begin
        tx_start <= 1'b0;
        if (!resetn) begin
            rx_pending <= 1'b0; tx_id <= 0; tx_dlc <= 0; tx_data <= 0;
        end else begin
            if (rx_valid) begin           // neuer Frame empfangen -> puffern
                rx_id <= rx_id_w; rx_dlc <= rx_dlc_w; rx_data <= rx_data_w;
                rx_crc <= rx_crcok; rx_pending <= 1'b1;
            end
            if (wen) case (off)
                8'h00: tx_id          <= wdata[10:0];
                8'h04: tx_dlc         <= wdata[3:0];
                8'h08: tx_data[31:0]  <= wdata;
                8'h0C: tx_data[63:32] <= wdata;
                8'h10: tx_start       <= 1'b1;        // senden
                8'h28: rx_pending     <= 1'b0;        // RX quittieren
                default: ;
            endcase
        end
    end

    always @* begin
        rdata = 32'd0;
        case (off)
            8'h10: rdata = {31'b0, tx_busy};
            8'h14: rdata = {29'b0, rx_busy, rx_crc, rx_pending};
            8'h18: rdata = {21'b0, rx_id};
            8'h1C: rdata = {28'b0, rx_dlc};
            8'h20: rdata = rx_data[31:0];
            8'h24: rdata = rx_data[63:32];
            default: rdata = 32'd0;
        endcase
    end
endmodule
