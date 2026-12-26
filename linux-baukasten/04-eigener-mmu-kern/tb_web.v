`timescale 1ns/1ps
`default_nettype none
// tb_web.v – eigener RISC-V + eth_mac gegen ein W5500-Verhaltensmodell.
// Firmware (web_demo.c) startet einen HTTP-Webserver; das Modell simuliert eine
// eingehende Verbindung und gibt die gesendete Antwort aus. Stoppt bei '$'.
module tb_web;
    reg clk=0; always #5 clk=~clk;
    reg resetn=0; initial begin repeat(20) @(posedge clk); resetn=1; end
    wire mem_valid, mem_instr; wire [31:0] mem_addr, mem_wdata; wire [3:0] mem_wstrb;
    reg mem_ready=0; reg [31:0] mem_rdata=0;
    rv32ima_mmu_core cpu(.clk(clk),.resetn(resetn),.mem_valid(mem_valid),.mem_instr(mem_instr),
        .mem_addr(mem_addr),.mem_wdata(mem_wdata),.mem_wstrb(mem_wstrb),
        .mem_ready(mem_ready),.mem_rdata(mem_rdata),.irq_timer(1'b0),.irq_soft(1'b0),.irq_ext(1'b0));
    wire access = mem_valid && !mem_ready; wire we = (mem_wstrb!=4'b0);
    wire is_ram = (mem_addr < 32'h0008_0000);
    wire is_utx = (mem_addr == 32'h0200_0008);
    wire is_eth = (mem_addr[31:12] == 20'h02005);
    wire eth_sck, eth_mosi, eth_cs, eth_miso; wire [31:0] eth_rdata;
    eth_mac #(.DIV(4)) u_eth(.clk(clk),.resetn(resetn),.wen(is_eth&&access&&we),.ren(is_eth&&access&&!we),
        .addr(mem_addr),.wdata(mem_wdata),.rdata(eth_rdata),
        .eth_sck(eth_sck),.eth_mosi(eth_mosi),.eth_miso(eth_miso),.eth_cs(eth_cs));
    w5500_model u_w5500(.clk(clk),.cs(eth_cs),.sck(eth_sck),.mosi(eth_mosi),.miso(eth_miso));
    reg [31:0] ram[0:131071]; initial $readmemh("firmware.hex", ram);
    wire [16:0] widx = mem_addr[18:2]; integer done=0;
    always @(posedge clk) begin
        mem_ready<=1'b0;
        if (access) begin
            mem_ready<=1'b1;
            if (we) begin
                if (is_ram) begin
                    if(mem_wstrb[0]) ram[widx][7:0]<=mem_wdata[7:0];
                    if(mem_wstrb[1]) ram[widx][15:8]<=mem_wdata[15:8];
                    if(mem_wstrb[2]) ram[widx][23:16]<=mem_wdata[23:16];
                    if(mem_wstrb[3]) ram[widx][31:24]<=mem_wdata[31:24];
                end else if (is_utx) begin
                    if (mem_wdata[7:0]==8'h24) done=1; else $write("%c", mem_wdata[7:0]);
                end
            end else begin
                if      (is_ram) mem_rdata<=ram[widx];
                else if (is_eth) mem_rdata<=eth_rdata;
                else             mem_rdata<=32'd0;
            end
        end
        if (done) $finish;
    end
    initial begin #200000000; $display("TIMEOUT"); $finish; end
endmodule
