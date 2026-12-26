`timescale 1ns/1ps
`default_nettype none
// tb_m6.v – SoC-Testbench für CLINT + PLIC (M6): CPU + RAM + UART + CLINT +
// PLIC mit Adressdekodierung. Ein Schreiben auf 0x02030000 löst PLIC-Quelle 1
// aus (externer Interrupt). Erwartet "M6" + "PASS n/n".
module tb_m6;
    reg clk = 0; always #5 clk = ~clk;
    reg resetn = 0;
    initial begin repeat (20) @(posedge clk); resetn = 1; end

    wire        mem_valid, mem_instr;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    reg         mem_ready = 0;
    reg  [31:0] mem_rdata = 0;
    wire        mtip, msip, meip;

    rv32ima_mmu_core cpu (
        .clk(clk), .resetn(resetn),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
        .mem_ready(mem_ready), .mem_rdata(mem_rdata),
        .irq_timer(mtip), .irq_soft(msip), .irq_ext(meip));

    // Adressbereiche
    wire is_ram   = (mem_addr < 32'h0008_0000);
    wire is_clint = (mem_addr[31:16] == 16'h0201);
    wire is_plic  = (mem_addr[31:24] == 8'h0C);
    wire is_trig  = (mem_addr == 32'h0203_0000);
    wire is_utx   = (mem_addr == 32'h0200_0008);
    wire is_ust   = (mem_addr == 32'h0200_000C);

    wire access   = mem_valid && !mem_ready;      // Zugriffs-Takt
    wire we_acc   = (mem_wstrb != 4'b0);
    wire clint_wen = is_clint && access && we_acc;
    wire plic_wen  = is_plic  && access && we_acc;
    wire plic_ren  = is_plic  && access && !we_acc;

    wire [31:0] clint_rdata, plic_rdata;
    reg  [7:1]  plic_src = 7'd0;

    clint u_clint(.clk(clk), .resetn(resetn), .wen(clint_wen), .addr(mem_addr),
                  .wdata(mem_wdata), .rdata(clint_rdata), .mtip(mtip), .msip_o(msip));
    plic  u_plic (.clk(clk), .resetn(resetn), .ren(plic_ren), .wen(plic_wen), .addr(mem_addr),
                  .wdata(mem_wdata), .rdata(plic_rdata), .src(plic_src), .meip(meip));

    reg [31:0] ram [0:131071];
    initial $readmemh("firmware.hex", ram);
    wire [16:0] widx = mem_addr[18:2];
    integer lines = 0;
    always @(posedge clk) begin
        mem_ready <= 1'b0;
        if (access) begin
            mem_ready <= 1'b1;
            if (we_acc) begin
                if (is_ram) begin
                    if (mem_wstrb[0]) ram[widx][7:0]   <= mem_wdata[7:0];
                    if (mem_wstrb[1]) ram[widx][15:8]  <= mem_wdata[15:8];
                    if (mem_wstrb[2]) ram[widx][23:16] <= mem_wdata[23:16];
                    if (mem_wstrb[3]) ram[widx][31:24] <= mem_wdata[31:24];
                end else if (is_utx) begin
                    $write("%c", mem_wdata[7:0]);
                    if (mem_wdata[7:0]==8'h0A) lines = lines + 1;
                end else if (is_trig) begin
                    plic_src[1] <= 1'b1;            // externe Quelle 1 dauerhaft auslösen
                end
                // CLINT/PLIC-Schreibzugriffe erledigen die Module selbst
            end else begin
                if      (is_ram)   mem_rdata <= ram[widx];
                else if (is_clint) mem_rdata <= clint_rdata;
                else if (is_plic)  mem_rdata <= plic_rdata;
                else if (is_ust)   mem_rdata <= 32'd0;
                else               mem_rdata <= 32'd0;
            end
        end
        if (lines >= 2) $finish;
    end
    initial begin #50000000; $display("\nTIMEOUT lines=%0d", lines); $finish; end
endmodule
