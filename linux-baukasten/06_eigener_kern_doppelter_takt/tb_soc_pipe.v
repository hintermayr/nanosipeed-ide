// tb_soc_pipe.v – SoC-Integrationstest: Pipeline-Kern + Ein-Port-Adapter am
// ECHTEN clint.v, mit Timer-Interrupt. Programm: CLINT mtimecmp klein setzen,
// MTIE+MIE an, auf Handler warten (s0=1), dann 0x600D an die Konsole schreiben.
// Beweist Adapter + Kern + reale Peripherie + Timer-IRQ ueber den SoC-Handshake.
`timescale 1ns/1ps
module tb_soc_pipe;
    reg clk=0, resetn=0;
    wire [31:0] con_last;

    soc_pipe_top u_top(.clk(clk), .resetn(resetn), .ext_src(1'b0), .con_last(con_last));

    initial $readmemh("clint_prog.hex", u_top.bram);   // erzeugt von asm_clint.py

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
      repeat(8000) @(posedge clk);
      $display("---- Ergebnis: SoC (Pipeline-Kern + Adapter + echtes CLINT, Timer-IRQ) ----");
      chkr(8,  32'd1,        "s0: Timer-Handler lief");   // x8 = s0
      if (con_last !== 32'h0000600D) begin
        $display("FAIL Konsole con_last=0x%08x, erwartet 0x0000600D", con_last); errors=errors+1;
      end else $display("ok   Konsole con_last=0x%08x", con_last);
      if (errors==0) $display("\n==> ALLE TESTS BESTANDEN");
      else           $display("\n==> %0d FEHLER", errors);
      $finish;
    end
endmodule
