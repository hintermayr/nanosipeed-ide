// tb_soc_rsdram.v – wie tb_soc_sdram, aber mit dem ECHTEN sdram32-Controller +
// sdram32_model statt des Stubs (REAL_SDRAM=1). Beweist, dass der L1-Cache am
// Ein-Port-Adapter den REALEN SDRAM-Controller-Handshake korrekt bedient
// (ACTIVE/READ/WRITE/Auto-Precharge/Refresh), inkl. der Gap-Regel.
`timescale 1ns/1ps
module tb_soc_rsdram;
    reg clk=0, resetn=0;
    wire [31:0] con_last;

    soc_pipe_top #(.REAL_SDRAM(1)) u_top(.clk(clk), .resetn(resetn), .ext_src(1'b0), .con_last(con_last));
    initial begin
        $readmemh("boot_sdram.hex", u_top.bram);
        $readmemh("prog_sdram.hex", u_top.g_rsdram.u_sdmodel.mem);  // Programm ins DRAM-Modell
    end

    always #5 clk=~clk;
    integer errors=0;
    initial begin
      repeat(3) @(posedge clk); resetn=1;
      repeat(20000) @(posedge clk);   // echter Controller: Init + Refresh + mehr Latenz
      $display("---- Ergebnis: SoC (Kern + Adapter + L1 + ECHTER sdram32 + Modell) ----");
      if (u_top.u_core.regs[7] !== 32'h00001234) begin
        $display("FAIL Invalidate-on-Write t2=0x%08x, erwartet 0x00001234", u_top.u_core.regs[7]); errors=errors+1;
      end else $display("ok   Invalidate-on-Write t2=0x%08x", u_top.u_core.regs[7]);
      if (con_last !== 32'h0000126B) begin
        $display("FAIL Konsole con_last=0x%08x, erwartet 0x0000126B", con_last); errors=errors+1;
      end else $display("ok   Konsole con_last=0x%08x (0x1234+55)", con_last);
      if (errors==0) $display("\n==> ALLE TESTS BESTANDEN");
      else           $display("\n==> %0d FEHLER", errors);
      $finish;
    end
endmodule
