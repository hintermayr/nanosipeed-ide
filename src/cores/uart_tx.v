// uart_tx – einfacher UART-Sender (8N1). Eigenständige Datei für SoC-Designs,
// die kein pic16.v/soc.v mit eingebautem Sender verwenden.
`default_nettype none

module uart_tx #(parameter DIVISOR = 234) (
    input  wire       clk,
    input  wire       start,
    input  wire [7:0] data,
    output reg        tx,
    output wire       busy
);
    reg [31:0] clkcnt = 0;
    reg [3:0]  bitidx = 0;
    reg [9:0]  frame = 10'h3FF;
    reg        sending = 1'b0;
    assign busy = sending;
    initial tx = 1'b1;
    always @(posedge clk) begin
        if (!sending) begin
            tx <= 1'b1;
            if (start) begin frame <= {1'b1, data, 1'b0}; bitidx <= 0; clkcnt <= 0; sending <= 1'b1; end
        end else begin
            tx <= frame[bitidx];
            if (clkcnt == DIVISOR - 1) begin
                clkcnt <= 0;
                if (bitidx == 4'd9) sending <= 1'b0; else bitidx <= bitidx + 4'd1;
            end else clkcnt <= clkcnt + 1;
        end
    end
endmodule
