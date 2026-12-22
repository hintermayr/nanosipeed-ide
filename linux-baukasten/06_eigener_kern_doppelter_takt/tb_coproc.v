// tb_coproc.v - Selbsttest fuer den Co-Prozessor. Das Testbench spielt die
// HAUPT-CPU: es fuellt den Eingabepuffer (SH-IN), gibt dem 2. Kern einen Befehl
// (CMD + ARG), wartet auf done und prueft das Ergebnis. Zwei Befehle:
//   CMD 0  Summe von N Woertern  -> Mailbox-RESULT (via shared RAM)
//   CMD 1  SHA-256 ueber N Bytes -> 8-Wort-Digest im Ausgabepuffer (SH-OUT),
//          verglichen mit den NIST-Testvektoren. Das ist echtes Krypto-Offloading
//          auf den zweiten rv32i-Kern.
`timescale 1ns/1ps
`default_nettype none

module tb_coproc;
    reg clk = 0; always #5 clk = ~clk;
    reg resetn = 0;

    reg         host_start = 0;
    reg  [31:0] host_arg = 0, host_cmd = 0;
    wire        host_busy, host_done;
    wire [31:0] host_result;
    reg         host_in_we = 0;
    reg  [7:0]  host_in_addr = 0;
    reg  [31:0] host_in_wdata = 0;
    reg  [5:0]  host_out_addr = 0;
    wire [31:0] host_out_rdata;

    coproc #(.FW("coproc_fw.hex")) dut (
        .clk(clk), .resetn(resetn),
        .host_start(host_start), .host_arg(host_arg), .host_cmd(host_cmd),
        .host_busy(host_busy), .host_done(host_done), .host_result(host_result),
        .host_in_we(host_in_we), .host_in_addr(host_in_addr), .host_in_wdata(host_in_wdata),
        .host_out_addr(host_out_addr), .host_out_rdata(host_out_rdata)
    );

    integer pass = 0, total = 0;
    integer i, j, idx;
    reg [31:0] word, got;
    reg [7:0]  bt;

    // ein Wort in den Eingabepuffer schreiben (Stimulus auf Negedge -> kein Scheduler-Race)
    task in_word(input [7:0] a, input [31:0] v);
        begin
            @(negedge clk); host_in_we = 1; host_in_addr = a; host_in_wdata = v;
            @(negedge clk); host_in_we = 0;
        end
    endtask

    // Nachricht (nbytes Bytes, erstes Zeichen im MSB von s) in SH-IN packen (little-endian)
    task load_msg(input integer nbytes, input [447:0] s);
        begin
            for (i = 0; i * 4 < nbytes; i = i + 1) begin
                word = 0;
                for (j = 0; j < 4; j = j + 1) begin
                    idx = i * 4 + j;
                    bt  = (idx < nbytes) ? s[447 - 8*idx -: 8] : 8'h00;
                    word = word | (bt << (8*j));
                end
                in_word(i[7:0], word);
            end
        end
    endtask

    // Auftrag starten und auf done warten
    task start_job(input [31:0] cmd, input [31:0] arg);
        integer guard;
        begin
            @(negedge clk); host_cmd = cmd; host_arg = arg; host_start = 1;
            @(negedge clk); host_start = 0;
            guard = 0;
            while (!host_done && guard < 4000000) begin @(posedge clk); guard = guard + 1; end
        end
    endtask

    // Summe-Test (CMD 0): Puffer 1..n, erwartet n*(n+1)/2
    task sum_test(input [31:0] n);
        reg [31:0] want;
        begin
            total = total + 1;
            want = (n*(n+1))/2;
            for (i = 0; i < n; i = i + 1) in_word(i[7:0], i + 1);
            start_job(0, n);
            if (host_done && host_result === want) begin
                $display("  [OK]     Summe Puffer[0..%0d] = %0d", n-1, host_result);
                pass = pass + 1;
            end else
                $display("  [FEHLER] Summe N=%0d: erwartet %0d, bekam %0d (done=%b)",
                         n, want, host_result, host_done);
        end
    endtask

    // SHA-256-Test (CMD 1): Nachricht s (nbytes), erwartet exp (8 Woerter big-endian)
    task sha_test(input [255:0] label, input integer nbytes, input [447:0] s, input [255:0] exp);
        integer k; reg ok;
        begin
            total = total + 1;
            load_msg(nbytes, s);
            start_job(1, nbytes);
            ok = host_done;
            for (k = 0; k < 8; k = k + 1) begin
                host_out_addr = k[5:0];
                @(posedge clk); @(posedge clk);        // Block-RAM-Leselatenz
                got = host_out_rdata;
                if (got !== exp[255 - 32*k -: 32]) ok = 0;
            end
            if (ok) begin
                $display("  [OK]     SHA-256(%0s) stimmt", label);
                pass = pass + 1;
            end else begin
                $display("  [FEHLER] SHA-256(%0s): Digest falsch (done=%b)", label, host_done);
                for (k = 0; k < 8; k = k + 1) begin
                    host_out_addr = k[5:0]; @(posedge clk); @(posedge clk);
                    $display("           h[%0d]=%08x erwartet %08x", k, host_out_rdata, exp[255 - 32*k -: 32]);
                end
            end
        end
    endtask

    initial begin
        repeat (4) @(posedge clk);
        resetn = 1;
        repeat (4) @(posedge clk);

        $display("== Co-Prozessor-Selbsttest (2. rv32i-Kern: Mailbox + shared RAM + SHA-256) ==");
        sum_test(10);
        sum_test(100);
        // NIST-Testvektoren
        sha_test("leer",   0, 448'h0,
                 256'he3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855);
        sha_test("abc",    3, {"abc", 424'h0},
                 256'hba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad);
        sha_test("56-Byte", 56, "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
                 256'h248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1);

        if (pass == total) $display("ALLE %0d/%0d Auftraege korrekt - Co-Prozessor (Summe + SHA-256) laeuft.", pass, total);
        else               $display("NUR %0d/%0d Auftraege korrekt.", pass, total);
        $finish;
    end

    initial begin #200000000; $display("--- Timeout ---"); $finish; end
endmodule
