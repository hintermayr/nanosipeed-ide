// coproc.v - Co-Prozessor: ein eigenstaendiger zweiter rv32i-Kern mit eigenem
// BRAM-Firmware-Speicher, einer Mailbox zur Signalisierung UND einem gemeinsamen
// Speicher (shared RAM), den beide Kerne sehen. Punkt 5 (2. CPU) als DEDIZIERTER
// HELFER - nicht SMP, sondern ein unabhaengiger Rechenknecht, dem die Haupt-CPU
// Auftraege gibt, dessen Datenpuffer im shared RAM liegt und dessen Ergebnis sie
// abholt.
//
// Mailbox  (Co-Prozessor-Adressraum 0x1000_0000) - fuer die SIGNALISIERUNG:
//   +0x00 STATUS  (Co liest Bit0=go)        +0x04 ARG (Co liest Operand, z.B. Laenge N)
//   +0x08 RESULT  (Co schreibt -> done=1, go=0)
// Shared RAM (Co-Prozessor-Adressraum 0x2000_0000) - fuer die DATEN:
//   256 Woerter (1 KiB) Eingabepuffer. Semi-Dual-Port-BRAM: der HOST schreibt den
//   Puffer (Port W), der 2. Kern LIEST ihn (Port R). So kann die Haupt-CPU einen
//   ganzen Datenblock uebergeben (Arrays, ein Block zum Hashen, ...) statt nur eines
//   Skalars; das Ergebnis kommt ueber die Mailbox (RESULT) zurueck. Semi-Dual-Port
//   (ein Schreib-, ein Leseport) bildet auf genau einen Gowin-BSRAM-Block ab - ein
//   ECHTES Dual-Port mit zwei Schreibports laesst sich bei 32 Bit Breite nicht abbilden.
`default_nettype none

module coproc #(parameter FW="coproc_fw.hex") (
    input  wire        clk,
    input  wire        resetn,
    // Host-Schnittstelle (Haupt-CPU / Testbench) - Signalisierung
    input  wire        host_start,     // 1-Takt-Puls: neuen Auftrag starten
    input  wire [31:0] host_arg,       // Operand N (z.B. Anzahl Woerter im Puffer)
    output wire        host_busy,      // Auftrag laeuft (go gesetzt)
    output wire        host_done,      // Ergebnis bereit
    output wire [31:0] host_result,    // Ergebnis
    // Host-Schnittstelle - Shared RAM Schreibport (Host fuellt den Eingabepuffer)
    input  wire        host_sh_we,     // 1 = schreiben
    input  wire [7:0]  host_sh_addr,   // Wort-Adresse 0..255
    input  wire [31:0] host_sh_wdata
);
    // ---- zweiter Kern ----
    wire        mem_valid, mem_instr;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    reg         mem_ready;
    reg  [31:0] mem_rdata;

    rv32i_core u_cpu (
        .clk(clk), .resetn(resetn),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
        .mem_ready(mem_ready), .mem_rdata(mem_rdata)
    );

    // ---- Speicher 1: 4 KiB Block-ROM-Firmware (nur-lesbar) ----
    // Die Firmware schreibt NIE in ihren eigenen Code (kein Stack, reine Register,
    // Ausgaben nur in Mailbox/shared RAM) -> der Programmspeicher ist ein ROM. Das
    // ergibt eine saubere Block-RAM-Inferenz (sonst verteiltes RAM -> LUT-Ueberlauf).
    (* syn_ramstyle = "block_ram" *) reg [31:0] rom [0:1023];
    initial $readmemh(FW, rom);
    reg  [31:0] rom_do;
    reg  [9:0]  raddr_r;
    always @(posedge clk) rom_do <= rom[raddr_r];      // synchroner, unbedingter Leseport

    // ---- Speicher 2: 1 KiB Shared RAM, Semi-Dual-Port ----
    // Schreibport = Host (host_sh_*), Leseport = dieser Kern (raddr_r[7:0] -> sh_do).
    // Getrennte Adressen, ein Schreiber, ein Leser -> saubere BSRAM-SDP-Inferenz. Das
    // Protokoll (Host fuellt -> start -> Co rechnet -> done) trennt Schreib- und
    // Lesephase zeitlich, sodass es nie zur selben Zeit auf dieselbe Zelle zugreift.
    (* syn_ramstyle = "block_ram" *) reg [31:0] shram [0:255];
    reg  [31:0] sh_do;
    always @(posedge clk) if (host_sh_we) shram[host_sh_addr] <= host_sh_wdata; // Schreibport (Host)
    always @(posedge clk) sh_do <= shram[raddr_r[7:0]];                          // Leseport (Co-Prozessor)

    wire is_mbox   = (mem_addr[31:28] == 4'h1);  // 0x1000_0000
    wire is_shared = (mem_addr[31:28] == 4'h2);  // 0x2000_0000

    // ---- Mailbox-Register ----
    reg        go, done;
    reg [31:0] arg, result;
    assign host_busy   = go;
    assign host_done   = done;
    assign host_result = result;

    // Mailbox-Lesewert (kombinatorisch, Adresse liegt waehrend des Zugriffs stabil an)
    reg [31:0] mbox_rd;
    always @* begin
        case (mem_addr[3:0])
            4'h0:    mbox_rd = {31'b0, go};     // STATUS: Bit0 = go
            4'h4:    mbox_rd = arg;             // ARG
            4'h8:    mbox_rd = result;          // RESULT
            default: mbox_rd = 32'd0;
        endcase
    end

    // ---- Bus-Handshake: Adresse -> Speicher laedt -> Daten -> warten bis mem_valid
    // faellt (der Wartezustand verhindert, dass derselbe Zugriff doppelt startet,
    // solange der Kern mem_valid nach dem ready noch einen Takt haelt). Die Art des
    // Zugriffs wird in A_IDLE gemerkt, weil mem_addr danach schon weiterwandern kann. ----
    localparam A_IDLE=2'd0, A_READ=2'd1, A_DONE=2'd2, A_LOW=2'd3;
    reg [1:0] st;
    reg       acc_mbox, acc_shared;
    always @(posedge clk) begin
        if (!resetn) begin
            mem_ready <= 1'b0; st <= A_IDLE; go <= 1'b0; done <= 1'b0;
            arg <= 32'd0; result <= 32'd0; raddr_r <= 10'd0;
            acc_mbox <= 1'b0; acc_shared <= 1'b0;
        end else begin
            mem_ready <= 1'b0;
            if (host_start) begin arg <= host_arg; go <= 1'b1; done <= 1'b0; end
            case (st)
                A_IDLE: if (mem_valid) begin
                    raddr_r    <= mem_addr[11:2];       // Adresse fuer ROM- und Shared-Leseport
                    acc_mbox   <= is_mbox;
                    acc_shared <= is_shared;
                    if (mem_wstrb != 4'b0 && is_mbox && mem_addr[3:0]==4'h8) begin
                        result <= mem_wdata; done <= 1'b1; go <= 1'b0;  // RESULT schreiben
                    end
                    // Der 2. Kern liest das Shared RAM nur (Eingabepuffer); ein etwaiger
                    // Schreibzugriff dorthin wird ignoriert.
                    st <= A_READ;
                end
                A_READ: st <= A_DONE;                   // rom_do / sh_do laden
                A_DONE: begin
                    mem_ready <= 1'b1;
                    mem_rdata <= acc_mbox ? mbox_rd : (acc_shared ? sh_do : rom_do);
                    st <= A_LOW;
                end
                A_LOW: if (!mem_valid) st <= A_IDLE;     // erst neuen Zugriff, wenn alter vorbei
            endcase
        end
    end
endmodule
