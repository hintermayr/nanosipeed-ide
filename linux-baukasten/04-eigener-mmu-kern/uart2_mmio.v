// uart2_mmio - zweite UART als MMIO-Peripherie fuer Serial-SSH am Board.
//
// Kapselt uart_tx + uart_rx + 256-Byte-RX-FIFO hinter demselben 3-Register-
// Interface wie die Konsolen-UART des SoC, aber an einer EIGENEN MMIO-Basis
// (im SoC: 0x0200_1xxx). So laeuft sshd_nano am Board ueber eine getrennte
// serielle Leitung, ohne die Konsolen-UART (Boot/Login) anzufassen.
//
// Register (Offset in der Region):
//   0x08  W  TX      : Byte in wdata[7:0] senden
//   0x0C  R  STAT    : bit0 = tx_busy, bit1 = rx_has (FIFO nicht leer)
//   0x14  R  RX      : naechstes empfangenes Byte (liest + entnimmt aus FIFO)
//
// wen/ren sind Ein-Takt-Pulse (vom SoC aus sc_access abgeleitet), rdata ist
// kombinatorisch gueltig im Zugriffstakt - exakt die Semantik, die der SoC-
// Lese-Mux erwartet. Die FIFO laeuft unabhaengig vom Bus weiter.
`default_nettype none

module uart2_mmio #(parameter DIVISOR = 234) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    output wire        uart_txd,
    input  wire        uart_rxd
);
    // Sender
    reg        tx_start; reg [7:0] tx_byte; wire tx_busy;
    uart_tx #(.DIVISOR(DIVISOR)) u_tx (
        .clk(clk), .start(tx_start), .data(tx_byte), .tx(uart_txd), .busy(tx_busy));

    // Empfaenger
    wire [7:0] rx_byte; wire rx_ready;
    uart_rx #(.DIVISOR(DIVISOR)) u_rx (
        .clk(clk), .rx(uart_rxd), .data(rx_byte), .ready(rx_ready));

    // 256 Byte tiefe RX-FIFO (wie Konsolen-UART: haelt einen ganzen Burst)
    reg [7:0] fifo [0:255];
    reg [7:0] wp = 8'd0, rp = 8'd0;
    reg [8:0] cnt = 9'd0;
    wire rx_has  = (cnt != 9'd0);
    wire rx_full = (cnt == 9'd256);

    wire do_pop = ren && (addr[7:0] == 8'h14) && rx_has;

    always @(posedge clk) begin
        tx_start <= 1'b0;
        if (!resetn) begin
            wp <= 8'd0; rp <= 8'd0; cnt <= 9'd0;
        end else begin
            if (rx_ready && !rx_full) begin fifo[wp] <= rx_byte; wp <= wp + 8'd1; end
            if (do_pop) rp <= rp + 8'd1;
            cnt <= cnt + ((rx_ready && !rx_full) ? 9'd1 : 9'd0) - (do_pop ? 9'd1 : 9'd0);
            if (wen && (addr[7:0] == 8'h08)) begin tx_byte <= wdata[7:0]; tx_start <= 1'b1; end
        end
    end

    // Kombinatorischer Lesewert (gueltig im Zugriffstakt)
    always @(*) begin
        case (addr[7:0])
            8'h0C:   rdata = {30'b0, rx_has, tx_busy};
            8'h14:   rdata = {24'b0, fifo[rp]};
            default: rdata = 32'd0;
        endcase
    end
endmodule
`default_nettype wire
