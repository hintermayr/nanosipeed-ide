// coproc_soc.v - memory-mapped Anbindung des Co-Prozessors an den Haupt-SoC-Bus.
// Die Haupt-CPU (Linux) spricht den zweiten Kern ueber die Basis 0x0200_9000 an:
//
//   Mailbox (Signalisierung), Offset 0x000..0x3FF:
//     +0x00  schreiben: Auftrag starten (1-Takt-Puls)   lesen: {30'b0, done, busy}
//     +0x04  schreiben: Operand N (ARG)
//     +0x08  lesen: Ergebnis (RESULT)
//   Shared RAM (Eingabepuffer), Offset 0x400..0x7FF (addr[10]=1):
//     256 Woerter Puffer, vom Host SCHREIBBAR. +0x400 = Wort 0, +0x404 = Wort 1, ...
//     Der 2. Kern liest denselben Puffer bei seinem 0x2000_0000.
//
// Ablauf aus Linux-Sicht: Puffer nach 0x..9400 schreiben -> ARG=N -> 0x..9000 (start)
// -> pollen bis done -> RESULT lesen. Der Co-Prozessor rechnet derweil eigenstaendig.
// Das Ergebnis kommt ueber die Mailbox (RESULT) zurueck; der Puffer selbst ist ein
// reiner Eingabekanal (Semi-Dual-Port: ein Schreiber=Host, ein Leser=2. Kern).
`default_nettype none

module coproc_soc (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata
);
    wire        is_sh = addr[10];       // 1 = Shared-RAM-Fenster (0x400..0x7FF)
    wire [7:0]  shw   = addr[9:2];      // Wort-Index 0..255 im shared RAM
    wire [7:0]  off   = addr[7:0];      // Mailbox-Offset
    reg  [31:0] arg;
    reg         start;
    wire        busy, done;
    wire [31:0] result;

    always @(posedge clk) begin
        start <= 1'b0;                      // Puls dauert 1 Takt
        if (!resetn) begin arg <= 32'd0; end
        else if (wen && !is_sh) begin       // Mailbox-Schreibzugriff
            case (off)
                8'h00: start <= 1'b1;       // Auftrag starten (ARG ist schon gesetzt)
                8'h04: arg   <= wdata;      // Operand
                default: ;
            endcase
        end
    end

    // Der Puffer ist ein reiner Eingabekanal -> rdata bedient nur die Mailbox.
    always @* begin
        case (off)
            8'h00:   rdata = {30'b0, done, busy};
            8'h08:   rdata = result;
            default: rdata = 32'd0;
        endcase
    end

    coproc u_co (
        .clk(clk), .resetn(resetn),
        .host_start(start), .host_arg(arg),
        .host_busy(busy), .host_done(done), .host_result(result),
        .host_sh_we(wen && is_sh), .host_sh_addr(shw), .host_sh_wdata(wdata)
    );
endmodule
