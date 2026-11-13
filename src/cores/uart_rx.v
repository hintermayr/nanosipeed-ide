// uart_rx – einfacher UART-Empfänger (8N1) für die NanoSipeed IDE
// Ruhepegel high. Startbit = fallende Flanke, Abtastung jeweils in der Bitmitte,
// 8 Datenbits LSB-first, ein Stoppbit. 'ready' pulst 1 Takt, wenn ein Byte da ist.
`default_nettype none

module uart_rx #(parameter DIVISOR = 234) (
    input  wire       clk,
    input  wire       rx,
    output reg  [7:0] data,
    output reg        ready
);
    localparam IDLE = 2'd0, START = 2'd1, DATA = 2'd2, STOP = 2'd3;
    reg [1:0]  st = IDLE;
    reg [31:0] cnt = 0;
    reg [2:0]  bi = 0;
    reg        rx1 = 1'b1, rx2 = 1'b1;   // Synchronisierer

    initial begin data = 8'h0; ready = 1'b0; end

    always @(posedge clk) begin
        rx1 <= rx; rx2 <= rx1;            // zwei Flipflops gegen Metastabilität
        ready <= 1'b0;
        case (st)
        IDLE:
            if (rx2 == 1'b0) begin st <= START; cnt <= 0; end   // Startbit erkannt
        START:
            if (cnt == (DIVISOR / 2) - 1) begin                  // Mitte des Startbits
                cnt <= 0;
                if (rx2 == 1'b0) begin st <= DATA; bi <= 0; end  // gültiger Start
                else st <= IDLE;                                 // Störimpuls
            end else cnt <= cnt + 1;
        DATA:
            if (cnt == DIVISOR - 1) begin
                cnt <= 0;
                data <= {rx2, data[7:1]};                        // LSB-first einschieben
                if (bi == 3'd7) st <= STOP; else bi <= bi + 3'd1;
            end else cnt <= cnt + 1;
        STOP:
            if (cnt == DIVISOR - 1) begin
                cnt <= 0; st <= IDLE;
                if (rx2 == 1'b1) ready <= 1'b1;                  // Stoppbit ok -> Byte gültig
            end else cnt <= cnt + 1;
        endcase
    end
endmodule
