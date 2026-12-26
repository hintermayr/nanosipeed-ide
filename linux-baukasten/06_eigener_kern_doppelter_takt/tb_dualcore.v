`timescale 1ns/1ps
`default_nettype none
// tb_dualcore.v – Harness fuer soc_dualcore_top (Variante 2, Dual-Core-SMP).
// UART-Bytes werden ueber den SIM_UART_TAP direkt mitgelesen. Endet beim
// Sentinel '$' (0x24) oder nach einer Sicherheits-Zeitschranke (Wedge-Erkennung).
module tb_dualcore;
    reg clk = 0; always #5 clk = ~clk;        // 100 MHz
    reg resetn = 0;
    initial begin repeat (20) @(posedge clk); resetn = 1; end

    wire uart_txd;
    soc_dualcore_top #(.UART_DIV(4)) dut (
        .clk(clk), .resetn(resetn), .uart_txd(uart_txd));

    // Sentinel '$' -> sauberer Abschluss
    always @(posedge clk)
        if (resetn && dut.access && dut.is_write && dut.is_utx && dut.port_wd[7:0]==8'h24) begin
            $display("\n[tb] Sentinel empfangen -> fertig.");
            $finish;
        end

    // Sicherheits-Timeout (Wedge): falls nie ein '$' kommt
    initial begin
        #8000000;                             // 8 ms @100MHz = 800k Takte
        $display("\n[tb] TIMEOUT – kein Sentinel (moeglicher Wedge).");
        $finish;
    end
endmodule
