// tb_uart2 - Sim-Verifikation der zweiten UART (uart2_mmio) im Loopback.
// TX-Leitung ist direkt auf RX zurueckgefuehrt: geschriebene Bytes laufen durch
// den echten Serialisierer, werden empfangen, in die FIFO gelegt und wieder
// ausgelesen. Prueft 8-Bit-Sauberkeit (0x00/0xFF/0xAA) und FIFO-Reihenfolge.
`timescale 1ns/1ps
`default_nettype none

module tb_uart2;
    reg clk = 1'b0; always #5 clk = ~clk;     // 100 MHz
    reg resetn = 1'b0;

    reg         wen = 1'b0, ren = 1'b0;
    reg  [31:0] addr = 0, wdata = 0;
    wire [31:0] rdata;
    wire        line;                           // Loopback-Draht TX->RX

    // kleiner DIVISOR fuer schnelle Sim
    uart2_mmio #(.DIVISOR(16)) dut (
        .clk(clk), .resetn(resetn), .wen(wen), .ren(ren),
        .addr(addr), .wdata(wdata), .rdata(rdata),
        .uart_txd(line), .uart_rxd(line));

    integer errors = 0;
    integer i;

    // Bus-Helfer -------------------------------------------------------------
    task bus_write(input [31:0] a, input [31:0] d);
        begin
            @(posedge clk); #1; addr = a; wdata = d; wen = 1'b1;
            @(posedge clk); #1; wen = 1'b0;
        end
    endtask

    task bus_read(input [31:0] a, output [31:0] d);
        begin
            @(posedge clk); #1; addr = a; ren = 1'b1;
            #1; d = rdata;             // #1 = Kombinatorik einschwingen; Wert VOR Pop-Flanke
            @(posedge clk); #1; ren = 1'b0;
        end
    endtask

    // warte bis tx_busy==0 (STAT bit0)
    task wait_tx_idle;
        reg [31:0] s; integer g;
        begin
            g = 0;
            s = 32'h1;
            while (s[0] && g < 100000) begin
                bus_read(32'h0C, s); g = g + 1;
            end
            if (g >= 100000) begin $display("  TIMEOUT: tx nie idle"); errors=errors+1; end
        end
    endtask

    // warte bis rx_has==1 (STAT bit1)
    task wait_rx_has;
        reg [31:0] s; integer g;
        begin
            g = 0; s = 32'h0;
            while (!s[1] && g < 100000) begin
                bus_read(32'h0C, s); g = g + 1;
            end
            if (g >= 100000) begin $display("  TIMEOUT: kein RX-Byte"); errors=errors+1; end
        end
    endtask

    task send_recv_check(input [7:0] b);
        reg [31:0] got;
        begin
            wait_tx_idle;
            bus_write(32'h08, {24'b0, b});
            wait_rx_has;
            bus_read(32'h14, got);
            if (got[7:0] !== b) begin
                $display("  FEHLER: gesendet %02x empfangen %02x", b, got[7:0]);
                errors = errors + 1;
            end else
                $display("  ok: byte %02x korrekt durchgereicht", b);
        end
    endtask

    // Register fuer FIFO-Reihenfolge-Test
    reg [7:0] seq [0:3];
    reg [31:0] got;

    initial begin
        repeat (4) @(posedge clk);
        resetn = 1'b1;
        repeat (4) @(posedge clk);

        $display("== UART2 Loopback: Einzelbytes (8-Bit-Sauberkeit) ==");
        send_recv_check(8'h41);   // 'A'
        send_recv_check(8'h55);   // 0101_0101
        send_recv_check(8'hAA);   // 1010_1010
        send_recv_check(8'h00);   // alle 0
        send_recv_check(8'hFF);   // alle 1
        send_recv_check(8'h7E);

        $display("== UART2 FIFO-Reihenfolge: 4 Bytes hintereinander ==");
        seq[0]=8'h11; seq[1]=8'h22; seq[2]=8'h33; seq[3]=8'h44;
        for (i = 0; i < 4; i = i + 1) begin
            wait_tx_idle;
            bus_write(32'h08, {24'b0, seq[i]});
        end
        // kurze Pause, damit das letzte Byte sicher empfangen ist
        wait_tx_idle;
        repeat (40*16) @(posedge clk);
        for (i = 0; i < 4; i = i + 1) begin
            wait_rx_has;
            bus_read(32'h14, got);
            if (got[7:0] !== seq[i]) begin
                $display("  FEHLER: Pos %0d erwartet %02x bekam %02x", i, seq[i], got[7:0]);
                errors = errors + 1;
            end else
                $display("  ok: Pos %0d = %02x", i, got[7:0]);
        end

        // FIFO muss jetzt leer sein
        bus_read(32'h0C, got);
        if (got[1]) begin $display("  FEHLER: FIFO nicht leer nach Drain"); errors=errors+1; end
        else $display("  ok: FIFO leer nach Drain");

        $display("");
        if (errors == 0) $display("UART2-SIM: BESTANDEN (alle Pruefungen gruen)");
        else             $display("UART2-SIM: FEHLER (%0d)", errors);
        $finish;
    end

    // globaler Timeout-Waechter
    initial begin
        #5_000_000;
        $display("UART2-SIM: GLOBALER TIMEOUT"); $finish;
    end
endmodule
`default_nettype wire
