// sd_spi – SD-Karten-Blockcontroller im SPI-Modus (NanoSipeed IDE)
// Initialisiert die Karte (CMD0/CMD8/ACMD41/CMD58) und liest/schreibt 512-Byte-
// Blöcke (CMD17/CMD24). Interner 512-Byte-Puffer mit Host-Port. Unterstützt
// SDHC/SDv2 (Blockadressierung). SPI-Halbbit = DIV Takte.
// Wiederverwendbar von PIC16 und RISC-V. Für einen realen Bus Karte an sck/mosi/
// miso/cs; Pull-Up an MISO empfohlen.
`default_nettype none

// DIV  = SPI-Halbbit-Teiler (Vorgabe/Reset). SPI-Takt = clk / (2*DIV).
// DYN  = 0: fester Teiler DIV (wie bisher, fuer gfx/pic16-Instanzen).
//        1: Teiler kommt zur Laufzeit von div_run (SoC schaltet nach der Karten-
//           Init von langsam=Init-tauglich auf schnell=Datentransfer um).
module sd_spi #(parameter DIV = 34, parameter DYN = 0) (
    input  wire        clk,
    input  wire        rst,
    input  wire [15:0] div_run,        // nur bei DYN=1 wirksam
    input  wire        init_start,
    input  wire        read_start,
    input  wire        write_start,
    input  wire [31:0] blk,            // Blocknummer (LBA)
    // Host-Zugriff auf den 512-Byte-Puffer (getrennte Lese-/Schreibadresse)
    input  wire        host_we,
    input  wire [8:0]  host_waddr,
    input  wire [7:0]  host_wdata,
    input  wire [8:0]  host_raddr,
    output wire [7:0]  host_rdata,
    // Status
    output reg         busy,
    output reg         ready,          // Karte initialisiert
    output reg         error,
    // SD-SPI-Leitungen
    output reg         sck,
    output reg         mosi,
    input  wire        miso,
    output reg         cs,
    // Debug-Sichtbarkeit fuer das Real-Karten-Bring-up (harmlos, nur Beobachtung)
    output wire [7:0]  dbg_r1,
    output wire [5:0]  dbg_st,
    output wire [7:0]  dbg_rxb,
    output wire [7:0]  dbg_a41
);
    // -------- 512-Byte-Puffer --------
    // Schreibport gemultiplext (Controller beim Blocklesen, sonst Host).
    // Leseports asynchron: einer für den Host, einer (registriert) für den
    // Controller beim Blockschreiben.
    reg  [7:0] buffer [0:511];
    reg  [8:0] cbuf_addr;
    reg  [7:0] cbuf_din;
    reg        cbuf_we;
    wire [8:0] w_addr = busy ? cbuf_addr : host_waddr;
    wire       w_we   = busy ? cbuf_we   : host_we;
    wire [7:0] w_din  = busy ? cbuf_din  : host_wdata;
    reg  [7:0] b_dout;
    always @(posedge clk) begin
        if (w_we) buffer[w_addr] <= w_din;
        b_dout <= buffer[cbuf_addr];
    end
    assign host_rdata = buffer[host_raddr];

    // -------- Byte-Transfer-Engine (SPI-Modus 0, MSB zuerst) --------
    reg  [7:0] shreg;
    reg  [3:0] bbit;
    reg  [15:0] bdiv;
    reg        brun;
    reg        bstart;
    reg  [7:0] bstart_tx;
    reg        bdone;
    reg  [7:0] rxb;
    // Wirksamer Halbbit-Teiler: fest (DYN=0) oder zur Laufzeit (DYN=1). Minimum 1.
    wire [15:0] div_eff = DYN ? (div_run < 16'd1 ? 16'd1 : div_run) : DIV[15:0];
    initial begin sck=0; mosi=1; cs=1; busy=0; ready=0; error=0; brun=0; bdone=0; end

    always @(posedge clk) begin
        bdone <= 1'b0;
        if (bstart) begin
            shreg <= bstart_tx; mosi <= bstart_tx[7];
            bbit <= 4'd8; bdiv <= div_eff-16'd1; sck <= 1'b0; brun <= 1'b1;
        end else if (brun) begin
            if (bdiv != 16'd0) bdiv <= bdiv - 16'd1;
            else begin
                bdiv <= div_eff-16'd1;
                if (!sck) begin
                    sck <= 1'b1; shreg <= {shreg[6:0], miso};   // steigende Flanke: abtasten
                end else begin
                    sck <= 1'b0;
                    if (bbit == 4'd1) begin
                        brun <= 1'b0; bdone <= 1'b1; rxb <= shreg; mosi <= 1'b1;
                    end else begin
                        bbit <= bbit - 4'd1; mosi <= shreg[7];
                    end
                end
            end
        end
    end

    // -------- Sequencer --------
    localparam [5:0]
        S_IDLE=0, S_PWR=1, S_CMD=2, S_R1=3, S_SKIP=4,
        S_I0=5, S_I8=6, S_I55=7, S_I41=8, S_I58=9, S_IDONE=10,
        S_RD=11, S_RDTOKEN=12, S_RDDATA=13,
        S_WR=14, S_WRTOKEN=15, S_WRDATA=16, S_WRRESP=17, S_WRBUSY=18,
        S_ERR=19, S_DONE=20, S_RDY2=21;
    reg [5:0] st, retst;         // retst = Rücksprung nach S_CMD/S_R1
    reg [47:0] cmd;              // 6-Byte-Kommando (MSB zuerst)
    reg [2:0]  ci;              // Byte-Index im Kommando
    reg [7:0]  r1;
    reg [3:0]  rtry;            // R1-Poll-Versuche
    reg [9:0]  dcount;         // Datenbyte-Zähler (0..513)
    reg [15:0] tokto;          // Token-Timeout
    reg [23:0] a41to;          // ACMD41-Timeout
    reg [3:0]  skipn;          // Anzahl zu lesender Füllbytes
    reg [3:0]  wrtry;          // Poll-Versuche Data-Response
    reg        pending_rd, pending_wr;

    task start_cmd(input [7:0] c, input [31:0] arg, input [7:0] crc, input [5:0] nxt);
        begin
            cmd <= {2'b01, c[5:0], arg, crc};   // Startbit 0, Transmit 1, 6-bit Index
            ci <= 3'd0; retst <= nxt; st <= S_CMD; cs <= 1'b0;
        end
    endtask

    always @(posedge clk) begin
        bstart <= 1'b0;
        cbuf_we <= 1'b0;
        if (rst) begin
            st <= S_IDLE; busy <= 1'b0; ready <= 1'b0; error <= 1'b0; cs <= 1'b1;
            pending_rd <= 1'b0; pending_wr <= 1'b0;
        end else begin
        case (st)
        S_IDLE: begin
            busy <= 1'b0;   // sck NICHT hier treiben – allein die Byte-Engine steuert sck
                            // (Mehrfachtreiber brach die Gowin-Synthese -> S_PWR-Haenger am Board)
            if (init_start) begin
                busy <= 1'b1; error <= 1'b0; ready <= 1'b0; cs <= 1'b1;
                dcount <= 10'd0; st <= S_PWR; bstart <= 1'b1; bstart_tx <= 8'hFF;
            end else if (read_start && ready) begin
                busy <= 1'b1; error <= 1'b0; pending_rd <= 1'b1;
                start_cmd(8'd17, blk, 8'hFF, S_RD);
            end else if (write_start && ready) begin
                busy <= 1'b1; error <= 1'b0; pending_wr <= 1'b1;
                start_cmd(8'd24, blk, 8'hFF, S_WR);
            end
        end
        // --- Power-Up: 10 Byte 0xFF bei CS=high ---
        S_PWR: if (bdone) begin
            if (dcount == 10'd9) begin
                start_cmd(8'd0, 32'd0, 8'h95, S_I0);     // CMD0 + gültige CRC
            end else begin
                dcount <= dcount + 10'd1; bstart <= 1'b1; bstart_tx <= 8'hFF;
            end
        end
        // --- Kommando senden (6 Byte) ---
        S_CMD: if (!brun && !bstart) begin
            bstart <= 1'b1; bstart_tx <= cmd[47:40];
            cmd <= {cmd[39:0], 8'hFF};
            if (ci == 3'd5) begin st <= S_R1; rtry <= 4'd0; end
            else ci <= ci + 3'd1;
        end
        // --- R1 einlesen (bis MSB=0, sonst Füllbyte) ---
        S_R1: if (bdone) begin
            if (!rxb[7]) begin r1 <= rxb; st <= retst; end
            else if (rtry == 4'd9) begin st <= S_ERR; end
            else begin rtry <= rtry + 4'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; end
        end else if (!brun && !bstart && rtry == 4'd0) begin
            bstart <= 1'b1; bstart_tx <= 8'hFF;          // erstes Lesebyte anstoßen
        end
        // --- Init-Schritte ---
        S_I0: if (r1 == 8'h01) start_cmd(8'd8, 32'h000001AA, 8'h87, S_I8);
              else st <= S_ERR;
        S_I8: begin skipn <= 4'd4; st <= S_SKIP; retst <= S_I55; end  // 4 Byte R7 überlesen
        S_I55: start_cmd(8'd55, 32'd0, 8'hFF, S_I41);
        S_I41: start_cmd(8'd41, 32'h40000000, 8'hFF, S_IDONE); // ACMD41, HCS=1
        S_IDONE: if (r1 == 8'h00) begin
                     start_cmd(8'd58, 32'd0, 8'hFF, S_I58);   // OCR lesen
                 end else if (a41to == 24'hFFFFFF) begin st <= S_ERR; end
                 else begin a41to <= a41to + 24'd1; start_cmd(8'd55, 32'd0, 8'hFF, S_I41); end
        S_I58: begin skipn <= 4'd4; st <= S_SKIP; retst <= S_RDY2; end
        S_RDY2: begin ready <= 1'b1; cs <= 1'b1; st <= S_DONE; end
        // --- N Füllbytes lesen ---
        S_SKIP: if (bdone) begin
            if (skipn == 4'd1) st <= retst;
            else skipn <= skipn - 4'd1;
            if (skipn != 4'd1) begin bstart <= 1'b1; bstart_tx <= 8'hFF; end
        end else if (!brun && !bstart) begin bstart <= 1'b1; bstart_tx <= 8'hFF; end
        // --- Block lesen ---
        S_RD: if (r1 == 8'h00) begin st <= S_RDTOKEN; tokto <= 16'd0; bstart <= 1'b1; bstart_tx <= 8'hFF; end
              else st <= S_ERR;
        S_RDTOKEN: if (bdone) begin
            if (rxb == 8'hFE) begin st <= S_RDDATA; dcount <= 10'd0; bstart <= 1'b1; bstart_tx <= 8'hFF; cbuf_we <= 1'b0; end
            else if (tokto == 16'hFFFF) st <= S_ERR;
            else begin tokto <= tokto + 16'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; end
        end
        S_RDDATA: if (bdone) begin
            if (dcount < 10'd512) begin
                cbuf_addr <= dcount[8:0]; cbuf_din <= rxb; cbuf_we <= 1'b1;
                dcount <= dcount + 10'd1; bstart <= 1'b1; bstart_tx <= 8'hFF;
            end else if (dcount == 10'd512) begin
                cbuf_we <= 1'b0; dcount <= dcount + 10'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; // CRC1
            end else begin
                cbuf_we <= 1'b0; cs <= 1'b1; pending_rd <= 1'b0; st <= S_DONE;              // CRC2 verworfen
            end
        end
        // --- Block schreiben ---
        S_WR: if (r1 == 8'h00) begin
            bstart <= 1'b1; bstart_tx <= 8'hFF; st <= S_WRTOKEN;    // ein Füllbyte
        end else st <= S_ERR;
        S_WRTOKEN: if (bdone) begin
            bstart <= 1'b1; bstart_tx <= 8'hFE;                     // Daten-Token
            cbuf_addr <= 9'd0; dcount <= 10'd0; st <= S_WRDATA;
        end
        S_WRDATA: if (bdone) begin
            if (dcount < 10'd512) begin
                bstart <= 1'b1; bstart_tx <= b_dout;               // Pufferbyte (1 Takt Latenz ok)
                cbuf_addr <= dcount[8:0] + 9'd1;
                dcount <= dcount + 10'd1;
            end else if (dcount < 10'd514) begin
                bstart <= 1'b1; bstart_tx <= 8'hFF;                // 2 Byte Dummy-CRC
                dcount <= dcount + 10'd1;
            end else begin
                bstart <= 1'b1; bstart_tx <= 8'hFF; st <= S_WRRESP; wrtry <= 4'd0; // Data-Response lesen
            end
        end
        S_WRRESP: if (bdone) begin
            if ((rxb & 8'h1F) == 8'h05) begin st <= S_WRBUSY; bstart <= 1'b1; bstart_tx <= 8'hFF; end
            else if (wrtry == 4'd9) st <= S_ERR;                   // nicht akzeptiert
            else begin wrtry <= wrtry + 4'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; end
        end
        S_WRBUSY: if (bdone) begin
            if (rxb == 8'hFF) begin cs <= 1'b1; pending_wr <= 1'b0; st <= S_DONE; end // Karte fertig
            else begin bstart <= 1'b1; bstart_tx <= 8'hFF; end     // noch busy (MISO=0)
        end
        S_ERR:  begin error <= 1'b1; cs <= 1'b1; busy <= 1'b0; st <= S_IDLE; end
        S_DONE: begin busy <= 1'b0; st <= S_IDLE; end
        default: st <= S_IDLE;
        endcase
        end
    end

    assign dbg_r1  = r1;
    assign dbg_st  = st;
    assign dbg_rxb = rxb;
    assign dbg_a41 = a41to[7:0];
endmodule
