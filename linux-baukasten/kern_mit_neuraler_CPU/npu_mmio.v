// npu_mmio.v – MMIO-Hülle der NPU: Registerfile + Scratchpads + Ablaufsteuerung.
//
// Der Linux-Prozessor beschreibt die Scratchpads A (Aktivierungen) und W (Gewichte)
// mit INT8-Vektoren (je 32-Bit-Wort = LANES=4 gepackte INT8 = ein MAC-Takt), setzt
// Länge + Requantisierung, startet, und holt nach `done` das INT8-Ergebnis.
//
// Ein `start` rechnet NBATCH Zellen (Default 1 = eine Conv-/FC-Ausgabezelle). Im
// Batch-Modus teilen sich alle Zellen DIESELBEN Gewichte (ein Filter, W-Scratchpad),
// und das A-Scratchpad hält NBATCH Patches hintereinander (je NCHUNK Wörter). So
// rechnet die NPU eine ganze Conv-Ausgabezeile/einen Kanal mit EINEM start+poll statt
// NBATCH-mal – das nimmt den (laut Co-Sim dominanten) MMIO-/Poll-Overhead pro Zelle
// weg. Die NBATCH Ergebnisse (INT8, requantisiert) landen im Ergebnis-Scratchpad R.
// Linux orchestriert daraus eine ganze Schicht. Bus generisch (sel/we/addr/wdata/
// rdata/irq); P2 bildet ihn auf den SoC-MMIO-Strobe (sc_access) ab.
//
// REQUANT GEPIPELINET: npu_requant_pipe rechnet die TFLite/gemmlowp-Requant. in 4
// Takten statt kombinatorisch (im SoC@48MHz war der kombinatorische 32x32-Mult.-Pfad
// der kritische Pfad -> nur 36.7 MHz). Bit-exakt identisch, nur +Latenz. Eine Instanz
// bedient (a) das Batch-Ergebnis pro Zelle (-> R-Scratchpad) und (b) den RESULT_RQ-
// Lesewert (requant(res_acc) mit aktuellen Params, bei Param-Schreiben neu berechnet
// und in rq_read_r gehalten). Beide Nutzungen ueberlappen nie (Batch nur waehrend
// busy, Lese-Requant nur im Leerlauf; S_WAIT wartet zusaetzlich auf pipe-frei).
//
// Registerkarte (Wortadressen):
//   0x00 CTRL   (W)  bit0=start
//   0x01 STATUS (R)  bit0=busy  bit1=done
//   0x02 NCHUNK (RW) Anzahl 4er-Chunks pro Zelle (1..DEPTH) -> Vektorlänge = NCHUNK*4
//   0x03 CFG    (RW) [4:0]=requant-shift  [8]=relu
//   0x04 RESULT (R)  INT8-Ergebnis letzte Zelle (einfacher Shift-Pfad), vorz.erw.
//   0x05 ACC    (R)  voller INT32-Akkumulator letzte Zelle (vor Requantisierung)
//   0x06 IRQACK (W)  löscht done/irq
//   0x07 RESULT_RQ(R) INT8 aus TFLite/gemmlowp-Requant. letzte Zelle (vorz.erw.)
//   0x08 M0     (RW) quantized multiplier (normalisiert, [2^30,2^31))
//   0x09 BIAS   (RW) INT32-Bias (wird vor der Requant. zu ACC addiert)
//   0x0A OUT_ZP (RW) Output-Zero-Point
//   0x0B RQSHIFT(RW) vorzeichenbehafteter Exponent ([6:0]): >0 links, <=0 rechts
//   0x0C NBATCH (RW) Anzahl Zellen pro start (1..DEPTH; Default 1). NBATCH*NCHUNK<=DEPTH
//   0x40..     A-Scratchpad (DEPTH Wörter; im Batch: Patch i ab Wort i*NCHUNK)
//   0x80..     W-Scratchpad (DEPTH Wörter; ein Filter, für alle Zellen gemeinsam)
//   0xC0..     R-Scratchpad  (DEPTH Wörter; Ergebnis i = INT8 requant., vorz.erw.)
`default_nettype none

module npu_mmio #(
    parameter integer LANES = 4,
    parameter integer DEPTH = 64          // max. Chunks (DEPTH*LANES INT8-Elemente)
)(
    input  wire        clk,
    input  wire        rstn,
    input  wire        sel,               // dieses Modul ist adressiert
    input  wire        we,                // 1-Takt-Schreibstrobe
    input  wire [7:0]  addr,              // Wortadresse im Modul
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    output reg         irq                // done-Interrupt (Pegel), per IRQACK gelöscht
);
    localparam integer AW = $clog2(DEPTH);

    reg [31:0] amem [0:DEPTH-1];
    reg [31:0] wmem [0:DEPTH-1];
    reg [31:0] rmem [0:DEPTH-1];           // Ergebnis-Scratchpad (requant. INT8, vorz.erw.)

    reg [AW:0] nchunk;
    reg [AW:0] nbatch;                     // Zellen pro start (Default 1)
    reg [4:0]  cfg_shift;
    reg        cfg_relu;
    reg        busy, done;

    localparam S_IDLE = 2'd0, S_RUN = 2'd1, S_WAIT = 2'd2, S_RQ = 2'd3;
    reg [1:0]  st;
    reg [AW:0] idx;                        // Chunk-Index innerhalb der Zelle
    reg [AW:0] cellno;                     // Zell-Index innerhalb des Batches
    reg [AW:0] abase;                      // Startwort der aktuellen Zelle im A-Scratchpad

    // ---- kombinatorische Ansteuerung des MAC-Rechenwerks aus dem FSM-Zustand ----
    wire run       = (st == S_RUN);
    wire [AW-1:0]  aidx = abase[AW-1:0] + idx[AW-1:0];   // Patch i: Wort i*NCHUNK+idx
    wire [AW-1:0]  widx = idx[AW-1:0];                   // W für alle Zellen gemeinsam
    wire [31:0]    a_word = amem[aidx];
    wire [31:0]    w_word = wmem[widx];
    wire           mac_vld  = run;
    wire           mac_clr  = run && (idx == 0);
    wire           mac_last = run && (idx == nchunk - 1);

    wire signed [31:0] mac_acc;
    wire signed [7:0]  mac_q;
    wire               mac_qvld;

    npu_mac #(.LANES(LANES), .ACCW(32)) u_mac (
        .clk(clk), .rstn(rstn),
        .clr(mac_clr), .vld(mac_vld), .last(mac_last),
        .a_data(a_word), .w_data(w_word),
        .shift(cfg_shift), .relu(cfg_relu),
        .acc(mac_acc), .q_out(mac_q), .q_vld(mac_qvld));

    reg signed [31:0] res_acc;
    reg signed [7:0]  res_q;

    // ---- TFLite/gemmlowp-Requantisierung (EINE gepipelinete Instanz) ----
    reg signed [31:0] rq_m0, rq_bias, rq_zp;
    reg signed [6:0]  rq_shift;

    reg               rq_start;            // 1-Takt-Puls an die Pipe
    reg signed [31:0] rq_acc_in;           // Akkumulator fuer die Pipe
    reg               rq_purpose;          // 0 = Lesewert (->rq_read_r), 1 = Batch (->rmem)
    reg               rq_busy;             // Pipe belegt (start..vld)
    reg [AW:0]        rq_cell;             // Ziel-Zelle fuer Batch-Ergebnis
    reg signed [7:0]  rq_read_r;           // requant(res_acc) fuer 0x07-Lesen
    reg               rq_rd_req;           // Lese-Requant angefordert (Param/res_acc geaendert)
    wire              rq_vld;
    wire signed [7:0] rq_q8;
    npu_requant_pipe u_rq (
        .clk(clk), .rstn(rstn), .start(rq_start), .acc(rq_acc_in),
        .bias(rq_bias), .m0(rq_m0), .shift(rq_shift), .out_zp(rq_zp),
        .q(rq_q8), .vld(rq_vld));

    wire start = sel && we && (addr == 8'h00) && wdata[0];

    integer j;
    always @(posedge clk) begin
        if (!rstn) begin
            st <= S_IDLE; busy <= 1'b0; done <= 1'b0; irq <= 1'b0;
            idx <= 0; cellno <= 0; abase <= 0; nchunk <= 0; nbatch <= 1;
            cfg_shift <= 0; cfg_relu <= 0;
            res_acc <= 0; res_q <= 0;
            rq_m0 <= 0; rq_bias <= 0; rq_zp <= 0; rq_shift <= 0;
            rq_start <= 1'b0; rq_busy <= 1'b0; rq_purpose <= 1'b0;
            rq_cell <= 0; rq_read_r <= 0; rq_rd_req <= 1'b0;
        end else begin
            rq_start <= 1'b0;                       // Default: kein Puls

            // --- Registerschreiben / Scratchpad-Füllen ---
            if (sel && we) begin
                case (addr)
                    8'h02: nchunk    <= wdata[AW:0];
                    8'h03: begin cfg_shift <= wdata[4:0]; cfg_relu <= wdata[8]; end
                    8'h06: begin done <= 1'b0; irq <= 1'b0; end
                    8'h08: begin rq_m0    <= wdata;        rq_rd_req <= 1'b1; end
                    8'h09: begin rq_bias  <= wdata;        rq_rd_req <= 1'b1; end
                    8'h0A: begin rq_zp    <= wdata;        rq_rd_req <= 1'b1; end
                    8'h0B: begin rq_shift <= wdata[6:0];   rq_rd_req <= 1'b1; end
                    8'h0C: nbatch   <= wdata[AW:0];   // Zellen/start (Treiber schreibt >=1)
                    default: begin
                        if (addr >= 8'h40 && addr < 8'h40 + DEPTH)
                            amem[addr - 8'h40] <= wdata;
                        else if (addr >= 8'h80 && addr < 8'h80 + DEPTH)
                            wmem[addr - 8'h80] <= wdata;
                    end
                endcase
            end

            // --- Requant-Pipe: Ergebnis einsammeln ---
            if (rq_vld) begin
                rq_busy <= 1'b0;
                if (rq_purpose) rmem[rq_cell] <= {{24{rq_q8[7]}}, rq_q8};  // Batch-Zelle
                else            rq_read_r    <= rq_q8;                     // 0x07-Lesewert
            end

            // --- Ablaufsteuerung: NBATCH Zellen je start ---
            case (st)
                S_IDLE: begin
                    if (start && nchunk != 0) begin
                        busy <= 1'b1; done <= 1'b0;
                        idx <= 0; cellno <= 0; abase <= 0; st <= S_RUN;
                    end else if (rq_rd_req && !rq_busy) begin
                        // Lese-Requant von res_acc (aktuelle Params) -> rq_read_r
                        rq_start <= 1'b1; rq_busy <= 1'b1; rq_purpose <= 1'b0;
                        rq_acc_in <= res_acc; rq_rd_req <= 1'b0;
                    end
                end
                S_RUN:  if (idx == nchunk - 1) st <= S_WAIT;
                        else                    idx <= idx + 1'b1;
                S_WAIT: if (mac_qvld && !rq_busy) begin
                            res_acc <= mac_acc; res_q <= mac_q;   // letzte Zelle (Kompat.)
                            // Batch-Requant dieser Zelle anstossen (mac_acc)
                            rq_start <= 1'b1; rq_busy <= 1'b1; rq_purpose <= 1'b1;
                            rq_acc_in <= mac_acc; rq_cell <= cellno;
                            st <= S_RQ;
                        end
                S_RQ:   if (rq_vld) begin        // rmem[cellno] wurde oben geschrieben
                            if (cellno == nbatch - 1) begin
                                done <= 1'b1; busy <= 1'b0; irq <= 1'b1; st <= S_IDLE;
                                rq_rd_req <= 1'b1;         // 0x07 fuer letzte Zelle refreshen
                            end else begin
                                cellno <= cellno + 1'b1;   // nächste Zelle:
                                idx   <= 0;                // Chunks von vorn,
                                abase <= abase + nchunk;   // nächster Patch in A
                                st    <= S_RUN;
                            end
                        end
            endcase
        end
    end

    // ---- Leseport (kombinatorisch) ----
    always @* begin
        rdata = 32'd0;
        case (addr)
            8'h01: rdata = {30'd0, done, busy};
            8'h02: rdata = {{(32-(AW+1)){1'b0}}, nchunk};
            8'h03: rdata = {23'd0, cfg_relu, 3'd0, cfg_shift};
            8'h04: rdata = {{24{res_q[7]}}, res_q};
            8'h05: rdata = res_acc;
            8'h07: rdata = {{24{rq_read_r[7]}}, rq_read_r};
            8'h08: rdata = rq_m0;
            8'h09: rdata = rq_bias;
            8'h0A: rdata = rq_zp;
            8'h0B: rdata = {{25{rq_shift[6]}}, rq_shift};
            8'h0C: rdata = {{(32-(AW+1)){1'b0}}, nbatch};
            default: begin
                if (addr >= 8'h40 && addr < 8'h40 + DEPTH)
                    rdata = amem[addr - 8'h40];
                else if (addr >= 8'h80 && addr < 8'h80 + DEPTH)
                    rdata = wmem[addr - 8'h80];
                else if (addr >= 8'hC0 && addr < 8'hC0 + DEPTH)
                    rdata = rmem[addr - 8'hC0];
            end
        endcase
    end
endmodule
`default_nettype wire
