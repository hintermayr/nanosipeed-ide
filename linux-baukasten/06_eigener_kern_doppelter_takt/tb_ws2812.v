// tb_ws2812 - selbstpruefende Sim fuer ws2812_mmio.
// Schreibt 4 Pixel ueber das MMIO-Interface, startet die Uebertragung und
// DEKODIERT die serielle dout-Leitung zurueck (High-Dauer je Bit -> 0/1,
// je 24 Bit ein Pixel). Vergleicht die dekodierten Pixel mit den geschriebenen
// und prueft, dass busy waehrend der Uebertragung 1 und danach 0 ist sowie dass
// am Ende eine Reset-Luecke (lange Low-Phase) kommt.
`timescale 1ns/1ps
`default_nettype none

module tb_ws2812;
    reg clk = 0, resetn = 0;
    reg        wen = 0, ren = 0;
    reg [31:0] addr = 0, wdata = 0;
    wire [31:0] rdata;
    wire        dout;

    // Kleine Timing-Werte -> schnelle Sim. Threshold = (3+6+1)/2 = 5.
    localparam T0H=3, T1H=6, TBIT=9, TRST=20, THR=5;

    ws2812_mmio #(.NLEDS(8), .T0H(T0H), .T1H(T1H), .TBIT(TBIT), .TRST(TRST)) dut (
        .clk(clk), .resetn(resetn), .wen(wen), .ren(ren),
        .addr(addr), .wdata(wdata), .rdata(rdata), .dout(dout));

    always #5 clk = ~clk;   // 100 MHz Sim-Takt

    // ---- Bus-Schreibtask (ein-Takt-Puls, wie sc_access) ----
    task wr(input [7:0] off, input [31:0] val);
    begin
        @(posedge clk); #1; addr = {24'b0, off}; wdata = val; wen = 1;
        @(posedge clk); #1; wen = 0;
    end endtask

    // ---- Referenzpixel ----
    reg [23:0] want [0:3];
    integer    ei;

    // ---- Decoder: High-Runs auf dout zaehlen -> Bits -> 24-Bit-Pixel ----
    reg        prev = 0;
    integer    runlen = 0;
    reg [23:0] acc = 0;
    integer    nbits = 0;
    integer    npix = 0;
    reg [23:0] got [0:7];
    integer    lowrun = 0, maxlow = 0;
    reg        started = 0;         // erst ab der 1. steigenden Flanke messen

    always @(posedge clk) begin
        if (dout) begin
            started = 1;
            runlen = runlen + 1;
            lowrun = 0;
        end else begin
            // Low-Phasen erst NACH dem ersten Bit zaehlen (Leerlauf davor ignorieren).
            // So misst maxlow die Inter-Bit-Luecken UND die abschliessende Latch-Luecke.
            if (started) begin
                lowrun = lowrun + 1;
                if (lowrun > maxlow) maxlow = lowrun;
            end
            if (prev && !dout) begin
                // fallende Flanke -> ein Bit abgeschlossen
                acc = (acc << 1) | ((runlen >= THR) ? 24'd1 : 24'd0);
                runlen = 0;
                nbits = nbits + 1;
                if (nbits == 24) begin
                    got[npix] = acc; npix = npix + 1;
                    acc = 0; nbits = 0;
                end
            end
        end
        prev = dout;
    end

    integer errors = 0, k;
    initial begin
        want[0] = 24'hFF0000;
        want[1] = 24'h00FF00;
        want[2] = 24'h0000FF;
        want[3] = 24'h8A3C17;

        repeat (4) @(posedge clk); #1; resetn = 1;

        // Pixel schreiben (idx laeuft automatisch mit, 0x00)
        for (ei = 0; ei < 4; ei = ei + 1) wr(8'h00, {8'b0, want[ei]});
        wr(8'h10, 32'd4);          // COUNT = 4
        // Rueckleseregister pruefen
        @(posedge clk); #1; addr = 8'h14; ren = 1; @(posedge clk); #1; ren = 0;
        if (rdata[3:0] != 4'd4) begin
            $display("FEHLER: COUNT-Ruecklese = %0d (erwartet 4)", rdata[3:0]); errors = errors + 1;
        end

        wr(8'h08, 32'd1);          // START
        // busy muss jetzt 1 sein
        @(posedge clk); #1; addr = 8'h0C; ren = 1; @(posedge clk); #1; ren = 0;
        if (rdata[0] !== 1'b1) begin
            $display("FEHLER: busy nach START = %b (erwartet 1)", rdata[0]); errors = errors + 1;
        end

        // warten bis fertig (genug Takte fuer 4*24 Bit * TBIT + Reset)
        repeat (4*24*TBIT + TRST + 200) @(posedge clk);

        addr = 8'h0C; ren = 1; @(posedge clk); #1; ren = 0;
        if (rdata[0] !== 1'b0) begin
            $display("FEHLER: busy nach Ende = %b (erwartet 0)", rdata[0]); errors = errors + 1;
        end

        // Dekodierergebnis pruefen
        if (npix != 4) begin
            $display("FEHLER: %0d Pixel dekodiert (erwartet 4)", npix); errors = errors + 1;
        end
        for (k = 0; k < 4 && k < npix; k = k + 1) begin
            if (got[k] !== want[k]) begin
                $display("FEHLER: Pixel %0d = %06h (erwartet %06h)", k, got[k], want[k]);
                errors = errors + 1;
            end else
                $display("  OK Pixel %0d = %06h", k, got[k]);
        end
        // Reset-Luecke muss die laengste Low-Phase sein (>= TRST, > TBIT-Luecken)
        if (maxlow < TRST) begin
            $display("FEHLER: laengste Low-Phase %0d < TRST %0d", maxlow, TRST); errors = errors + 1;
        end else
            $display("  OK Reset-Luecke = %0d Takte (>= %0d)", maxlow, TRST);

        if (errors == 0) $display("\n=== TB_WS2812: ALLE TESTS BESTANDEN ===");
        else             $display("\n=== TB_WS2812: %0d FEHLER ===", errors);
        $finish;
    end

    initial begin #2000000 $display("FEHLER: Timeout"); $finish; end
endmodule
`default_nettype wire
