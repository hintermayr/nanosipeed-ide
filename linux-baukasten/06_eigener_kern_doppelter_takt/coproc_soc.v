// coproc_soc.v - memory-mapped Anbindung des Co-Prozessors an den Haupt-SoC-Bus.
// Die Haupt-CPU (Linux) spricht den zweiten Kern ueber die Basis 0x0200_9000 an:
//
//   Mailbox (Signalisierung), addr[11:10]=00  (0x000..0x3FF):
//     +0x00  schreiben: Auftrag starten (1-Takt-Puls)   lesen: {30'b0, done, busy}
//     +0x04  schreiben: Operand N (ARG)
//     +0x08  lesen: Ergebnis-Skalar (RESULT, z.B. Summe)
//     +0x0C  schreiben: Befehl CMD (0=Summe, 1=SHA-256)
//   Eingabepuffer (SH-IN), addr[11:10]=01      (0x400..0x7FF):
//     256 Woerter, vom Host SCHREIBBAR. +0x400 = Wort 0, ...  (Nachricht/Array)
//   Ausgabepuffer (SH-OUT), addr[11:10]=10     (0x800..0xBFF):
//     64 Woerter, vom Host LESBAR. +0x800 = Wort 0, ...  (z.B. SHA-256-Digest 8 Woerter)
//
// Ablauf (Linux): Eingabe nach 0x..9400 schreiben -> ARG=N -> CMD setzen -> Start
// (0x..9000) -> pollen bis done -> RESULT und/oder Ausgabepuffer (0x..9800) lesen.
// Timing: SH-OUT ist Block-RAM (1 Takt Leselatenz) -> Host-Lesen braucht im SoC-Top
// einen Wartetakt (cop_sh_read). Mailbox + Schreiben sind 1-Takt.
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
    wire is_in   = (addr[11:10] == 2'b01);   // Eingabepuffer-Fenster (schreiben)
    wire is_out  = (addr[11:10] == 2'b10);   // Ausgabepuffer-Fenster (lesen)
    wire is_mbox = (addr[11:10] == 2'b00);
    wire [7:0] off = addr[7:0];
    reg  [31:0] arg, cmd;
    reg         start;
    wire        busy, done;
    wire [31:0] result;
    wire [31:0] out_rdata;

    always @(posedge clk) begin
        start <= 1'b0;                      // Puls dauert 1 Takt
        if (!resetn) begin arg <= 32'd0; cmd <= 32'd0; end
        else if (wen && is_mbox) begin
            case (off)
                8'h00: start <= 1'b1;       // Auftrag starten
                8'h04: arg   <= wdata;      // Operand N
                8'h0C: cmd   <= wdata;      // Befehl
                default: ;
            endcase
        end
    end

    always @* begin
        if (is_out) rdata = out_rdata;      // Ausgabepuffer (1 Takt Latenz, s.o.)
        else case (off)
            8'h00:   rdata = {30'b0, done, busy};
            8'h08:   rdata = result;
            default: rdata = 32'd0;
        endcase
    end

    coproc u_co (
        .clk(clk), .resetn(resetn),
        .host_start(start), .host_arg(arg), .host_cmd(cmd),
        .host_busy(busy), .host_done(done), .host_result(result),
        .host_in_we(wen && is_in), .host_in_addr(addr[9:2]), .host_in_wdata(wdata),
        .host_out_addr(addr[7:2]), .host_out_rdata(out_rdata)
    );
endmodule
