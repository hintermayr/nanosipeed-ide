// ecat_esc.v – EtherCAT-Slave-Controller GRUNDGERUEST (ESC-Datagramm-Verarbeitung).
// Verarbeitet EIN EtherCAT-Datagramm als Byte-Strom "on the fly":
//   Header (10 Byte): Cmd, Idx, ADP(2), ADO(2), Len(2: 11-Bit-Laenge+Flags), IRQ(2)
//   dann Len Datenbytes, danach (im echten Frame) 2 Byte WKC.
// Schreib-Kommandos (APWR/FPWR/BWR/LWR) legen die Datenbytes ins Prozess-RAM an ADO ab;
// Lese-Kommandos (APRD/FPRD/BRD/LRD) geben das RAM ab ADO als Antwortstrom aus. Jeder
// erfolgreich verarbeitete Zugriff erhoeht den Working-Counter (WKC).
//
// EHRLICHE GRENZE: Dies ist der Datagramm-Prozessor. Ein echter Slave braucht zusaetzlich
// einen 100BASE-TX-PHY (MII), einen Ethernet-MAC mit CRC, das Durchreichen (Forwarding)
// an den naechsten Slave, FMMU/SyncManager und Distributed Clocks (siehe Kapitel ECAT).
// Original-Implementierung, rein in Simulation verifizierbar (kein PHY).
`default_nettype none

module ecat_esc (
    input  wire       clk,
    input  wire       resetn,
    input  wire       in_valid,     // ein Byte des Datagramms liegt an
    input  wire [7:0] in_byte,
    output reg        out_valid,    // Antwort-Byte (bei Lese-Kommandos) liegt an
    output reg  [7:0] out_byte,
    output reg [15:0] wkc,          // Working-Counter (sticky, +1 je Zugriff)
    output reg        done,         // 1 Takt high nach vollstaendigem Datagramm
    input  wire [7:0] dbg_addr,     // Debug-Leseport auf das Prozess-RAM
    output wire [7:0] dbg_data
);
    reg [7:0]  ram [0:255];
    localparam H=1'b0, D=1'b1;
    reg        st;
    reg [3:0]  hb;                  // Header-Byteindex 0..9
    reg [7:0]  cmd, ado;
    reg [10:0] len, di;

    wire is_read  = (cmd==8'h01)||(cmd==8'h04)||(cmd==8'h07)||(cmd==8'h0A);
    wire is_write = (cmd==8'h02)||(cmd==8'h05)||(cmd==8'h08)||(cmd==8'h0B);
    assign dbg_data = ram[dbg_addr];

    initial begin st=H; hb=0; wkc=0; out_valid=0; done=0; end

    always @(posedge clk) begin
        out_valid <= 1'b0; done <= 1'b0;
        if (!resetn) begin st<=H; hb<=4'd0; wkc<=16'd0; end
        else if (in_valid) begin
            if (st==H) begin
                case (hb)
                    4'd0: cmd        <= in_byte;        // Kommando
                    4'd4: ado        <= in_byte;        // ADO low = Speicheroffset
                    4'd6: len[7:0]   <= in_byte;        // Laenge low
                    4'd7: len[10:8]  <= in_byte[2:0];   // Laenge high (11 Bit)
                    default: ;                          // Idx/ADP/ADO-high/IRQ ignoriert
                endcase
                if (hb==4'd9) begin st<=D; di<=11'd0; end
                else hb <= hb + 4'd1;
            end else begin                               // Datenphase
                if (is_write) ram[ado+di[7:0]] <= in_byte;
                if (is_read)  begin out_byte <= ram[ado+di[7:0]]; out_valid <= 1'b1; end
                if (di == len-11'd1) begin
                    st <= H; hb <= 4'd0;
                    if (is_read || is_write) wkc <= wkc + 16'd1;   // Working-Counter erhoehen
                    done <= 1'b1;
                end else di <= di + 11'd1;
            end
        end
    end
endmodule
