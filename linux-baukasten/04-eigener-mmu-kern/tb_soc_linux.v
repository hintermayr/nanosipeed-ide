`timescale 1ns/1ps
`default_nettype none
// tb_soc_linux.v – Testbench für den integrierten SoC-Top (M9, Teil 1).
// Verbindet soc_linux_top mit dem SDRAM-Verhaltensmodell und einem UART-Monitor,
// der die Konsolenausgabe über den echten seriellen TX-Pin dekodiert (echter
// End-zu-End-Pfad CPU -> uart_tx -> Leitung -> Empfänger). Stoppt beim Sentinel '$'.
module tb_soc_linux;
    localparam DIV = 8;      // kleiner UART-Teiler für schnelle Simulation
    reg clk=0; always #5 clk=~clk;
    reg resetn=0;
    initial begin repeat(20) @(posedge clk); resetn=1; end

    wire uart_txd;
    wire sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n;
    wire [1:0] sd_ba, sd_dqm;
    wire [12:0] sd_a;
    wire [15:0] sd_dq;

    soc_linux_top #(.UART_DIV(DIV), .BRAM_WORDS(32768)) soc (
        .clk(clk), .resetn(resetn),
        .uart_txd(uart_txd), .uart_rxd(1'b1),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n),
        .sd_we_n(sd_we_n), .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm), .sd_dq(sd_dq));

    sdram_model #(.ROWBITS(4), .COLBITS(4), .BABITS(2), .CL(2)) model (
        .clk(clk), .cke(sd_cke), .cs_n(sd_cs_n), .ras_n(sd_ras_n), .cas_n(sd_cas_n),
        .we_n(sd_we_n), .ba(sd_ba), .a(sd_a), .dqm(sd_dqm), .dq(sd_dq));

    // UART-Monitor: dekodiert die Konsole über den TX-Pin.
    wire [7:0] mon_byte;
    wire       mon_ready;
    uart_rx #(.DIVISOR(DIV)) mon (.clk(clk), .rx(uart_txd), .data(mon_byte), .ready(mon_ready));

    always @(posedge clk) begin
        if (mon_ready) begin
            if (mon_byte == 8'h24) begin $display("\n[Sentinel empfangen]"); $finish; end
            else $write("%c", mon_byte);
        end
    end

    initial begin #80000000; $display("\nTIMEOUT"); $finish; end
endmodule
