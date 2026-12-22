// tb_pipe_m.v – Stufe-2-Test fuer rv32ima_mmu_pipe: M-Extension.
// MUL/MULH/MULHU/MULHSU, DIV/DIVU/REM/REMU (signiert, /0, Ueberlauf) + Interlock.
`timescale 1ns/1ps
module tb_pipe_m;
    reg clk=0, rstn=0;
    wire [31:0] imem_addr, dmem_addr, dmem_wdata; wire [3:0] dmem_wstrb;
    reg  [31:0] imem_rdata, dmem_rdata; wire [31:0] dbg_wb;
    rv32ima_mmu_pipe dut(.clk(clk),.rstn(rstn),
        .imem_addr(imem_addr),.imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr),.dmem_wdata(dmem_wdata),.dmem_wstrb(dmem_wstrb),
        .dmem_rdata(dmem_rdata),.irq_timer(1'b0),.irq_soft(1'b0),.irq_ext(1'b0),.mem_wait(1'b0),.dbg_wb(dbg_wb));
    reg [31:0] imem [0:255]; integer i;
    initial begin
      for (i=0;i<256;i=i+1) imem[i]=32'h00000013;
      imem[ 0]=32'h00600093; imem[ 1]=32'h00700113; imem[ 2]=32'h022081b3;
      imem[ 3]=32'hffd00213; imem[ 4]=32'h00500293; imem[ 5]=32'h02520333;
      imem[ 6]=32'h025213b3; imem[ 7]=32'h02523433; imem[ 8]=32'h025224b3;
      imem[ 9]=32'h01400513; imem[10]=32'h00600593; imem[11]=32'h02b54633;
      imem[12]=32'h02b566b3; imem[13]=32'hfec00713; imem[14]=32'h02b747b3;
      imem[15]=32'h02b76833; imem[16]=32'h02b558b3; imem[17]=32'h02b57933;
      imem[18]=32'h020549b3; imem[19]=32'h02056a33; imem[20]=32'h80000ab7;
      imem[21]=32'hfff00b13; imem[22]=32'h036acbb3; imem[23]=32'h036aec33;
      imem[24]=32'h02118cb3; imem[25]=32'h0000006f;
    end
    always @(posedge clk) imem_rdata <= imem[imem_addr[9:2]];
    reg [31:0] dmem [0:255]; wire [7:0] dwi=dmem_addr[9:2];
    always @(posedge clk) begin
      if(dmem_wstrb[0]) dmem[dwi][7:0]<=dmem_wdata[7:0];
      dmem_rdata<=dmem[dwi];
    end
    always #5 clk=~clk;
    integer errors=0;
    task chk(input [4:0] r, input [31:0] exp, input [127:0] n);
      begin
        if (dut.regs[r]!==exp) begin
          $display("FAIL %0s x%0d=0x%08x, erwartet 0x%08x", n, r, dut.regs[r], exp); errors=errors+1;
        end else $display("ok   %0s x%0d=0x%08x", n, r, dut.regs[r]);
      end
    endtask
    initial begin
      repeat(3) @(posedge clk); rstn=1;
      repeat(600) @(posedge clk);     // genug fuer mehrere DIVs (je ~65 Takte)
      $display("---- Ergebnis Stufe 2 (M) ----");
      chk(3,  32'd42,        "MUL   ");
      chk(6,  32'hFFFFFFF1,  "MUL-  ");
      chk(7,  32'hFFFFFFFF,  "MULH  ");
      chk(8,  32'h00000004,  "MULHU ");
      chk(9,  32'hFFFFFFFF,  "MULHSU");
      chk(12, 32'd3,         "DIV   ");
      chk(13, 32'd2,         "REM   ");
      chk(15, 32'hFFFFFFFD,  "DIV-  ");   // -20/6 = -3
      chk(16, 32'hFFFFFFFE,  "REM-  ");   // -20%6 = -2
      chk(17, 32'd3,         "DIVU  ");
      chk(18, 32'd2,         "REMU  ");
      chk(19, 32'hFFFFFFFF,  "DIV/0 ");   // -1
      chk(20, 32'd20,        "REM/0 ");
      chk(23, 32'h80000000,  "DIVovf");   // INT_MIN/-1
      chk(24, 32'd0,         "REMovf");
      chk(25, 32'd252,       "MULdep");   // 42*6 (Abhaengigkeit auf x3)
      if (errors==0) $display("\n==> ALLE TESTS BESTANDEN");
      else           $display("\n==> %0d FEHLER", errors);
      $finish;
    end
endmodule
