// tb_coproc.v - Selbsttest fuer den Co-Prozessor. Das Testbench spielt die
// HAUPT-CPU: es FUELLT den Puffer im shared RAM mit 1..N, gibt dem Co-Prozessor den
// Auftrag (ARG=N), wartet auf done und prueft die Summe gegen N*(N+1)/2. Beweist,
// dass der zweite Kern unabhaengig laeuft, ueber die Mailbox signalisiert UND die
// Daten durch das gemeinsame RAM (shared memory) reisen - nicht nur ein Skalar.
`timescale 1ns/1ps
`default_nettype none

module tb_coproc;
    reg clk = 0; always #5 clk = ~clk;
    reg resetn = 0;

    reg         host_start = 0;
    reg  [31:0] host_arg = 0;
    wire        host_busy, host_done;
    wire [31:0] host_result;

    // Shared-RAM-Schreibport (Host fuellt den Eingabepuffer)
    reg         host_sh_we = 0;
    reg  [7:0]  host_sh_addr = 0;
    reg  [31:0] host_sh_wdata = 0;

    coproc #(.FW("coproc_fw.hex")) dut (
        .clk(clk), .resetn(resetn),
        .host_start(host_start), .host_arg(host_arg),
        .host_busy(host_busy), .host_done(host_done), .host_result(host_result),
        .host_sh_we(host_sh_we), .host_sh_addr(host_sh_addr), .host_sh_wdata(host_sh_wdata)
    );

    integer pass = 0, total = 0;
    integer i;

    // Puffer im shared RAM mit 1..n fuellen (Port B)
    task fill_buffer(input [31:0] n);
        begin
            // Stimulus auf der NEGATIVEN Flanke treiben -> steht an der Abtast-Posedge
            // stabil an (sonst Scheduler-Race Testbench<->always-Block).
            for (i = 0; i < n; i = i + 1) begin
                @(negedge clk); host_sh_we = 1; host_sh_addr = i[7:0]; host_sh_wdata = i + 1;
            end
            @(negedge clk); host_sh_we = 0;
        end
    endtask

    task run_job(input [31:0] n);
        reg [31:0] want;
        integer guard;
        begin
            want = (n*(n+1))/2;
            total = total + 1;
            fill_buffer(n);                 // Puffer ins shared RAM legen
            // Auftrag starten (1 Takt-Puls): ARG = Anzahl Woerter
            @(posedge clk); host_arg = n; host_start = 1;
            @(posedge clk); host_start = 0;
            // auf done warten (mit Notbremse)
            guard = 0;
            while (!host_done && guard < 2000000) begin @(posedge clk); guard = guard + 1; end
            if (host_done && host_result === want) begin
                $display("  [OK]     Summe Puffer[0..%0d] = %0d (via shared RAM)", n-1, host_result);
                pass = pass + 1;
            end else begin
                $display("  [FEHLER] Summe N=%0d: erwartet %0d, bekam %0d (done=%b, guard=%0d)",
                         n, want, host_result, host_done, guard);
            end
        end
    endtask

    initial begin
        repeat (4) @(posedge clk);
        resetn = 1;
        repeat (4) @(posedge clk);

        $display("== Co-Prozessor-Selbsttest (zweiter rv32i-Kern + Mailbox + shared RAM) ==");
        run_job(1);
        run_job(10);
        run_job(100);
        run_job(200);
        run_job(256);

        if (pass == total) $display("ALLE %0d/%0d Auftraege korrekt - Co-Prozessor + shared RAM laeuft.", pass, total);
        else               $display("NUR %0d/%0d Auftraege korrekt.", pass, total);
        $finish;
    end

    initial begin #50000000; $display("--- Timeout ---"); $finish; end
endmodule
