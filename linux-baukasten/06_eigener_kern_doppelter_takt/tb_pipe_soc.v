// tb_pipe_soc.v – Integrationstest: Kern + Ein-Port-Bus-Adapter + Slave mit
// VARIABLER Latenz auf EINEM gemeinsamen valid/ready-Port.
//
// Gleiches MMU-Programm wie tb_pipe_mmif (Boot baut Page-Tables -> mret ->
// S-Mode auf virtuelle PC -> Loads/Stores/PTW-Walks -> ecall-Trap -> A-Bit),
// aber Fetch UND Daten teilen sich EINEN physischen Bus, den der Slave mit
// pseudo-zufaelliger Wartezeit (1..8 Takte) bedient. Bestehen dieselben
// Pruefungen, ist die Ein-Port-Serialisierung + der mem_wait-Freeze korrekt.
`timescale 1ns/1ps
module tb_pipe_soc;
    reg clk=0, rstn=0;

    // Kern <-> Adapter
    wire [31:0] imem_addr, dmem_addr, dmem_wdata; wire [3:0] dmem_wstrb;
    wire        imem_valid, dmem_valid, amo_hold;
    wire [31:0] imem_rdata, dmem_rdata; wire mem_wait; wire [31:0] dbg_wb;

    // Adapter <-> Slave (EIN Port)
    wire        bus_valid, bus_ready; wire [31:0] bus_addr, bus_wdata, bus_rdata;
    wire [3:0]  bus_wstrb;

    rv32ima_mmu_pipe dut(.clk(clk),.rstn(rstn),
        .imem_addr(imem_addr),.imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr),.dmem_wdata(dmem_wdata),.dmem_wstrb(dmem_wstrb),
        .dmem_rdata(dmem_rdata),.irq_timer(1'b0),.irq_soft(1'b0),.irq_ext(1'b0),
        .mem_wait(mem_wait),.imem_valid(imem_valid),.dmem_valid(dmem_valid),
        .amo_hold(amo_hold),.dbg_wb(dbg_wb));

    soc_pipe_busadapter adap(.clk(clk),.rstn(rstn),
        .imem_addr(imem_addr),.imem_valid(imem_valid),.imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr),.dmem_wdata(dmem_wdata),.dmem_wstrb(dmem_wstrb),
        .dmem_valid(dmem_valid),.dmem_rdata(dmem_rdata),.mem_wait(mem_wait),
        .bus_valid(bus_valid),.bus_addr(bus_addr),.bus_wdata(bus_wdata),
        .bus_wstrb(bus_wstrb),.bus_ready(bus_ready),.bus_rdata(bus_rdata));

    // ---- Ein-Port-Slave mit variabler Latenz (registrierter Lesespeicher) ----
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

    wire [12:0] bwi = bus_addr[14:2];
    reg        serving = 1'b0;
    reg [2:0]  wcnt = 3'd0;
    reg [15:0] lfsr = 16'hBEEF;
    integer    seed_arg;
    initial if ($value$plusargs("SEED=%d", seed_arg)) lfsr = seed_arg[15:0] | 16'h1;

    always @(posedge clk) begin
      lfsr <= {lfsr[14:0], ^(lfsr & 16'hB400)};
      if (!rstn) begin serving<=1'b0; wcnt<=3'd0; end
      else if (!serving && bus_valid) begin serving<=1'b1; wcnt<=lfsr[2:0]; end
      else if (serving) begin
        if (wcnt==3'd0) serving<=1'b0; else wcnt<=wcnt-3'd1;
      end
    end
    assign bus_ready = serving && (wcnt==3'd0);
    assign bus_rdata = mem[bwi];
    always @(posedge clk) if (bus_ready) begin
      if (bus_wstrb[0]) mem[bwi][ 7: 0]<=bus_wdata[ 7: 0];
      if (bus_wstrb[1]) mem[bwi][15: 8]<=bus_wdata[15: 8];
      if (bus_wstrb[2]) mem[bwi][23:16]<=bus_wdata[23:16];
      if (bus_wstrb[3]) mem[bwi][31:24]<=bus_wdata[31:24];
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
      // Ein Port + variable Latenz -> viele Takte pro Befehl:
      repeat(30000) @(posedge clk);
      $display("---- Ergebnis: Ein-Port-Bus-Adapter (variable Latenz) ----");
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
