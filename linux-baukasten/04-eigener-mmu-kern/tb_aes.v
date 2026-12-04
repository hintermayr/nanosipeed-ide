`timescale 1ns/1ps
`default_nettype none
// tb_aes.v – Harness fuer soc_crypto_top mit AES-128-Kryptoeinheit.
// Liest UART ueber SIM_UART_TAP, endet beim Sentinel '$' oder per Timeout.
module tb_aes;
    reg clk = 0; always #5 clk = ~clk;
    reg resetn = 0;
    initial begin repeat (20) @(posedge clk); resetn = 1; end

    wire uart_txd;
    soc_crypto_top #(.UART_DIV(4)) dut (.clk(clk), .resetn(resetn), .uart_txd(uart_txd));

    always @(posedge clk)
        if (resetn && dut.access && dut.is_write && dut.is_utx && dut.mem_wdata[7:0]==8'h24) begin
            $display("\n[tb] Sentinel -> fertig."); $finish;
        end
    initial begin #6000000; $display("\n[tb] TIMEOUT."); $finish; end
endmodule
