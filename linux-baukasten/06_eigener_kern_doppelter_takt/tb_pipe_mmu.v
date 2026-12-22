// tb_pipe_mmu.v – Stufe-4-Test: Sv32-MMU (Datenseite ueber MPRV).
// EIN physischer Speicher fuer Fetch + Daten + Page-Table-Walks, damit der PTW
// die in den Speicher geschriebenen PTEs sieht. Fetch laeuft identisch (M-Mode),
// Datenzugriffe uebersetzen (MPRV, MPP=S, satp.MODE=1).
`timescale 1ns/1ps
module tb_pipe_mmu;
    reg clk=0, rstn=0;
    wire [31:0] imem_addr, dmem_addr, dmem_wdata; wire [3:0] dmem_wstrb;
    reg  [31:0] imem_rdata, dmem_rdata; wire [31:0] dbg_wb;
    rv32ima_mmu_pipe dut(.clk(clk),.rstn(rstn),
        .imem_addr(imem_addr),.imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr),.dmem_wdata(dmem_wdata),.dmem_wstrb(dmem_wstrb),
        .dmem_rdata(dmem_rdata),.irq_timer(1'b0),.irq_soft(1'b0),.irq_ext(1'b0),.mem_wait(1'b0),.dbg_wb(dbg_wb));

    // EIN gemeinsamer Speicher (4096 Worte = 16 KiB), Index = addr[13:2].
    reg [31:0] mem [0:4095]; integer i;
    initial begin
      for (i=0;i<4096;i=i+1) mem[i]=32'h00000013;
      mem[ 0]=32'h000010b7; mem[ 1]=32'h80108093; mem[ 2]=32'h00001137;
      mem[ 3]=32'h00410113; mem[ 4]=32'h00112023; mem[ 5]=32'h000010b7;
      mem[ 6]=32'hc0f08093; mem[ 7]=32'h00002137; mem[ 8]=32'h00410113;
      mem[ 9]=32'h00112023; mem[10]=32'h0000e0b7; mem[11]=32'head08093;
      mem[12]=32'h00003137; mem[13]=32'h00010113; mem[14]=32'h00112023;
      mem[15]=32'h000000b7; mem[16]=32'h09008093; mem[17]=32'h30509073;
      mem[18]=32'h800000b7; mem[19]=32'h00108093; mem[20]=32'h18009073;
      mem[21]=32'h000210b7; mem[22]=32'h80008093; mem[23]=32'h30009073;
      mem[24]=32'h00401537; mem[25]=32'h00050513; mem[26]=32'h00052583;
      mem[27]=32'h00052e83; mem[28]=32'h00001637; mem[29]=32'h23460613;
      mem[30]=32'h00c52023; mem[31]=32'h00052683; mem[32]=32'h00402737;
      mem[33]=32'h00070713; mem[34]=32'h00072783; mem[35]=32'h0000006f;
      mem[36]=32'h34202a73; mem[37]=32'h00006ab7; mem[38]=32'ha5aa8a93;
      mem[39]=32'h0000006f;
    end

    // Fetch-Port (nur lesen, identisch adressiert).
    always @(posedge clk) imem_rdata <= mem[imem_addr[13:2]];

    // Daten-/PTW-Port (lesen + schreiben, 4 Byte-Strobes), gleicher Speicher.
    wire [11:0] dwi = dmem_addr[13:2];
    always @(posedge clk) begin
      if(dmem_wstrb[0]) mem[dwi][ 7: 0]<=dmem_wdata[ 7: 0];
      if(dmem_wstrb[1]) mem[dwi][15: 8]<=dmem_wdata[15: 8];
      if(dmem_wstrb[2]) mem[dwi][23:16]<=dmem_wdata[23:16];
      if(dmem_wstrb[3]) mem[dwi][31:24]<=dmem_wdata[31:24];
      dmem_rdata<=mem[dwi];
    end

    always #5 clk=~clk;
    integer errors=0;
    task chkr(input [4:0] r, input [31:0] exp, input [127:0] n);
      begin
        if (dut.regs[r]!==exp) begin
          $display("FAIL %0s x%0d=0x%08x, erwartet 0x%08x", n, r, dut.regs[r], exp); errors=errors+1;
        end else $display("ok   %0s x%0d=0x%08x", n, r, dut.regs[r]);
      end
    endtask
    task chkm(input [31:0] waddr, input [31:0] exp, input [127:0] n);
      begin
        if (mem[waddr[13:2]]!==exp) begin
          $display("FAIL %0s mem[0x%0x]=0x%08x, erwartet 0x%08x", n, waddr, mem[waddr[13:2]], exp); errors=errors+1;
        end else $display("ok   %0s mem[0x%0x]=0x%08x", n, waddr, mem[waddr[13:2]]);
      end
    endtask
    initial begin
      repeat(3) @(posedge clk); rstn=1;
      repeat(300) @(posedge clk);
      $display("---- Ergebnis Stufe 4 (Sv32-MMU, Datenseite) ----");
      chkr(11, 32'h0000DEAD, "xlate Load ");   // VA 0x00401000 -> PA 0x3000
      chkr(29, 32'h0000DEAD, "TLB-Treffer");   // zweiter Load, kein Walk
      chkr(13, 32'h00001234, "xlate Store");   // Store + Ruecklesen
      chkm(32'h3000, 32'h00001234, "PA-Daten ");// physisch tatsaechlich geschrieben
      chkm(32'h2004, 32'h00000CCF, "Leaf A/D ");// A(0x40)+D(0x80) im PTE nachgetragen
      chkr(20, 32'd13,        "PF cause   ");   // Load-Page-Fault
      chkr(21, 32'h00005A5A,  "Handler    ");   // Handler erreicht
      if (errors==0) $display("\n==> ALLE TESTS BESTANDEN");
      else           $display("\n==> %0d FEHLER", errors);
      $finish;
    end
endmodule
