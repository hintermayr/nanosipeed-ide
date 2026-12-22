// tb_soc_sdram.v – SoC-Integrationstest: SDRAM-Bereich ueber L1-Cache.
// Pipeline-Kern + Ein-Port-Adapter + echtes l1cache.v + SDRAM-Stub. Bootstrap
// im BRAM springt nach SDRAM 0x80000000; dort: Invalidate-on-Write-Pruefung,
// Fetch-Caching ueber eine Schleife, Ergebnis an die Konsole.
`timescale 1ns/1ps
module tb_soc_sdram;
    reg clk=0, resetn=0;
    wire [31:0] con_last;

    soc_pipe_top u_top(.clk(clk), .resetn(resetn), .ext_src(1'b0), .con_last(con_last));
    initial begin
        $readmemh("boot_sdram.hex", u_top.bram);
        $readmemh("prog_sdram.hex", u_top.g_stub.u_sdram.smem);
    end

    always #5 clk=~clk;
    integer errors=0;
    initial begin
      repeat(3) @(posedge clk); resetn=1;
      repeat(6000) @(posedge clk);
      $display("---- Ergebnis: SoC (Pipeline-Kern + Adapter + L1-Cache + SDRAM) ----");
      // t2 (x7) muss nach Invalidate-on-Write 0x1234 sein, nicht 0xAAAA:
      if (u_top.u_core.regs[7] !== 32'h00001234) begin
        $display("FAIL Invalidate-on-Write t2=0x%08x, erwartet 0x00001234", u_top.u_core.regs[7]); errors=errors+1;
      end else $display("ok   Invalidate-on-Write t2=0x%08x", u_top.u_core.regs[7]);
      // Konsole = 0x1234 + (1+..+10=55) = 0x126B (Fetch-Caching + Arithmetik):
      if (con_last !== 32'h0000126B) begin
        $display("FAIL Konsole con_last=0x%08x, erwartet 0x0000126B", con_last); errors=errors+1;
      end else $display("ok   Konsole con_last=0x%08x (0x1234+55)", con_last);
      if (errors==0) $display("\n==> ALLE TESTS BESTANDEN");
      else           $display("\n==> %0d FEHLER", errors);
      $finish;
    end
endmodule
