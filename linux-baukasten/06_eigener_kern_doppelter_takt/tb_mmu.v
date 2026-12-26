`timescale 1ns/1ps
`default_nettype none
// tb_mmu.v – fährt test_mmu auf dem RV32IMA+Zicsr+Priv+Sv32-Kern (M5).
// 512 KiB RAM (131072 Wörter), damit Seitentabellen + Scratch-Seiten passen.
module tb_mmu;
    reg clk = 0; always #5 clk = ~clk;
    reg resetn = 0;
    initial begin repeat (20) @(posedge clk); resetn = 1; end

    wire        mem_valid, mem_instr;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    reg         mem_ready = 0;
    reg  [31:0] mem_rdata = 0;

    rv32ima_mmu_core cpu (
        .clk(clk), .resetn(resetn),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
        .mem_ready(mem_ready), .mem_rdata(mem_rdata),
        .irq_timer(1'b0), .irq_soft(1'b0), .irq_ext(1'b0));

    reg [31:0] ram [0:131071];                  // 512 KiB
    initial $readmemh("firmware.hex", ram);
    wire is_ram = (mem_addr < 32'h0008_0000);
    wire [16:0] widx = mem_addr[18:2];
    integer lines = 0;
    always @(posedge clk) begin
        mem_ready <= 1'b0;
        if (mem_valid && !mem_ready) begin
            mem_ready <= 1'b1;
            if (mem_wstrb != 4'b0) begin
                if (is_ram) begin
                    if (mem_wstrb[0]) ram[widx][7:0]   <= mem_wdata[7:0];
                    if (mem_wstrb[1]) ram[widx][15:8]  <= mem_wdata[15:8];
                    if (mem_wstrb[2]) ram[widx][23:16] <= mem_wdata[23:16];
                    if (mem_wstrb[3]) ram[widx][31:24] <= mem_wdata[31:24];
                end else if (mem_addr == 32'h0200_0008) begin
                    $write("%c", mem_wdata[7:0]);
                    if (mem_wdata[7:0] == 8'h0A) lines = lines + 1;
                end
            end else begin
                if (is_ram)                       mem_rdata <= ram[widx];
                else if (mem_addr==32'h0200_000C) mem_rdata <= 32'd0;
                else                              mem_rdata <= 32'd0;
            end
        end
        if (lines >= 2) $finish;   // "M5" + "PASS n/n"
    end
    initial begin #50000000; $display("\nTIMEOUT lines=%0d", lines); $finish; end
endmodule
