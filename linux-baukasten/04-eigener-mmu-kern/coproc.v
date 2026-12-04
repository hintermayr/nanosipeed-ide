// coproc.v - Co-Prozessor: ein eigenstaendiger zweiter rv32i-Kern mit eigenem
// BRAM-Firmware-Speicher und einer Mailbox zur Hauptseite. Punkt 5 (2. CPU) als
// DEDIZIERTER HELFER - nicht SMP, sondern ein unabhaengiger Rechenknecht, dem die
// Haupt-CPU (hier das Testbench) Auftraege gibt und dessen Ergebnis sie abholt.
//
// Mailbox (Co-Prozessor-Adressraum 0x1000_0000):
//   +0x00 STATUS  (Co liest Bit0=go)        +0x04 ARG (Co liest Operand)
//   +0x08 RESULT  (Co schreibt -> done=1, go=0)
// Host-Seite: host_start pulst einen Auftrag (mit host_arg), host_done/host_result
// liefern das Ergebnis, host_busy = Auftrag laeuft.
`default_nettype none

module coproc #(parameter FW="coproc_fw.hex") (
    input  wire        clk,
    input  wire        resetn,
    // Host-Schnittstelle (Haupt-CPU / Testbench)
    input  wire        host_start,     // 1-Takt-Puls: neuen Auftrag starten
    input  wire [31:0] host_arg,       // Operand N
    output wire        host_busy,      // Auftrag laeuft (go gesetzt)
    output wire        host_done,      // Ergebnis bereit
    output wire [31:0] host_result     // Ergebnis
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

    // ---- Speicher: 16 KiB BRAM-Firmware + Mailbox ----
    reg [31:0] ram [0:4095];
    initial $readmemh(FW, ram);
    wire is_ram  = (mem_addr < 32'h0000_4000);
    wire is_mbox = (mem_addr[31:28] == 4'h1);
    wire [11:0] widx = mem_addr[13:2];

    // ---- Mailbox-Register ----
    reg        go, done;
    reg [31:0] arg, result;
    assign host_busy   = go;
    assign host_done   = done;
    assign host_result = result;

    always @(posedge clk) begin
        if (!resetn) begin
            mem_ready <= 1'b0; go <= 1'b0; done <= 1'b0; arg <= 32'd0; result <= 32'd0;
        end else begin
            mem_ready <= 1'b0;
            // Host startet einen Auftrag
            if (host_start) begin arg <= host_arg; go <= 1'b1; done <= 1'b0; end
            // Speicher-/Mailbox-Zugriff des Co-Prozessors (1 Takt)
            if (mem_valid && !mem_ready) begin
                mem_ready <= 1'b1;
                if (mem_wstrb != 4'b0) begin
                    if (is_ram) begin
                        if (mem_wstrb[0]) ram[widx][7:0]   <= mem_wdata[7:0];
                        if (mem_wstrb[1]) ram[widx][15:8]  <= mem_wdata[15:8];
                        if (mem_wstrb[2]) ram[widx][23:16] <= mem_wdata[23:16];
                        if (mem_wstrb[3]) ram[widx][31:24] <= mem_wdata[31:24];
                    end else if (is_mbox && mem_addr[3:0]==4'h8) begin
                        result <= mem_wdata; done <= 1'b1; go <= 1'b0;   // Ergebnis -> fertig
                    end
                end else begin
                    if (is_ram)       mem_rdata <= ram[widx];
                    else if (is_mbox) begin
                        case (mem_addr[3:0])
                            4'h0:    mem_rdata <= {31'b0, go};     // STATUS
                            4'h4:    mem_rdata <= arg;             // ARG
                            4'h8:    mem_rdata <= result;          // RESULT
                            default: mem_rdata <= 32'd0;
                        endcase
                    end else          mem_rdata <= 32'd0;
                end
            end
        end
    end
endmodule
