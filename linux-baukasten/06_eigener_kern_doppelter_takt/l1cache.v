// l1cache.v – Unified Direct-Mapped L1-Cache fuer den SDRAM-Bereich des eigenen
// RISC-V-SoC. Sitzt zwischen dem Kern-Speicherbus (is_sdram-Zugriffe) und dem
// sdram32-Controller und ersetzt die bisherige Einzelwort-Zugriffs-FSM.
//
// Ziel: der Kern stallt sonst bei JEDEM SDRAM-Zugriff (Fetch/Load/Store) viele
// Takte. Der Cache bedient Treffer aus On-Chip-BRAM in wenigen Takten -> deutlich
// mehr effektive Rechenleistung beim selben Systemtakt.
//
// KOHAERENZ (ohne fence.i, ohne Snooping): In diesem SoC schreibt AUSSCHLIESSLICH
// die CPU ins SDRAM (SD/Ethernet nutzen MMIO-Puffer, die die CPU kopiert; kein DMA
// ins SDRAM). Daher genuegt WRITE-THROUGH + INVALIDATE-ON-WRITE: jeder Store geht
// sofort ins SDRAM und entwertet die betroffene Cache-Zeile -> der naechste Lese-/
// Fetch-Zugriff holt die Zeile frisch. Ein unified Cache (I+D gemeinsam) hat zudem
// kein I/D-Kohaerenzproblem bei selbstmodifizierendem / eingelagertem Code.
//
// Konfiguration: 256 Zeilen x 4 Woerter (16 B) = 4 KB Daten (BRAM). Tags+Valid in
// Flipflops. Nur Wortadressen (AW Bit) des SDRAM; MMIO/BRAM laufen unveraendert
// ueber den sc_*-Pfad im Top und erreichen diesen Cache nie.
//
// sdram32-Handshake: Einzelwort, req->ready. WICHTIG: req MUSS zwischen zwei
// Transaktionen >=1 Takt low sein (sdram32: "if(!req) armed<=1"), sonst wird der
// naechste Request ignoriert. Deshalb pro gelesenem Fill-Wort ein Gap-Takt.
`default_nettype none

module l1cache #(parameter AW = 21) (
    input  wire             clk, resetn,
    // Upstream: Kern-Bus (nur is_sdram-Zugriffe gelangen hierher)
    input  wire             req,          // = mem_valid && is_sdram
    input  wire             we,           // = (mem_wstrb != 0)
    input  wire [3:0]       wstrb,
    input  wire [AW-1:0]    word_addr,    // Wortadresse ins SDRAM
    input  wire [31:0]      wdata,
    output reg              ready,        // 1-Takt-Puls (wie bisher sdram_ready)
    output reg  [31:0]      rdata,
    // Downstream: sdram32-Controller
    output reg              sd_req, sd_we,
    output reg  [3:0]       sd_wmask,
    output reg  [AW-1:0]    sd_addr,
    output reg  [31:0]      sd_wdata,
    input  wire             sd_ready,
    input  wire [31:0]      sd_rdata,
    // Diagnose (wie bisher: SDRAM-Timeout-Statusregister im Top)
    output reg  [15:0]      sdto_count,
    output reg  [AW-1:0]    sdto_addr,
    output reg              sdto_we
);
    localparam IDXW  = 8;                 // 256 Zeilen
    localparam LINEW = 2;                 // 4 Woerter/Zeile
    localparam TAGW  = AW - IDXW - LINEW;  // 21-8-2 = 11

    wire [LINEW-1:0] a_woff = word_addr[LINEW-1:0];
    wire [IDXW-1:0]  a_idx  = word_addr[LINEW+IDXW-1:LINEW];
    wire [TAGW-1:0]  a_tag  = word_addr[AW-1:LINEW+IDXW];

    reg [TAGW-1:0] tag_arr [0:(1<<IDXW)-1];
    reg            val_arr [0:(1<<IDXW)-1];

    // Daten-BRAM: 256*4 = 1024 Woerter, registrierter Lesezugriff
    reg [31:0] cdata [0:(1<<(IDXW+LINEW))-1];
    reg [IDXW+LINEW-1:0] bram_a;
    reg                  bram_we;
    reg [31:0]           bram_d;
    reg [31:0]           bram_q;
    always @(posedge clk) begin
        if (bram_we) cdata[bram_a] <= bram_d;
        bram_q <= cdata[bram_a];
    end

    // Gelatchter Request
    reg [TAGW-1:0]  c_tag;
    reg [IDXW-1:0]  c_idx;
    reg [LINEW-1:0] c_woff;
    reg             c_we;
    reg [3:0]       c_wstrb;
    reg [31:0]      c_wdata;
    reg [LINEW-1:0] fillcnt;
    reg [31:0]      rcap;
    reg [10:0]      to_cnt;

    wire hit = val_arr[c_idx] && (tag_arr[c_idx] == c_tag);

    localparam SDTO = 11'd1023;
    localparam S_IDLE=0, S_LOOK=1, S_FREQ=2, S_FGAP=3, S_WREQ=4, S_GAP=5, S_HIT=6;
    reg [2:0] st;
    integer i;

    always @(posedge clk) begin
        if (!resetn) begin
            st<=S_IDLE; sd_req<=1'b0; sd_we<=1'b0; ready<=1'b0; bram_we<=1'b0;
            sdto_count<=16'd0; sdto_addr<={AW{1'b0}}; sdto_we<=1'b0; fillcnt<=2'd0; to_cnt<=11'd0;
            for (i=0;i<(1<<IDXW);i=i+1) val_arr[i]<=1'b0;
        end else begin
            ready<=1'b0; bram_we<=1'b0;
            case (st)
                S_IDLE: begin
                    sd_req<=1'b0;
                    if (req) begin
                        c_tag<=a_tag; c_idx<=a_idx; c_woff<=a_woff;
                        c_we<=we; c_wstrb<=wstrb; c_wdata<=wdata;
                        bram_a<=word_addr[IDXW+LINEW-1:0];   // {idx,woff} -> Treffer-Lesewort
                        to_cnt<=11'd0;
                        st<=S_LOOK;
                    end
                end
                S_LOOK: begin
                    if (!c_we) begin
                        // Treffer: bram_q ist erst EINEN Takt spaeter gueltig (sync-BRAM,
                        // Adresse in S_IDLE gesetzt). Deshalb ueber S_HIT warten, statt
                        // hier den noch stale Wert zu liefern.
                        if (hit) begin st<=S_HIT; end
                        else begin
                            fillcnt<=2'd0;
                            sd_addr<={c_tag,c_idx,2'b00}; sd_we<=1'b0; sd_wmask<=4'hF; sd_req<=1'b1;
                            to_cnt<=11'd0; st<=S_FREQ;
                        end
                    end else begin
                        // Store: write-through + Zeile invalidieren
                        sd_addr<={c_tag,c_idx,c_woff}; sd_we<=1'b1; sd_wmask<=c_wstrb;
                        sd_wdata<=c_wdata; sd_req<=1'b1;
                        if (hit) val_arr[c_idx]<=1'b0;
                        to_cnt<=11'd0; st<=S_WREQ;
                    end
                end
                S_FREQ: begin
                    to_cnt<=to_cnt+11'd1;
                    if (sd_ready) begin
                        bram_a<={c_idx,fillcnt}; bram_d<=sd_rdata; bram_we<=1'b1;   // Fill-Wort speichern
                        if (fillcnt==c_woff) rcap<=sd_rdata;                        // angefragtes Wort merken
                        sd_req<=1'b0;                                                // req low -> sdram re-armt
                        st<=S_FGAP;
                    end else if (to_cnt>=SDTO) begin
                        sd_req<=1'b0; rdata<=32'hBADC0DE1; ready<=1'b1;
                        sdto_count<=sdto_count+16'd1; sdto_addr<=sd_addr; sdto_we<=1'b0;
                        st<=S_GAP;                                                   // Zeile NICHT validieren
                    end
                end
                S_FGAP: begin
                    if (fillcnt==2'd3) begin
                        tag_arr[c_idx]<=c_tag; val_arr[c_idx]<=1'b1;   // Zeile komplett -> gueltig
                        rdata<=rcap; ready<=1'b1; st<=S_GAP;
                    end else begin
                        fillcnt<=fillcnt+2'd1;
                        sd_addr<={c_tag,c_idx,(fillcnt+2'd1)};         // naechstes Wort der Zeile
                        sd_we<=1'b0; sd_wmask<=4'hF; sd_req<=1'b1;
                        to_cnt<=11'd0; st<=S_FREQ;
                    end
                end
                S_WREQ: begin
                    to_cnt<=to_cnt+11'd1;
                    if (sd_ready) begin sd_req<=1'b0; ready<=1'b1; st<=S_GAP; end
                    else if (to_cnt>=SDTO) begin
                        sd_req<=1'b0; ready<=1'b1;
                        sdto_count<=sdto_count+16'd1; sdto_addr<=sd_addr; sdto_we<=1'b1;
                        st<=S_GAP;
                    end
                end
                S_HIT: begin rdata<=bram_q; ready<=1'b1; st<=S_GAP; end  // bram_q jetzt gueltig
                S_GAP: st<=S_IDLE;                                     // genau EIN Gap-Takt (Doppelstart-Schutz)
                default: st<=S_IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
