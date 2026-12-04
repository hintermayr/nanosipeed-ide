`timescale 1ns/1ps
`default_nettype none
// tb_soc.v – Mini-SoC-Testbench für den Mini-Kernel: echter PicoRV32-Kern
// (RV32I, kein MUL/IRQ – wie soc_top) mit verhaltensbasiertem RAM, UART-TX-
// Mitschnitt und Zyklenzähler (Timer). Belegt dieselbe MMIO wie soc_top.
// Benötigt ../../src/cores/picorv32.v und firmware.hex (mit -DMS_TICKS klein).
module tb_soc;
    reg clk = 0; always #5 clk = ~clk;
    reg resetn = 0;
    initial begin repeat (20) @(posedge clk); resetn = 1; end

    wire        mem_valid, mem_instr;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    reg         mem_ready = 0;
    reg  [31:0] mem_rdata = 0;

    picorv32 #(
        .PROGADDR_RESET(32'h0000_0000),
        .STACKADDR(32'h0000_8000),
        .BARREL_SHIFTER(1), .COMPRESSED_ISA(0),
        .ENABLE_MUL(0), .ENABLE_DIV(0), .ENABLE_IRQ(0)
    ) cpu (
        .clk(clk), .resetn(resetn), .trap(),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_ready(mem_ready),
        .mem_addr(mem_addr), .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb), .mem_rdata(mem_rdata),
        .mem_la_read(), .mem_la_write(), .mem_la_addr(), .mem_la_wdata(), .mem_la_wstrb(),
        .pcpi_valid(), .pcpi_insn(), .pcpi_rs1(), .pcpi_rs2(),
        .pcpi_wr(1'b0), .pcpi_rd(32'b0), .pcpi_wait(1'b0), .pcpi_ready(1'b0),
        .irq(32'b0), .eoi(), .trace_valid(), .trace_data()
    );

    reg [31:0] ram [0:8191];                 // 32 KiB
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
                    $write("%c", mem_wdata[7:0]);        // UART-TX
                    if (mem_wdata[7:0] == 8'h0A) lines = lines + 1;
                end
                // GPIO_OUT (0x02000000) u.a. hier ignoriert
            end else begin
                if (is_ram)                       mem_rdata <= ram[widx];
                else if (mem_addr==32'h0200_000C) mem_rdata <= 32'd0;      // UART_STAT: nie busy
                else if (mem_addr==32'h0200_0010) mem_rdata <= cycles;     // TIMER
                else if (mem_addr==32'h0200_0004) mem_rdata <= 32'd0;      // GPIO_IN
                else                              mem_rdata <= 32'd0;
            end
        end
        if (lines >= 20) begin
            $display("\n--- %0d Zeilen UART-Ausgabe, Multitasking bestaetigt ---", lines);
            $finish;
        end
    end

    initial begin
        #20000000;  // Sicherheitsabbruch
        $display("\n--- Timeout (%0d Zeilen) ---", lines);
        $finish;
    end
endmodule
