`timescale 1ns/1ps
`default_nettype none
// tb_ecat.v – EtherCAT-ESC-Grundgeruest: FPWR schreibt 4 Byte, FPRD liest sie zurueck.
module tb_ecat;
    reg clk=0; always #5 clk=~clk;
    reg resetn=0;
    reg in_valid=0; reg [7:0] in_byte=0;
    wire out_valid; wire [7:0] out_byte; wire [15:0] wkc; wire done;
    reg [7:0] dbg_addr=0; wire [7:0] dbg_data;

    ecat_esc dut(.clk(clk),.resetn(resetn),.in_valid(in_valid),.in_byte(in_byte),
                 .out_valid(out_valid),.out_byte(out_byte),.wkc(wkc),.done(done),
                 .dbg_addr(dbg_addr),.dbg_data(dbg_data));

    reg [7:0] rd [0:3]; integer rdi=0;
    always @(posedge clk) if (out_valid) begin rd[rdi]<=out_byte; rdi<=rdi+1; end

    task send(input [7:0] b);
      begin @(posedge clk); in_valid<=1; in_byte<=b; @(posedge clk); in_valid<=0; @(posedge clk); end
    endtask

    integer pass=0;
    initial begin
        repeat(6) @(posedge clk); resetn<=1; repeat(2) @(posedge clk);
        // --- FPWR: Cmd=0x05, ADO=0x10, Len=4, Daten DE AD BE EF ---
        send(8'h05); send(8'h00); send(8'h00); send(8'h00); send(8'h10); send(8'h00);
        send(8'h04); send(8'h00); send(8'h00); send(8'h00);
        send(8'hDE); send(8'hAD); send(8'hBE); send(8'hEF);
        repeat(4) @(posedge clk);
        // RAM pruefen
        dbg_addr<=8'h10; @(posedge clk); @(posedge clk);
        if (dbg_data==8'hDE) pass=pass+1; $display("ram[0x10]=%02x (DE) wkc=%0d", dbg_data, wkc);
        // --- FPRD: Cmd=0x04, ADO=0x10, Len=4 (4 Dummy-Daten) ---
        rdi=0;
        send(8'h04); send(8'h00); send(8'h00); send(8'h00); send(8'h10); send(8'h00);
        send(8'h04); send(8'h00); send(8'h00); send(8'h00);
        send(8'h00); send(8'h00); send(8'h00); send(8'h00);
        repeat(4) @(posedge clk);
        $display("Antwortstrom: %02x %02x %02x %02x", rd[0],rd[1],rd[2],rd[3]);
        if (rd[0]==8'hDE && rd[1]==8'hAD && rd[2]==8'hBE && rd[3]==8'hEF) pass=pass+1;
        if (wkc==16'd2) pass=pass+1;
        $display("WKC=%0d (erwartet 2)", wkc);
        if (pass==3) $display("ECAT PASS 3/3"); else $display("ECAT FAIL %0d/3", pass);
        $finish;
    end
    initial begin #200000; $display("TIMEOUT"); $finish; end
endmodule
