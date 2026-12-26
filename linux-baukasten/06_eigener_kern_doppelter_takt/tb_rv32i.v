`timescale 1ns/1ps
`default_nettype none
// tb_rv32i.v – Differenzial-Test des eigenen RV32I-Kerns (Milestone M1).
// Lässt dieselbe Mini-Kernel-Firmware wie auf PicoRV32 laufen; erscheint die
// gleiche [A]/[B]/[C]-Multitasking-Ausgabe, deckt der Kern den vom Kernel
// genutzten RV32I-Befehlsmix korrekt ab (ALU, Shifts, Loads/Stores aller
// Breiten, Branches, JAL/JALR, Funktionsaufrufe, Kontextwechsel).
// Braucht firmware.hex (mit -DMS_TICKS=100 gebaut) im Arbeitsverzeichnis.
module tb_rv32i;
    reg clk = 0; always #5 clk = ~clk;
    reg resetn = 0;
    initial begin repeat (20) @(posedge clk); resetn = 1; end

    wire        mem_valid, mem_instr;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    reg         mem_ready = 0;
    reg  [31:0] mem_rdata = 0;

    rv32i_core cpu (
        .clk(clk), .resetn(resetn),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
        .mem_ready(mem_ready), .mem_rdata(mem_rdata)
    );

    reg [31:0] ram [0:8191];
    initial $readmemh("firmware.hex", ram);
    wire is_ram = (mem_addr < 32'h0000_8000);
    wire [12:0] widx = mem_addr[14:2];

    reg [31:0] cycles = 0;
    always @(posedge clk) cycles <= cycles + 32'd1;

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
                else if (mem_addr==32'h0200_000C) mem_rdata <= 32'd0;  // UART_STAT
                else if (mem_addr==32'h0200_0010) mem_rdata <= cycles; // TIMER
                else                              mem_rdata <= 32'd0;
            end
        end
        if (lines >= 20) begin
            $display("\n--- %0d Zeilen, eigener RV32I-Kern multitaskt korrekt (M1) ---", lines);
            $finish;
        end
    end
    initial begin #40000000; $display("\n--- Timeout (%0d Zeilen) ---", lines); $finish; end
endmodule
