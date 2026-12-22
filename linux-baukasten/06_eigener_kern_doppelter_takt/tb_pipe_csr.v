// tb_pipe_csr.v – Stufe-1-Test fuer rv32ima_mmu_pipe:
// CSR-Roundtrip (mscratch), ecall (cause 11), illegal instruction (cause 2),
// Timer-Interrupt (cause 0x80000007). Trap-Handler bei 0x40 protokolliert die
// mcause-Werte ab Adresse 0x200.
`timescale 1ns/1ps
module tb_pipe_csr;
    reg clk=0, rstn=0;
    wire [31:0] imem_addr, dmem_addr, dmem_wdata; wire [3:0] dmem_wstrb;
    reg  [31:0] imem_rdata, dmem_rdata; wire [31:0] dbg_wb;
    reg irq_timer=0, irq_soft=0, irq_ext=0;

    rv32ima_mmu_pipe dut(.clk(clk),.rstn(rstn),
        .imem_addr(imem_addr),.imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr),.dmem_wdata(dmem_wdata),.dmem_wstrb(dmem_wstrb),
        .dmem_rdata(dmem_rdata),
        .irq_timer(irq_timer),.irq_soft(irq_soft),.irq_ext(irq_ext),.mem_wait(1'b0),.dbg_wb(dbg_wb));

    reg [31:0] imem [0:255]; integer i;
    initial begin
      for (i=0;i<256;i=i+1) imem[i]=32'h00000013;
      imem[ 0]=32'h20000693; imem[ 1]=32'h04000093; imem[ 2]=32'h30509073;
      imem[ 3]=32'h0aa00293; imem[ 4]=32'h34029073; imem[ 5]=32'h34002373;
      imem[ 6]=32'h00000073; imem[ 7]=32'h07700393; imem[ 8]=32'hffffffff;
      imem[ 9]=32'h09900493; imem[10]=32'h00800a13; imem[11]=32'h300a1073;
      imem[12]=32'h08000a93; imem[13]=32'h304a9073; imem[14]=32'h0000006f;
      imem[16]=32'h34202573; imem[17]=32'h00a6a023; imem[18]=32'h00468693;
      imem[19]=32'h00054a63; imem[20]=32'h341025f3; imem[21]=32'h00458593;
      imem[22]=32'h34159073; imem[23]=32'h30200073; imem[24]=32'h0000006f;
    end
    always @(posedge clk) imem_rdata <= imem[imem_addr[9:2]];

    reg [31:0] dmem [0:255]; wire [7:0] dwi = dmem_addr[9:2];
    always @(posedge clk) begin
      if(dmem_wstrb[0]) dmem[dwi][ 7: 0]<=dmem_wdata[ 7: 0];
      if(dmem_wstrb[1]) dmem[dwi][15: 8]<=dmem_wdata[15: 8];
      if(dmem_wstrb[2]) dmem[dwi][23:16]<=dmem_wdata[23:16];
      if(dmem_wstrb[3]) dmem[dwi][31:24]<=dmem_wdata[31:24];
      dmem_rdata<=dmem[dwi];
    end

    always #5 clk=~clk;
    integer errors=0;
    task chkr(input [4:0] r, input [31:0] exp);
      begin
        if (dut.regs[r]!==exp) begin
          $display("FAIL x%0d = 0x%08x, erwartet 0x%08x", r, dut.regs[r], exp); errors=errors+1;
        end else $display("ok   x%0d = 0x%08x", r, dut.regs[r]);
      end
    endtask
    task chkm(input [7:0] w, input [31:0] exp, input [127:0] name);
      begin
        if (dmem[w]!==exp) begin
          $display("FAIL %0s = 0x%08x, erwartet 0x%08x", name, dmem[w], exp); errors=errors+1;
        end else $display("ok   %0s = 0x%08x", name, dmem[w]);
      end
    endtask

    initial begin
      repeat(3) @(posedge clk); rstn=1;
      irq_timer=1;                 // Timer-IRQ dauerhaft anstehend (feuert erst nach Enable)
      repeat(400) @(posedge clk);
      $display("---- Ergebnis Stufe 1 ----");
      chkr(6, 32'h000000AA);       // mscratch-Roundtrip
      chkr(7, 32'h00000077);       // nach ecall-Rueckkehr
      chkr(9, 32'h00000099);       // nach illegal-Rueckkehr
      chkm(8'h80, 32'd11,         "cause[ecall ]");   // mem[0x200]
      chkm(8'h81, 32'd2,          "cause[illgl ]");   // mem[0x204]
      chkm(8'h82, 32'h80000007,   "cause[timer ]");   // mem[0x208]
      if (errors==0) $display("\n==> ALLE TESTS BESTANDEN");
      else           $display("\n==> %0d FEHLER", errors);
      $finish;
    end
endmodule
