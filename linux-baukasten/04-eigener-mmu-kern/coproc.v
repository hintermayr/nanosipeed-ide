// coproc.v - Co-Prozessor: ein eigenstaendiger zweiter rv32i-Kern als dedizierter
// Helfer (nicht SMP). Er pollt eine Mailbox, fuehrt den angeforderten Befehl aus und
// meldet das Ergebnis. Die Daten reichen beide Kerne ueber gemeinsame Speicher.
//
// Adressraum AUS SICHT DES 2. KERNS:
//   0x0000_0000  ROM        Firmware (Code + Konstanten), nur-lesbar, Block-ROM
//   0x1000_0000  Mailbox    +0x00 STATUS(Bit0=go)  +0x04 ARG  +0x08 RESULT(->done)  +0x0C CMD
//   0x2000_0000  SH-IN      Eingabepuffer 256 Woerter (Host schreibt, Kern liest)   [SDP]
//   0x3000_0000  SCRATCH    privates R/W-RAM 512 Woerter = 2 KiB (Stack + Arbeit)    [SP]
//   0x4000_0000  SH-OUT     Ausgabepuffer 64 Woerter (Kern schreibt, Host liest)     [SDP]
//
// Zwei Befehle (CMD): 0 = Summe von N Woertern aus SH-IN; 1 = SHA-256 ueber N Bytes
// aus SH-IN, Digest (8 Woerter) nach SH-OUT. SHA-256 nutzt nur add/xor/and/shift/rotate
// -> kein M-Ext noetig, laeuft auf dem reinen rv32i-Kern.
`default_nettype none

module coproc #(parameter FW="coproc_fw.hex") (
    input  wire        clk,
    input  wire        resetn,
    // Host-Schnittstelle - Signalisierung (Mailbox)
    input  wire        host_start,     // 1-Takt-Puls: neuen Auftrag starten
    input  wire [31:0] host_arg,       // Operand N
    input  wire [31:0] host_cmd,       // Befehl (0=Summe, 1=SHA-256)
    output wire        host_busy,      // Auftrag laeuft (go gesetzt)
    output wire        host_done,      // Ergebnis bereit
    output wire [31:0] host_result,    // Ergebnis-Skalar (Mailbox RESULT)
    // Host-Schnittstelle - Eingabepuffer Schreibport (SH-IN)
    input  wire        host_in_we,
    input  wire [7:0]  host_in_addr,   // Wort 0..255
    input  wire [31:0] host_in_wdata,
    // Host-Schnittstelle - Ausgabepuffer Leseport (SH-OUT)
    input  wire [5:0]  host_out_addr,  // Wort 0..63
    output reg  [31:0] host_out_rdata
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

    reg [10:0] raddr_r;                                 // Wort-Adresse des laufenden Zugriffs (bis 8 KiB ROM)

    // ---- ROM: 8 KiB Block-ROM-Firmware (Code + .rodata), nur-lesbar ----
    (* syn_ramstyle = "block_ram" *) reg [31:0] rom [0:2047];
    initial $readmemh(FW, rom);
    reg  [31:0] rom_do;
    always @(posedge clk) rom_do <= rom[raddr_r];

    // ---- SH-IN: Eingabepuffer, Semi-Dual-Port (Host schreibt, Kern liest) ----
    (* syn_ramstyle = "block_ram" *) reg [31:0] shin [0:255];
    reg  [31:0] shin_do;
    always @(posedge clk) if (host_in_we) shin[host_in_addr] <= host_in_wdata; // Host
    always @(posedge clk) shin_do <= shin[raddr_r[7:0]];                        // Kern

    // ---- SCRATCH: privates R/W-RAM, Semi-Dual-Port (Stack) ----
    // WICHTIG: als ZWEI getrennte always-Bloecke (Schreibport + Leseport) formuliert
    // -> yosys infert einen Semi-Dual-Port-BSRAM (SDPB), nicht ein Single-Port-RAM.
    // Das Single-Port-RAM (Lesen+Schreiben im selben Block an derselben Adresse) ergab
    // am Schreib-Adressport Hold-Verletzungen (raddr_r -> SP-Adressport zu schnell);
    // der SDPB-Schreibport ist hold-tauglich (wie SH-IN/SH-OUT, die sauber blieben).
    // Wortgranular - die Firmware nutzt keine sb/sh auf den Stack.
    (* syn_ramstyle = "block_ram" *) reg [31:0] scratch [0:511];
    reg  [31:0] scr_do;
    reg         scr_we;                                 // Schreibpuls (nur im A_READ-Takt)
    always @(posedge clk) if (scr_we) scratch[raddr_r[8:0]] <= mem_wdata;   // Schreibport
    always @(posedge clk) scr_do <= scratch[raddr_r[8:0]];                  // Leseport

    // ---- SH-OUT: Ausgabepuffer, Semi-Dual-Port (Kern schreibt, Host liest) ----
    (* syn_ramstyle = "block_ram" *) reg [31:0] shout [0:63];
    reg         out_we;                                 // Schreibpuls (nur im A_READ-Takt)
    always @(posedge clk) if (out_we) shout[raddr_r[5:0]] <= mem_wdata;          // Kern
    always @(posedge clk) host_out_rdata <= shout[host_out_addr];                // Host

    wire is_mbox = (mem_addr[31:28] == 4'h1);
    wire is_shin = (mem_addr[31:28] == 4'h2);
    wire is_scr  = (mem_addr[31:28] == 4'h3);
    wire is_out  = (mem_addr[31:28] == 4'h4);

    // ---- Mailbox-Register ----
    reg        go, done;
    reg [31:0] arg, cmd, result;
    assign host_busy   = go;
    assign host_done   = done;
    assign host_result = result;

    reg [31:0] mbox_rd;
    always @* begin
        case (mem_addr[3:0])
            4'h0:    mbox_rd = {31'b0, go};
            4'h4:    mbox_rd = arg;
            4'h8:    mbox_rd = result;
            4'hC:    mbox_rd = cmd;
            default: mbox_rd = 32'd0;
        endcase
    end

    // ---- Bus-Handshake: A_IDLE (Adresse/Schreiben) -> A_READ (RAM laedt) ->
    // A_DONE (Daten, mem_ready) -> A_LOW (warten bis mem_valid faellt; verhindert,
    // dass derselbe Zugriff doppelt startet). ----
    localparam A_IDLE=2'd0, A_READ=2'd1, A_DONE=2'd2, A_LOW=2'd3;
    reg [1:0] st;
    reg       acc_mbox, acc_shin, acc_scr;
    always @(posedge clk) begin
        if (!resetn) begin
            mem_ready <= 1'b0; st <= A_IDLE; go <= 1'b0; done <= 1'b0;
            arg <= 32'd0; cmd <= 32'd0; result <= 32'd0; raddr_r <= 11'd0;
            scr_we <= 1'b0; out_we <= 1'b0;
            acc_mbox <= 1'b0; acc_shin <= 1'b0; acc_scr <= 1'b0;
        end else begin
            mem_ready <= 1'b0;
            scr_we    <= 1'b0;
            out_we    <= 1'b0;
            if (host_start) begin arg <= host_arg; cmd <= host_cmd; go <= 1'b1; done <= 1'b0; end
            case (st)
                A_IDLE: if (mem_valid) begin
                    raddr_r  <= mem_addr[12:2];
                    acc_mbox <= is_mbox;
                    acc_shin <= is_shin;
                    acc_scr  <= is_scr;
                    if (mem_wstrb != 4'b0) begin
                        if (is_mbox && mem_addr[3:0]==4'h8) begin
                            result <= mem_wdata; done <= 1'b1; go <= 1'b0; // RESULT -> done
                        end else if (is_scr) begin
                            scr_we <= 1'b1;                                // Scratch-Schreiben
                        end else if (is_out) begin
                            out_we <= 1'b1;                                // Ausgabe-Schreiben
                        end
                    end
                    st <= A_READ;
                end
                A_READ: st <= A_DONE;
                A_DONE: begin
                    mem_ready <= 1'b1;
                    mem_rdata <= acc_mbox ? mbox_rd :
                                 acc_scr  ? scr_do  :
                                 acc_shin ? shin_do : rom_do;
                    st <= A_LOW;
                end
                A_LOW: if (!mem_valid) st <= A_IDLE;
            endcase
        end
    end
endmodule
