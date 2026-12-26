// tb_soc_plic.v – SoC-Integrationstest: externer Interrupt ueber das ECHTE
// plic.v. Pipeline-Kern + Ein-Port-Adapter. ext_src wird nach dem Boot aktiv,
// PLIC meldet meip -> irq_ext; Handler claimt (LOAD von MMIO), setzt s0=1,
// completet, mret. Danach Magic 0x600D an die Konsole.
`timescale 1ns/1ps
module tb_soc_plic;
    reg clk=0, resetn=0, ext_src=0;
    wire [31:0] con_last;

    soc_pipe_top u_top(.clk(clk), .resetn(resetn), .ext_src(ext_src), .con_last(con_last));
    initial $readmemh("clint_prog_plic.hex", u_top.bram);

    always #5 clk=~clk;
    integer errors=0;
    task chkr(input [4:0] r, input [31:0] exp, input [127:0] n);
      begin
        if (u_top.u_core.regs[r]!==exp) begin
          $display("FAIL %0s x%0d=0x%08x, erwartet 0x%08x", n, r, u_top.u_core.regs[r], exp); errors=errors+1;
        end else $display("ok   %0s x%0d=0x%08x", n, r, u_top.u_core.regs[r]);
      end
    endtask
    initial begin
      repeat(3) @(posedge clk); resetn=1;
      repeat(400) @(posedge clk);   // Boot/PLIC-Setup laufen lassen
      ext_src = 1'b1;               // externe Quelle feuert (steigende Flanke -> pending)
      repeat(4000) @(posedge clk);
      $display("---- Ergebnis: SoC (Pipeline-Kern + Adapter + echtes PLIC, externer IRQ) ----");
      chkr(8,  32'd1,        "s0: Ext-Handler lief");   // x8 = s0
      chkr(28, 32'd1,        "t3: PLIC-Claim-ID=1");    // x28 = t3 (geclaimte Quelle)
      if (con_last !== 32'h0000600D) begin
        $display("FAIL Konsole con_last=0x%08x, erwartet 0x0000600D", con_last); errors=errors+1;
      end else $display("ok   Konsole con_last=0x%08x", con_last);
      if (errors==0) $display("\n==> ALLE TESTS BESTANDEN");
      else           $display("\n==> %0d FEHLER", errors);
      $finish;
    end
endmodule
