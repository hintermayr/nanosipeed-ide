// sdram.v – eigener SDR-SDRAM-Controller (Milestone M7) für den Tang Nano 20K
// (8 MB eingebettete SDRAM im GW2AR). Einfache, korrekte Closed-Page-Politik:
// je Zugriff ACTIVE -> READ/WRITE mit Auto-Precharge. Init-Sequenz (Precharge,
// 8x Auto-Refresh, Mode-Register) und periodischer Auto-Refresh. 16-Bit-Nutzer-
// seite (ein Wort je Zugriff); ein 32-Bit-SoC-Bus macht daraus zwei Transfers.
// Timings in Takten parametrierbar (klein für die Simulation).
//
// Verifiziert gegen ein Verhaltensmodell (sdram_model.v). Für den echten Einsatz
// müssen Geometrie/Timing an das konkrete GW2AR-SDRAM-Die angepasst werden.
`default_nettype none

module sdram #(
    parameter ROWBITS = 4,          // Zeilenadressbits (Sim: klein)
    parameter COLBITS = 4,          // Spaltenadressbits
    parameter BABITS  = 2,          // Bankbits
    parameter T_RCD   = 2,          // ACTIVE -> READ/WRITE
    parameter T_RP    = 2,          // Precharge
    parameter CL      = 2,          // CAS-Latenz (Lesen)
    parameter T_RFC   = 4,          // Refresh-Dauer
    parameter T_MRD   = 2,          // Mode-Register-Dauer
    parameter INIT_WAIT = 8,        // Power-up-Wartezeit (Sim: kurz)
    parameter REF_INTERVAL = 128    // Takte zwischen Auto-Refreshes
) (
    input  wire        clk,
    input  wire        resetn,
    // Nutzerseite
    input  wire        req,         // 1 = Zugriff anfordern (bis ready)
    input  wire        we,          // 1 = schreiben, 0 = lesen
    input  wire [BABITS+ROWBITS+COLBITS-1:0] addr,   // Wortadresse {bank,row,col}
    input  wire [15:0] wdata,
    output reg         ready,       // 1 Takt: Zugriff fertig (rdata gültig bei read)
    output reg  [15:0] rdata,
    // SDRAM-Pins
    output reg         sd_cke,
    output reg         sd_cs_n,
    output reg         sd_ras_n,
    output reg         sd_cas_n,
    output reg         sd_we_n,
    output reg  [1:0]  sd_ba,
    output reg  [12:0] sd_a,
    output reg  [1:0]  sd_dqm,
    inout  wire [15:0] sd_dq
);
    // Adresszerlegung
    localparam AW = BABITS+ROWBITS+COLBITS;
    wire [BABITS-1:0]  a_bank = addr[AW-1 -: BABITS];
    wire [ROWBITS-1:0] a_row  = addr[COLBITS +: ROWBITS];
    wire [COLBITS-1:0] a_col  = addr[0 +: COLBITS];

    // dq-Tristate (nur beim Schreiben treiben)
    reg        dq_oe;
    reg [15:0] dq_out;
    assign sd_dq = dq_oe ? dq_out : 16'bz;

    // Kommandos {ras,cas,we} bei cs=0
    localparam [2:0] C_NOP=3'b111, C_ACT=3'b011, C_READ=3'b101, C_WRITE=3'b100,
                     C_PRE=3'b010, C_REF=3'b001, C_MRS=3'b000;
    task cmd(input [2:0] c); begin
        sd_cs_n<=1'b0; sd_ras_n<=c[2]; sd_cas_n<=c[1]; sd_we_n<=c[0];
    end endtask
    task nop; begin sd_cs_n<=1'b0; sd_ras_n<=1'b1; sd_cas_n<=1'b1; sd_we_n<=1'b1; end endtask

    localparam S_INIT0=0, S_PRE_ALL=1, S_WPRE=2, S_REFI=3, S_WREF=4, S_MRS=5, S_WMRS=6,
               S_IDLE=7, S_ACT=8, S_WRCD=9, S_RDPRE=10, S_WCL=11, S_DONE=12, S_WWR=13,
               S_REF=14, S_WRFC=15;
    reg [4:0] state;
    reg [15:0] cnt;             // Wartezähler
    reg [3:0]  init_ref;        // Init-Refresh-Zähler
    reg [15:0] ref_timer;       // Zeit bis nächster Refresh
    reg        ref_due;
    reg        lat_we; reg [15:0] lat_wdata;
    reg [BABITS-1:0]  lat_bank;
    reg [COLBITS-1:0] lat_col;
    reg        armed;              // 1 = bereit für neue Anforderung (req war seit letztem Zugriff low)

    always @(posedge clk) begin
        if (!resetn) begin
            state<=S_INIT0; cnt<=INIT_WAIT; init_ref<=0; ref_timer<=REF_INTERVAL; ref_due<=0;
            ready<=0; dq_oe<=0; sd_cke<=0; sd_dqm<=2'b11; sd_ba<=0; sd_a<=0;
            sd_cs_n<=1; sd_ras_n<=1; sd_cas_n<=1; sd_we_n<=1; armed<=1'b1;
        end else begin
            ready<=1'b0; dq_oe<=1'b0; nop;
            sd_cke<=1'b1; sd_dqm<=2'b00;
            if (!req) armed <= 1'b1;        // req zurückgenommen -> bereit für nächsten Zugriff
            // Refresh-Timer
            if (ref_timer!=0) ref_timer<=ref_timer-16'd1; else ref_due<=1'b1;

            case (state)
                // ---- Init ----
                S_INIT0:  if (cnt!=0) cnt<=cnt-16'd1; else begin
                              cmd(C_PRE); sd_a[10]<=1'b1;           // Precharge all
                              cnt<=T_RP; state<=S_WPRE; end
                S_WPRE:   if (cnt!=0) cnt<=cnt-16'd1; else begin
                              cmd(C_REF); cnt<=T_RFC; init_ref<=init_ref+4'd1; state<=S_WREF; end
                S_WREF:   if (cnt!=0) cnt<=cnt-16'd1; else begin
                              if (init_ref<4'd8) begin cmd(C_REF); cnt<=T_RFC; init_ref<=init_ref+4'd1; end
                              else begin cmd(C_MRS); sd_ba<=2'b00;
                                   sd_a<= (CL<<4);   // Burst-Länge 1, sequenziell, CAS-Latenz CL
                                   cnt<=T_MRD; state<=S_WMRS; end
                          end
                S_WMRS:   if (cnt!=0) cnt<=cnt-16'd1; else state<=S_IDLE;

                // ---- Betrieb ----
                S_IDLE: begin
                    if (ref_due) begin
                        cmd(C_REF); ref_due<=1'b0; ref_timer<=REF_INTERVAL; cnt<=T_RFC; state<=S_WRFC;
                    end else if (req && armed) begin
                        armed<=1'b0;
                        cmd(C_ACT); sd_ba<=a_bank; sd_a<={{(13-ROWBITS){1'b0}}, a_row};
                        lat_we<=we; lat_wdata<=wdata; lat_bank<=a_bank; lat_col<=a_col;
                        cnt<=T_RCD; state<=S_WRCD;
                    end
                end
                S_WRCD: if (cnt!=0) cnt<=cnt-16'd1; else begin
                            sd_ba<=lat_bank;
                            // Spaltenadresse + A10=1 (Auto-Precharge)
                            sd_a<= {2'b00, 1'b1, {(10-COLBITS){1'b0}}, lat_col};
                            if (lat_we) begin cmd(C_WRITE); dq_oe<=1'b1; dq_out<=lat_wdata;
                                              cnt<=T_RP; state<=S_WWR; end
                            else        begin cmd(C_READ);  cnt<=CL;   state<=S_WCL; end
                        end
                S_WCL:  if (cnt!=0) cnt<=cnt-16'd1; else begin
                            rdata<=sd_dq; ready<=1'b1; cnt<=T_RP; state<=S_RDPRE; // tRP abwarten
                        end
                S_RDPRE:if (cnt!=0) cnt<=cnt-16'd1; else state<=S_IDLE;
                S_WWR:  if (cnt!=0) cnt<=cnt-16'd1; else begin ready<=1'b1; state<=S_IDLE; end
                S_WRFC: if (cnt!=0) cnt<=cnt-16'd1; else state<=S_IDLE;  // Refresh-Ende
                default: state<=S_IDLE;
            endcase
        end
    end
endmodule
