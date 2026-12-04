`timescale 1ns/1ps
`default_nettype none
// tb_sd.v – SD-Block-I/O: eigener RISC-V + sd_mac gegen das SD-Kartenmodell.
// Firmware (sd_demo.c) initialisiert, schreibt Block 0, liest zurück, vergleicht.
module tb_sd;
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
    wire is_sd  = (mem_addr[31:12] == 20'h02004);

    // SD-Controller + Kartenmodell
    wire sd_sck, sd_mosi, sd_cs, sd_miso; wire [31:0] sd_rdata;
    sd_mac #(.DIV(4)) u_sd(.clk(clk),.resetn(resetn),.wen(is_sd&&access&&we),.ren(is_sd&&access&&!we),
        .addr(mem_addr),.wdata(mem_wdata),.rdata(sd_rdata),
        .sd_sck(sd_sck),.sd_mosi(sd_mosi),.sd_cs(sd_cs),.sd_miso(sd_miso));
    sd_model u_card(.clk(clk),.cs(sd_cs),.sck(sd_sck),.mosi(sd_mosi),.miso(sd_miso));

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
                else if (is_sd)  mem_rdata<=sd_rdata;
                else             mem_rdata<=32'd0;
            end
        end
        if (done) $finish;
    end
    initial begin #50000000; $display("TIMEOUT"); $finish; end
endmodule
