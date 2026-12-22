// tb_pipe_a.v – Stufe-3-Test fuer rv32ima_mmu_pipe: A-Extension (AMO + LR/SC).
// Prueft alle AMO-Operationen (alter Wert in rd, Speicher aktualisiert), signierte
// MIN/MAX und LR/SC (Erfolg=0 / Fehlschlag=1). Vollwort-Speicher mit 4 Byte-Strobes.
`timescale 1ns/1ps
module tb_pipe_a;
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
      imem[ 0]=32'h04000093; imem[ 1]=32'h06400113; imem[ 2]=32'h0020a023;
      imem[ 3]=32'h00a00213; imem[ 4]=32'h0040a1af; imem[ 5]=32'h05500313;
      imem[ 6]=32'h0860a2af; imem[ 7]=32'h0f000413; imem[ 8]=32'h4080a3af;
      imem[ 9]=32'h00f00513; imem[10]=32'h60a0a4af; imem[11]=32'h0ff00613;
      imem[12]=32'h20c0a5af; imem[13]=32'h01000713; imem[14]=32'he0e0a6af;
      imem[15]=32'h01000813; imem[16]=32'hc100a7af; imem[17]=32'hffb00913;
      imem[18]=32'h0920a8af; imem[19]=32'h00300a13; imem[20]=32'ha140a9af;
      imem[21]=32'hff700b13; imem[22]=32'h8160aaaf; imem[23]=32'h1000abaf;
      imem[24]=32'h12300c93; imem[25]=32'h1990ac2f; imem[26]=32'h45600d93;
      imem[27]=32'h19b0ad2f; imem[28]=32'h0000ae03; imem[29]=32'h0000006f;
    end
    always @(posedge clk) imem_rdata <= imem[imem_addr[9:2]];

    // Datenspeicher: Vollwort mit vier Byte-Strobes (synchron, 1 Takt Latenz).
    reg [31:0] dmem [0:255]; wire [7:0] dwi=dmem_addr[9:2];
    always @(posedge clk) begin
      if(dmem_wstrb[0]) dmem[dwi][ 7: 0]<=dmem_wdata[ 7: 0];
      if(dmem_wstrb[1]) dmem[dwi][15: 8]<=dmem_wdata[15: 8];
      if(dmem_wstrb[2]) dmem[dwi][23:16]<=dmem_wdata[23:16];
      if(dmem_wstrb[3]) dmem[dwi][31:24]<=dmem_wdata[31:24];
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
      repeat(200) @(posedge clk);
      $display("---- Ergebnis Stufe 3 (A) ----");
      chk(3,  32'd100,       "AMOADD old ");
      chk(5,  32'd110,       "AMOSWAP old");
      chk(7,  32'h00000055,  "AMOOR  old ");
      chk(9,  32'h000000F5,  "AMOAND old ");
      chk(11, 32'h00000005,  "AMOXOR old ");
      chk(13, 32'h000000FA,  "AMOMAXU old");
      chk(15, 32'h000000FA,  "AMOMINU old");
      chk(17, 32'h00000010,  "AMOSWAP neg");
      chk(19, 32'hFFFFFFFB,  "AMOMAX old ");  // -5
      chk(21, 32'd3,         "AMOMIN old ");
      chk(23, 32'hFFFFFFF7,  "LR geladen ");  // -9
      chk(24, 32'd0,         "SC Erfolg  ");
      chk(26, 32'd1,         "SC Fehlschl");
      chk(28, 32'h00000123,  "mem final  ");  // Speicher ueber Load geprueft
      if (errors==0) $display("\n==> ALLE TESTS BESTANDEN");
      else           $display("\n==> %0d FEHLER", errors);
      $finish;
    end
endmodule
