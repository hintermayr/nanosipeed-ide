// tb_coproc.v - Selbsttest fuer den Co-Prozessor. Das Testbench spielt die
// HAUPT-CPU: es gibt dem Co-Prozessor mehrere Auftraege (Summe 1..N), wartet je
// auf done und prueft das Ergebnis gegen N*(N+1)/2. Beweist, dass der zweite Kern
// unabhaengig laeuft und ueber die Mailbox kommuniziert.
`timescale 1ns/1ps
`default_nettype none

module tb_coproc;
    reg clk = 0; always #5 clk = ~clk;
    reg resetn = 0;

    reg         host_start = 0;
    reg  [31:0] host_arg = 0;
    wire        host_busy, host_done;
    wire [31:0] host_result;

    coproc #(.FW("coproc_fw.hex")) dut (
        .clk(clk), .resetn(resetn),
        .host_start(host_start), .host_arg(host_arg),
        .host_busy(host_busy), .host_done(host_done), .host_result(host_result)
    );

    integer pass = 0, total = 0;
    integer k;

    task run_job(input [31:0] n);
        reg [31:0] want;
        integer guard;
        begin
            want = (n*(n+1))/2;
            total = total + 1;
            // Auftrag starten (1 Takt-Puls)
            @(posedge clk); host_arg = n; host_start = 1;
            @(posedge clk); host_start = 0;
            // auf done warten (mit Notbremse)
            guard = 0;
            while (!host_done && guard < 2000000) begin @(posedge clk); guard = guard + 1; end
            if (host_done && host_result === want) begin
                $display("  [OK]     Summe 1..%0d = %0d", n, host_result);
                pass = pass + 1;
            end else begin
                $display("  [FEHLER] Summe 1..%0d: erwartet %0d, bekam %0d (done=%b, guard=%0d)",
                         n, want, host_result, host_done, guard);
            end
        end
    endtask

    initial begin
        repeat (4) @(posedge clk);
        resetn = 1;
        repeat (4) @(posedge clk);

        $display("== Co-Prozessor-Selbsttest (zweiter rv32i-Kern + Mailbox) ==");
        run_job(1);
        run_job(10);
        run_job(100);
        run_job(1000);
        run_job(12345);

        if (pass == total) $display("ALLE %0d/%0d Auftraege korrekt - Co-Prozessor laeuft.", pass, total);
        else               $display("NUR %0d/%0d Auftraege korrekt.", pass, total);
        $finish;
    end

    initial begin #50000000; $display("--- Timeout ---"); $finish; end
endmodule
