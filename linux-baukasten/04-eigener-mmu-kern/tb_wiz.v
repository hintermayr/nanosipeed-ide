`timescale 1ns/1ps
`default_nettype none
// tb_wiz.v – Harness: soc_wiz_top + W5500-Verhaltensmodell am SPI.
module tb_wiz;
    reg clk = 0; always #5 clk = ~clk;
    reg resetn = 0;
    initial begin repeat (20) @(posedge clk); resetn = 1; end

    wire uart_txd, sck, mosi, cs_n, miso;
    soc_wiz_top #(.UART_DIV(4), .SPI_DIV(4)) dut (
        .clk(clk), .resetn(resetn), .uart_txd(uart_txd),
        .wiz_sck(sck), .wiz_mosi(mosi), .wiz_cs_n(cs_n), .wiz_miso(miso));

    w5500_model w5500 (.clk(clk), .cs_n(cs_n), .sck(sck), .mosi(mosi), .miso(miso));

    always @(posedge clk)
        if (resetn && dut.access && dut.is_write && dut.is_utx && dut.mem_wdata[7:0]==8'h24) begin
            $display("\n[tb] Sentinel -> fertig."); $finish;
        end
    initial begin #4000000; $display("\n[tb] TIMEOUT."); $finish; end
endmodule
