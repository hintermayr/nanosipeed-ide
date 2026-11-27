`timescale 1ns/1ps
`default_nettype none
// tb_board.v – Sim des board-fertigen SoC (soc_core_board) im echten Fabric:
// prüft den UART-Banner und das RX-Echo (CPU liest ein gesendetes Byte und
// sendet es eingerahmt zurück). UART_DIV klein für schnelle Simulation.
module tb_board;
    localparam DIV = 8;
    reg clk=0; always #5 clk=~clk;

    wire tx, led_unused;
    wire [5:0] led;
    reg  rx = 1'b1;

    soc_core_board #(.UART_DIV(DIV), .BRAM_WORDS(4096)) dut (
        .clk27(clk), .uart_tx_pin(tx), .uart_rx_pin(rx), .led(led));

    // Monitor auf dem TX-Pin
    wire [7:0] mon_byte; wire mon_ready;
    uart_rx #(.DIVISOR(DIV)) mon (.clk(clk), .rx(tx), .data(mon_byte), .ready(mon_ready));
    integer seen=0;
    always @(posedge clk) if (mon_ready) begin
        $write("%c", mon_byte);
        if (mon_byte==8'h5D) begin // ']' = Echo fertig
            $display("\n[Echo empfangen -> RX-Pfad ok]"); $finish;
        end
    end

    // Ein Byte 'A' (0x41) nach dem Banner in den RX-Pin schieben (8N1, DIV Takte/Bit)
    task send_byte(input [7:0] b); integer i; begin
        rx = 1'b0; repeat(DIV) @(posedge clk);              // Startbit
        for (i=0;i<8;i=i+1) begin rx=b[i]; repeat(DIV) @(posedge clk); end
        rx = 1'b1; repeat(DIV) @(posedge clk);              // Stoppbit
    end endtask

    initial begin
        rx = 1'b1;
        repeat(60000) @(posedge clk);   // Banner abwarten
        send_byte(8'h41);               // 'A'
        repeat(40000) @(posedge clk);
        $display("\nTIMEOUT"); $finish;
    end
endmodule
