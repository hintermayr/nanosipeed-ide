// tb_pipe.v – selbstpruefender Funktionstest fuer rv32i_pipe (Interlock, kein Fwd)
// Kleines Programm mit ALU-Kette, Load-Use und genommenem Branch.
// Prueft nach dem Lauf die Registerinhalte und den Speicher.
`timescale 1ns/1ps
module tb_pipe;
    reg clk=0, rstn=0;
    wire [31:0] imem_addr, dmem_addr, dmem_wdata;
    wire [3:0]  dmem_wstrb;
    reg  [31:0] imem_rdata, dmem_rdata;
    wire [31:0] dbg_wb;

    rv32i_pipe dut(.clk(clk), .rstn(rstn),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata), .dmem_wstrb(dmem_wstrb),
        .dmem_rdata(dmem_rdata), .dbg_wb(dbg_wb));

    // ---- Befehlsspeicher (synchroner Read, wie am Board) ----
    reg [31:0] imem [0:255];
    integer i;
    initial begin
        for (i=0;i<256;i=i+1) imem[i] = 32'h00000013; // NOP
        imem[ 0] = 32'h00500093; // addi x1,x0,5
        imem[ 1] = 32'h00700113; // addi x2,x0,7
        imem[ 2] = 32'h002081b3; // add  x3,x1,x2   -> 12  (dep x1,x2)
        imem[ 3] = 32'h40118233; // sub  x4,x3,x1   -> 7   (dep x3,x1)
        imem[ 4] = 32'h00209293; // slli x5,x1,2    -> 20
        imem[ 5] = 32'h00526333; // or   x6,x4,x5   -> 23  (dep x4,x5)
        imem[ 6] = 32'h10000393; // addi x7,x0,256
        imem[ 7] = 32'h0033a023; // sw   x3,0(x7)   mem[256]=12
        imem[ 8] = 32'h0003a403; // lw   x8,0(x7)   -> 12
        imem[ 9] = 32'h001404b3; // add  x9,x8,x1   -> 17  (dep auf Load!)
        imem[10] = 32'h00300513; // addi x10,x0,3
        imem[11] = 32'h00300593; // addi x11,x0,3
        imem[12] = 32'h00b50463; // beq  x10,x11,+8 (genommen -> ueberspringt 13)
        imem[13] = 32'h06300613; // addi x12,x0,99  (DARF NICHT laufen)
        imem[14] = 32'h02a00693; // addi x13,x0,42  -> 42
    end
    always @(posedge clk) imem_rdata <= imem[imem_addr[9:2]];

    // ---- Datenspeicher (synchroner Read/Write) ----
    reg [31:0] dmem [0:255];
    wire [7:0] dwi = dmem_addr[9:2];
    always @(posedge clk) begin
        if (dmem_wstrb[0]) dmem[dwi][ 7: 0] <= dmem_wdata[ 7: 0];
        if (dmem_wstrb[1]) dmem[dwi][15: 8] <= dmem_wdata[15: 8];
        if (dmem_wstrb[2]) dmem[dwi][23:16] <= dmem_wdata[23:16];
        if (dmem_wstrb[3]) dmem[dwi][31:24] <= dmem_wdata[31:24];
        dmem_rdata <= dmem[dwi];
    end

    // ---- Lauf ----
    always #5 clk = ~clk;   // 100 MHz
    integer errors=0;
    task chk(input [4:0] r, input [31:0] exp);
        begin
            if (dut.regs[r] !== exp) begin
                $display("FAIL x%0d = %0d (0x%08x), erwartet %0d (0x%08x)",
                         r, dut.regs[r], dut.regs[r], exp, exp);
                errors = errors + 1;
            end else
                $display("ok   x%0d = %0d", r, dut.regs[r]);
        end
    endtask

    initial begin
        repeat(3) @(posedge clk);
        rstn = 1;
        repeat(200) @(posedge clk);   // genug Takte inkl. aller Stalls
        $display("---- Ergebnis ----");
        chk(1, 5);  chk(2, 7);  chk(3, 12); chk(4, 7);  chk(5, 20);
        chk(6, 23); chk(7, 256);chk(8, 12); chk(9, 17);
        chk(10,3);  chk(11,3);  chk(12,0);  chk(13,42);
        if (dmem[64] !== 32'd12) begin
            $display("FAIL mem[256] = %0d, erwartet 12", dmem[64]); errors=errors+1;
        end else $display("ok   mem[256] = 12");
        if (errors==0) $display("\n==> ALLE TESTS BESTANDEN");
        else           $display("\n==> %0d FEHLER", errors);
        $finish;
    end
endmodule
