// tb_pipe_wait.v – De-Risking der SoC-Integration: variable Bus-Latenz.
//
// Gleiches Programm wie tb_pipe_mmif (Boot baut Page-Tables, mret -> S-Mode auf
// virtuelle PC, S-Code, ecall-Trap, A-Bit) – ABER der Bus friert die Pipeline
// ueber `mem_wait` mit PSEUDO-ZUFAELLIGER Latenz ein. Der Speicher ist ein
// getakteter Lese-BRAM, der JEDEN Takt liest: weil der Kern waehrend mem_wait
// ALLE Adress-/Zustandsregister haelt, bleibt die praesentierte Adresse stabil,
// und imem_rdata/dmem_rdata sind beim Freigabetakt (mem_wait=0) gueltig – genau
// der Bus-Vertrag. Bestehen die SELBEN Pruefungen wie bei 1-Takt-Latenz, ist
// bewiesen: der Pipeline-Freeze haelt JEDES Register korrekt an (Fetch, Load,
// Store, PTW-Walk, Trap) und die variable Latenz ist transparent.
`timescale 1ns/1ps
module tb_pipe_wait;
    reg clk=0, rstn=0;
    wire [31:0] imem_addr, dmem_addr, dmem_wdata; wire [3:0] dmem_wstrb;
    reg  [31:0] imem_rdata, dmem_rdata; wire [31:0] dbg_wb;

    // --- Pseudo-zufaelliger Bus-Wait (registriert -> stabil zwischen Flanken) ---
    // Seed + Stall-Schwelle per +SEED=/+THR= ueberschreibbar (Default: Seed, 50 %).
    reg [15:0] lfsr = 16'hACE1;
    integer    thr  = 4;   // Stall wenn lfsr[2:0] < thr (0..8 -> 0..100 %)
    reg        mem_wait = 1'b0;
    integer    seed_arg;
    initial begin
      if ($value$plusargs("SEED=%d", seed_arg)) lfsr = seed_arg[15:0] | 16'h1;
      if ($value$plusargs("THR=%d",  thr));
    end
    always @(posedge clk) begin
      lfsr <= {lfsr[14:0], lfsr[15]^lfsr[13]^lfsr[12]^lfsr[10]};
      mem_wait <= rstn && (lfsr[2:0] < thr[3:0]);
    end

    rv32ima_mmu_pipe dut(.clk(clk),.rstn(rstn),
        .imem_addr(imem_addr),.imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr),.dmem_wdata(dmem_wdata),.dmem_wstrb(dmem_wstrb),
        .dmem_rdata(dmem_rdata),.irq_timer(1'b0),.irq_soft(1'b0),.irq_ext(1'b0),
        .mem_wait(mem_wait),.dbg_wb(dbg_wb));

    // EIN gemeinsamer Speicher (8192 Worte), Index addr[14:2] – wie tb_pipe_mmif.
    reg [31:0] mem [0:8191]; integer i;
    initial begin
      for (i=0;i<8192;i=i+1) mem[i]=32'h00000013;
      mem[ 0]=32'h000010b7; mem[ 1]=32'h80108093; mem[ 2]=32'h00001137;
      mem[ 3]=32'h00410113; mem[ 4]=32'h00112023; mem[ 5]=32'h000010b7;
      mem[ 6]=32'hc0b08093; mem[ 7]=32'h00002137; mem[ 8]=32'h00410113;
      mem[ 9]=32'h00112023; mem[10]=32'h000031b7; mem[11]=32'h00018193;
      mem[12]=32'h0000c0b7; mem[13]=32'h2b708093; mem[14]=32'h0011a023;
      mem[15]=32'heef280b7; mem[16]=32'h29308093; mem[17]=32'h0011a223;
      mem[18]=32'h000000b7; mem[19]=32'h07308093; mem[20]=32'h0011a423;
      mem[21]=32'h000000b7; mem[22]=32'h08c08093; mem[23]=32'h30509073;
      mem[24]=32'h800000b7; mem[25]=32'h00108093; mem[26]=32'h18009073;
      mem[27]=32'h000010b7; mem[28]=32'h80008093; mem[29]=32'h30009073;
      mem[30]=32'h004010b7; mem[31]=32'h00008093; mem[32]=32'h34109073;
      mem[33]=32'h30200073; mem[34]=32'h0000006f; mem[35]=32'h34202a73;
      mem[36]=32'h34102af3; mem[37]=32'h00006b37; mem[38]=32'h00db0b13;
      mem[39]=32'h0000006f;
    end

    // Getakteter Lese-BRAM mit Wait-States: das Ausgangsregister haelt waehrend
    // mem_wait (Clock-Enable = !mem_wait). So laufen Speicher UND Kern im
    // Gleichtakt -> imem_rdata/dmem_rdata sind beim Freigabetakt gueltig zur
    // (eingefrorenen) Adresse. Genau das macht ein synchroner Wait-State.
    always @(posedge clk) if (!mem_wait) imem_rdata <= mem[imem_addr[14:2]];
    wire [12:0] dwi = dmem_addr[14:2];
    always @(posedge clk) if (!mem_wait) begin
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
    task chkm(input [31:0] a, input [31:0] exp, input [127:0] n);
      begin
        if (mem[a[14:2]]!==exp) begin
          $display("FAIL %0s mem[0x%0x]=0x%08x, erwartet 0x%08x", n, a, mem[a[14:2]], exp); errors=errors+1;
        end else $display("ok   %0s mem[0x%0x]=0x%08x", n, a, mem[a[14:2]]);
      end
    endtask
    initial begin
      repeat(3) @(posedge clk); rstn=1;
      // Grosszuegig dimensioniert, damit auch hohe Stall-Raten (bis ~87 %) das
      // Programm bis zum Ende bringen (Fortschritt nur in Freigabetakten):
      repeat(6000) @(posedge clk);
      $display("---- Ergebnis: variable Bus-Latenz (mem_wait-Freeze) ----");
      chkr(5,  32'h0000BEEF, "S-Code lief");
      chkr(20, 32'd9,        "ecall from S");
      chkr(21, 32'h00401008, "mepc=VA ecall");
      chkr(22, 32'h0000600D, "Handler-Marke");
      chkm(32'h2004, 32'h00000C4B, "Code-PTE A ");
      if (errors==0) $display("\n==> ALLE TESTS BESTANDEN");
      else           $display("\n==> %0d FEHLER", errors);
      $finish;
    end
endmodule
