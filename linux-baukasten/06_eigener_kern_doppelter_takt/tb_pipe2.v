// tb_pipe2.v – zweiter Funktionstest: JAL, JALR, AUIPC, Rueckwaerts-Schleife (bne),
// negatives Immediate. Prueft Kontrollfluss + PC-relative Ziele.
`timescale 1ns/1ps
module tb_pipe2;
    reg clk=0, rstn=0;
    wire [31:0] imem_addr, dmem_addr, dmem_wdata; wire [3:0] dmem_wstrb;
    reg  [31:0] imem_rdata, dmem_rdata; wire [31:0] dbg_wb;
    rv32i_pipe dut(.clk(clk),.rstn(rstn),.imem_addr(imem_addr),.imem_rdata(imem_rdata),
      .dmem_addr(dmem_addr),.dmem_wdata(dmem_wdata),.dmem_wstrb(dmem_wstrb),
      .dmem_rdata(dmem_rdata),.dbg_wb(dbg_wb));
    reg [31:0] imem [0:255]; integer i;
    initial begin
      for (i=0;i<256;i=i+1) imem[i]=32'h00000013; // NOP
      imem[ 0]=32'h00000097;  // auipc x1,0     -> x1=0
      imem[ 1]=32'h0080016f;  // jal   x2,+8     -> x2=8, springt zu idx3
      imem[ 2]=32'h06f00293;  // addi  x5,x0,111 (uebersprungen)
      imem[ 3]=32'h00a00193;  // addi  x3,x0,10
      imem[ 4]=32'h00000213;  // addi  x4,x0,0
      imem[ 5]=32'h00320233;  // add   x4,x4,x3  (Schleifenkopf)
      imem[ 6]=32'hfff18193;  // addi  x3,x3,-1
      imem[ 7]=32'hfe019ce3;  // bne   x3,x0,-8  -> idx5
      imem[ 8]=32'h00000517;  // auipc x10,0     -> x10=32
      imem[ 9]=32'h010505e7;  // jalr  x11,x10,16-> x11=40, springt zu byte48=idx12
      imem[10]=32'h06300613;  // addi  x12,x0,99 (uebersprungen)
      imem[11]=32'h05800613;  // addi  x12,x0,88 (uebersprungen)
      imem[12]=32'h00700693;  // addi  x13,x0,7
    end
    always @(posedge clk) imem_rdata <= imem[imem_addr[9:2]];
    reg [31:0] dmem[0:255]; wire [7:0] dwi=dmem_addr[9:2];
    always @(posedge clk) begin
      if(dmem_wstrb[0]) dmem[dwi][7:0]<=dmem_wdata[7:0];
      dmem_rdata<=dmem[dwi];
    end
    always #5 clk=~clk;
    integer errors=0;
    task chk(input [4:0] r, input [31:0] exp);
      begin
        if (dut.regs[r]!==exp) begin
          $display("FAIL x%0d = %0d (0x%08x), erwartet %0d", r, dut.regs[r], dut.regs[r], exp);
          errors=errors+1;
        end else $display("ok   x%0d = %0d", r, dut.regs[r]);
      end
    endtask
    initial begin
      repeat(3) @(posedge clk); rstn=1;
      repeat(300) @(posedge clk);
      $display("---- Ergebnis 2 ----");
      chk(1,0); chk(2,8); chk(3,0); chk(4,55); chk(5,0);
      chk(10,32); chk(11,40); chk(12,0); chk(13,7);
      if (errors==0) $display("\n==> ALLE TESTS BESTANDEN");
      else           $display("\n==> %0d FEHLER", errors);
      $finish;
    end
endmodule
