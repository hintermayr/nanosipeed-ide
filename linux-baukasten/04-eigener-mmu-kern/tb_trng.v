// tb_trng.v - Interface-Test fuer trng.v (mit `define SIM: LFSR statt Ring-Oszillator).
// Prueft die FSM/Register-Logik rund um die Entropie (NICHT die Entropie-Qualitaet,
// die nur am Silizium bewertbar ist): sammelt Woerter, holt sie per take ab, und
// bestaetigt, dass aufeinanderfolgende Woerter sich unterscheiden (LFSR-Strom).
// WICHTIG: take wird auf der NEGATIVEN Taktflanke getrieben (sonst iverilog-Race:
// Stimulus auf derselben posedge, die die DUT abtastet, geht verloren).
`timescale 1ns/1ps
`define SIM
module tb_trng;
    reg clk=0, resetn=0, take=0;
    wire [31:0] rnd; wire ready;
    integer pass=0, total=0;
    reg [31:0] w [0:3];
    integer got;

    trng dut(.clk(clk), .resetn(resetn), .take(take), .rnd(rnd), .ready(ready));
    always #5 clk = ~clk;

    task chk(input [255:0] name, input cond);
        begin
            total = total + 1;
            if (cond) begin pass = pass + 1; $display("  [OK]     %0s", name); end
            else      $display("  [FEHLER] %0s", name);
        end
    endtask

    integer timeout;
    initial begin
        repeat(4) @(posedge clk);
        resetn = 1;

        for (got = 0; got < 4; got = got + 1) begin
            timeout = 0;
            while (!ready && timeout < 40000) begin @(posedge clk); timeout = timeout + 1; end
            chk("Wort rechtzeitig fertig", ready);
            w[got] = rnd;
            @(negedge clk); take = 1; @(negedge clk); take = 0;   // abholen (negedge!)
        end

        chk("Wort 0 != Wort 1", w[0] !== w[1]);
        chk("Wort 1 != Wort 2", w[1] !== w[2]);
        chk("Wort 2 != Wort 3", w[2] !== w[3]);
        chk("kein Wort ist 0",  (w[0]|w[1]|w[2]|w[3]) !== 32'b0);

        if (pass==total) $display("ALLE %0d/%0d Tests bestanden", pass, total);
        else             $display("NUR %0d/%0d Tests bestanden", pass, total);
        $finish;
    end
endmodule
