// irnec_mmio - IR-Fernbedienungsempfaenger (NEC-Protokoll) als MMIO-Peripherie.
//
// Eingang ir_in ist der demodulierte Ausgang eines 38-kHz-IR-Empfaengers (TSOP),
// AKTIV-LOW: Ruhe = HIGH, Traegerburst ("Mark") = LOW. Das Modul misst die
// Laengen von Mark/Space und dekodiert einen NEC-Rahmen:
//   Leader  : 9 ms Mark + 4,5 ms Space   (2,25 ms Space = Repeat-Code)
//   32 Bit  : je 560 us Mark + Space; Space 560 us = 0, 1690 us = 1 (LSB zuerst)
//   Abschluss: 560 us Mark
// Reihenfolge der 32 Bit: Adresse, ~Adresse, Kommando, ~Kommando -> landen in
// DATA[7:0], DATA[15:8], DATA[23:16], DATA[31:24].
//
// Schwellen/Zeiten in Takten - alle Parameter, Default fuer 27 MHz (1 us = 27 Takte):
//   LEAD_MARK_MIN   6,0 ms -> 162000   (Mark laenger -> Leader)
//   LEAD_SPACE_MID  3,375ms->  91125   (Space darueber -> Datenrahmen, darunter -> ggf. Repeat)
//   LEAD_SPACE_MIN  1,5 ms ->  40500   (Space mind. -> Repeat, sonst ungueltig)
//   BIT_MID         1,125ms->  30375   (Bit-Space darueber -> 1, sonst 0)
//
// Register (Offset = addr[7:0]):
//   0x00  R  DATA : letztes 32-Bit-Frame; Lesen loescht ready/repeat
//   0x04  R  STAT : bit0=ready (neues Frame), bit1=repeat, bit2=err
`default_nettype none

module irnec_mmio #(
    parameter DW             = 20,
    parameter LEAD_MARK_MIN  = 162000,
    parameter LEAD_SPACE_MID = 91125,
    parameter LEAD_SPACE_MIN = 40500,
    parameter BIT_MID        = 30375
) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    input  wire        ir_in       // demoduliert, aktiv-LOW
);
    localparam S_IDLE=3'd0, S_LMARK=3'd1, S_LSPACE=3'd2, S_BMARK=3'd3, S_BSPACE=3'd4;

    // 2-FF-Synchronizer
    reg [1:0] irs;
    always @(posedge clk) irs <= {irs[0], ir_in};
    wire ir   = irs[1];          // Ruhe = 1
    wire mark = ~ir;             // 1 = Burst

    reg        mark_p;
    reg [DW-1:0] dur;            // Laenge des aktuellen Pegels
    reg [2:0]  st;
    reg [4:0]  bitn;
    reg [31:0] shft;
    reg [31:0] frame;
    reg        ready, repeated, err;

    wire space_end = (!mark_p &&  mark);   // Space zu Ende (neuer Burst)
    wire mark_end  = ( mark_p && !mark);   // Mark zu Ende (Burst vorbei)

    always @(posedge clk) begin
        if (!resetn) begin
            mark_p <= 1'b0; dur <= 0; st <= S_IDLE; bitn <= 0; shft <= 0;
            frame <= 0; ready <= 0; repeated <= 0; err <= 0;
        end else begin
            // Lesen von DATA loescht ready/repeat
            if (ren && addr[7:0] == 8'h00) begin ready <= 1'b0; repeated <= 1'b0; end

            mark_p <= mark;
            if (mark == mark_p) begin
                dur <= dur + 1'b1;
            end else begin
                dur <= 0;   // Pegelwechsel -> neue Messung
                case (st)
                    S_IDLE: if (space_end) st <= S_LMARK;      // Burst beginnt
                    S_LMARK: if (mark_end) begin
                        if (dur >= LEAD_MARK_MIN[DW-1:0]) st <= S_LSPACE;
                        else                              st <= S_IDLE;
                    end
                    S_LSPACE: if (space_end) begin
                        if (dur >= LEAD_SPACE_MID[DW-1:0]) begin
                            bitn <= 0; shft <= 0; st <= S_BMARK;   // Datenrahmen
                        end else if (dur >= LEAD_SPACE_MIN[DW-1:0]) begin
                            repeated <= 1'b1; ready <= 1'b1; st <= S_IDLE;  // Repeat-Code
                        end else begin
                            err <= 1'b1; st <= S_IDLE;
                        end
                    end
                    S_BMARK: if (mark_end) st <= S_BSPACE;
                    S_BSPACE: if (space_end) begin
                        // Bit = (Space lang) ? 1 : 0, LSB zuerst einschieben
                        shft <= {(dur >= BIT_MID[DW-1:0]), shft[31:1]};
                        if (bitn == 5'd31) begin
                            frame <= {(dur >= BIT_MID[DW-1:0]), shft[31:1]};
                            ready <= 1'b1; repeated <= 1'b0; st <= S_IDLE;
                        end else begin
                            bitn <= bitn + 5'd1; st <= S_BMARK;
                        end
                    end
                    default: st <= S_IDLE;
                endcase
            end
        end
    end

    always @(*) begin
        case (addr[7:0])
            8'h00:   rdata = frame;
            8'h04:   rdata = {29'b0, err, repeated, ready};
            default: rdata = 32'd0;
        endcase
    end
endmodule
`default_nettype wire
