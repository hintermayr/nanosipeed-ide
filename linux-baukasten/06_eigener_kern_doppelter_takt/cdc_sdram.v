// cdc_sdram.v – Clock-Domain-Crossing-Bruecke zwischen dem L1-Cache (schnelle
// CPU-Taktdomaene `clk`) und dem sdram32-Controller (langsame, bewiesen-stabile
// SDRAM-Taktdomaene `mclk`, z.B. 36 MHz).
//
// WARUM: Der Flaschenhals ist die SDRAM-Lesedatenabtastung (analog, ~36 MHz-Wand),
// nicht die CPU-Logik (soc.clk-Fmax ~66 MHz). Trennt man beide Takte, darf der Kern
// hochdrehen, waehrend das SDRAM im sicheren Takt bleibt. Diese Bruecke ist das
// Bindeglied: nur der langsame Teil klopft ans SDRAM.
//
// PROTOKOLL: Der sdram32/Cache-Handshake ist SINGLE-OUTSTANDING (ein req -> ein
// ready, req muss zwischen Transaktionen kurz low sein). Fuer eine einzelne, in
// sich stabile Transaktion genuegt daher ein Toggle-/Request-Acknowledge-Handshake
// mit Doppel-Flip-Flop-Synchronisierern (Multi-Cycle-Path-Formulierung):
//   * Nur EIN Toggle-Bit quert je Richtung durch Synchronisierer (metastabilsicher).
//   * Die Busse (Adresse/Daten/rdata) werden vom Sender stabil gehalten, solange der
//     Toggle propagiert und bis das Ack zurueck ist -> die andere Seite darf sie
//     direkt und gefahrlos abtasten (sie aendern sich in diesem Fenster nie).
// So ist die Querung korrekt, unabhaengig vom Phasenverhaeltnis der beiden Takte.
`default_nettype none

module cdc_sdram #(parameter AW = 21) (
    // ---- CPU-Domaene (schnell): Seite zum L1-Cache ----
    input  wire            clk, resetn,
    input  wire            c_req,        // = sd_req des Cache
    input  wire            c_we,
    input  wire [3:0]      c_wmask,
    input  wire [AW-1:0]   c_addr,
    input  wire [31:0]     c_wdata,
    output reg             c_ready,      // 1-Takt-Puls in CPU-Domaene (= sd_ready)
    output reg  [31:0]     c_rdata,
    // ---- SDRAM-Domaene (langsam): Seite zum sdram32 ----
    input  wire            mclk, mresetn,
    output reg             m_req,
    output reg             m_we,
    output reg  [3:0]      m_wmask,
    output reg  [AW-1:0]   m_addr,
    output reg  [31:0]     m_wdata,
    input  wire            m_ready,
    input  wire [31:0]     m_rdata
);
    // ---- Quer-Signale (ein Bit je Richtung) ----
    reg  req_tgl;          // CPU-Domaene: kippt bei jedem neuen Request
    reg  ack_tgl;          // MEM-Domaene: kippt bei jedem fertigen Request

    // Stabil gehaltene Nutzlast (CPU->MEM), unveraendert waehrend der Transaktion
    reg [AW-1:0] hold_addr;
    reg          hold_we;
    reg [3:0]    hold_wmask;
    reg [31:0]   hold_wdata;
    // Stabil gehaltenes Leseergebnis (MEM->CPU)
    reg [31:0]   rdata_hold;

    // =================== CPU-Domaene ===================
    reg        busy, armed;
    reg [1:0]  ack_sync;   // Doppel-Flip-Flop fuer ack_tgl
    reg        ack_seen;
    always @(posedge clk) begin
        if (!resetn) begin
            req_tgl<=1'b0; busy<=1'b0; armed<=1'b0; c_ready<=1'b0;
            ack_sync<=2'b00; ack_seen<=1'b0; c_rdata<=32'd0;
        end else begin
            c_ready  <= 1'b0;
            ack_sync <= {ack_sync[0], ack_tgl};     // synchronisieren
            if (!c_req) armed <= 1'b1;              // req muss erst low gewesen sein
            // neuen Request starten (Nutzlast latchen, Toggle kippen)
            if (c_req && armed && !busy) begin
                hold_addr<=c_addr; hold_we<=c_we; hold_wmask<=c_wmask; hold_wdata<=c_wdata;
                req_tgl<=~req_tgl; busy<=1'b1; armed<=1'b0;
            end
            // Abschluss: Ack hat gekippt -> Ergebnis uebernehmen, ready pulsen
            if (busy && (ack_sync[1] != ack_seen)) begin
                ack_seen<=ack_sync[1];
                c_rdata <= rdata_hold;              // stabil gehalten in MEM-Domaene
                c_ready <= 1'b1;
                busy    <= 1'b0;
            end
        end
    end

    // =================== MEM-Domaene ===================
    reg [1:0] req_sync;    // Doppel-Flip-Flop fuer req_tgl
    reg       req_seen;
    reg       mstate;      // 0 = idle, 1 = warte auf sdram32-ready
    localparam M_IDLE=1'b0, M_WAIT=1'b1;
    always @(posedge mclk) begin
        if (!mresetn) begin
            ack_tgl<=1'b0; req_sync<=2'b00; req_seen<=1'b0;
            m_req<=1'b0; m_we<=1'b0; m_wmask<=4'd0; m_addr<={AW{1'b0}}; m_wdata<=32'd0;
            rdata_hold<=32'd0; mstate<=M_IDLE;
        end else begin
            req_sync <= {req_sync[0], req_tgl};     // synchronisieren
            case (mstate)
                M_IDLE: begin
                    m_req <= 1'b0;                  // >=1 Takt low -> sdram32 re-armt
                    if (req_sync[1] != req_seen) begin
                        req_seen <= req_sync[1];
                        m_addr<=hold_addr; m_we<=hold_we; m_wmask<=hold_wmask; m_wdata<=hold_wdata;
                        m_req <= 1'b1;
                        mstate<= M_WAIT;
                    end
                end
                M_WAIT: begin
                    if (m_ready) begin
                        rdata_hold <= m_rdata;
                        m_req      <= 1'b0;
                        ack_tgl    <= ~ack_tgl;
                        mstate     <= M_IDLE;
                    end
                end
            endcase
        end
    end
endmodule
`default_nettype wire
