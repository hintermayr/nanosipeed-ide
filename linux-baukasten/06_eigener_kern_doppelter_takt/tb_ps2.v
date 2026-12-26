`timescale 1ns/1ps
`default_nettype none
module tb_ps2;
    reg clk=0; always #5 clk=~clk;
    reg resetn=0; initial begin repeat(20) @(posedge clk); resetn=1; end
    wire uart_txd, ps2c, ps2d;
    soc_ps2_top #(.UART_DIV(4)) dut (.clk(clk), .resetn(resetn), .uart_txd(uart_txd),
                                     .ps2_clk(ps2c), .ps2_data(ps2d));
    ps2_kbd_model #(.DIV(24), .GAPC(2500)) kbd (.clk(clk), .resetn(resetn), .ps2_clk(ps2c), .ps2_data(ps2d));
    always @(posedge clk)
        if (resetn && dut.access && dut.is_write && dut.is_utx && dut.mem_wdata[7:0]==8'h24) $finish;
    initial begin #6000000; $display("\n[tb] TIMEOUT."); $finish; end
endmodule
