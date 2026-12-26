`timescale 1ns/1ps
`default_nettype none
// Differenzial-Harness: `define CORE_MINE -> rv32im_core, sonst picorv32 (mul/div).
module tb_md;
    reg clk = 0; always #5 clk = ~clk;
    reg resetn = 0;
    initial begin repeat (20) @(posedge clk); resetn = 1; end

    wire        mem_valid, mem_instr;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    reg         mem_ready = 0;
    reg  [31:0] mem_rdata = 0;

`ifdef CORE_MINE
    rv32im_core cpu (
        .clk(clk), .resetn(resetn),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
        .mem_ready(mem_ready), .mem_rdata(mem_rdata));
`else
    picorv32 #(
        .PROGADDR_RESET(32'h0), .STACKADDR(32'h0000_8000),
        .BARREL_SHIFTER(1), .COMPRESSED_ISA(0),
        .ENABLE_MUL(1), .ENABLE_DIV(1), .ENABLE_IRQ(0)
    ) cpu (
        .clk(clk), .resetn(resetn), .trap(),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_ready(mem_ready),
        .mem_addr(mem_addr), .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb), .mem_rdata(mem_rdata),
        .mem_la_read(), .mem_la_write(), .mem_la_addr(), .mem_la_wdata(), .mem_la_wstrb(),
        .pcpi_valid(), .pcpi_insn(), .pcpi_rs1(), .pcpi_rs2(),
        .pcpi_wr(1'b0), .pcpi_rd(32'b0), .pcpi_wait(1'b0), .pcpi_ready(1'b0),
        .irq(32'b0), .eoi(), .trace_valid(), .trace_data());
`endif

    reg [31:0] ram [0:8191];
    initial $readmemh("firmware.hex", ram);
    wire is_ram = (mem_addr < 32'h0000_8000);
    wire [12:0] widx = mem_addr[14:2];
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
        if (lines >= 67) $finish;   // M2-Header + 64 Ergebnisse + OK
    end
    initial begin #20000000; $display("TIMEOUT %0d", lines); $finish; end
endmodule
