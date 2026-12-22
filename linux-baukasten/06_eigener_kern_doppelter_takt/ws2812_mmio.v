// ws2812_mmio - WS2812/NeoPixel-Treiber als MMIO-Peripherie.
//
// Treibt eine Kette aus NLEDS seriellen RGB-LEDs (WS2812/WS2812B, SK6812) ueber
// EINEN Datenpin. Die LEDs erwarten je 24 Bit, MSB zuerst, in der Reihenfolge
// G7..G0 R7..R0 B7..B0 (GRB). Ein Bit ist ein fester 1,25-us-Rahmen, dessen
// High-Anteil den Wert kodiert; danach haelt eine lange Low-Phase (>50 us) das
// Bild ("Reset"/Latch).
//
// Timing in Takten (Default fuer 27 MHz, 1 Takt = 37,04 ns):
//   T0H = 0,40 us -> 11 Takte      (Bit 0 High)
//   T1H = 0,80 us -> 22 Takte      (Bit 1 High)
//   TBIT= 1,25 us -> 34 Takte      (ganzer Bit-Rahmen)   -> T0L=23, T1L=12 Takte
//   TRST> 50  us -> 1500 Takte     (Latch/Reset-Luecke)
// Alle vier sind Parameter: die Testbench setzt kleine Werte fuer schnelle Sims.
//
// Register (Offset = addr[7:0]):
//   0x00  W  PIXEL : wdata[23:0] -> pixram[idx] (GRB), danach idx++ (wrap NLEDS)
//   0x04  W  INDEX : idx = wdata (Schreib-/kein Sendezeiger)
//   0x08  W  START : bei !busy Uebertragung der ersten COUNT Pixel starten
//   0x0C  R  STAT  : bit0 = busy
//   0x10  W  COUNT : Anzahl zu sendender LEDs (1..NLEDS); 0 -> NLEDS
//   0x14  R  COUNT : zuletzt gesetzte COUNT (Rueckleseregister)
//
// wen/ren sind Ein-Takt-Pulse (aus sc_access), rdata ist kombinatorisch im
// Zugriffstakt gueltig - exakt die Semantik des SoC-Lese-Mux.
`default_nettype none

module ws2812_mmio #(
    parameter NLEDS  = 8,
    parameter T0H    = 11,
    parameter T1H    = 22,
    parameter TBIT   = 34,
    parameter TRST   = 1500
) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    output reg         dout        // serielle WS2812-Datenleitung
);
    localparam IW = (NLEDS <= 1) ? 1 : $clog2(NLEDS);

    // Pixelspeicher (24 Bit GRB je LED)
    reg [23:0] pixram [0:NLEDS-1];
    reg [IW:0] idx;                 // ein Bit breiter -> Wrap-Vergleich eindeutig
    reg [IW:0] count;               // aktive LED-Anzahl fuer den naechsten Sendevorgang

    // Sende-FSM
    localparam S_IDLE=2'd0, S_HIGH=2'd1, S_LOW=2'd2, S_RST=2'd3;
    reg [1:0]  state;
    reg [IW:0] ledpos;              // aktuelle LED im Sendevorgang
    reg [4:0]  bitpos;              // 23..0, aktuelles Bit der LED
    reg [23:0] cur;                 // Schieberegister der aktuellen LED
    reg [15:0] tcnt;                // Takt-Zaehler innerhalb der Phase
    reg [15:0] thigh;              // High-Dauer des laufenden Bits (T0H oder T1H)
    wire       busy = (state != S_IDLE);

    // effektive Sendelaenge: COUNT oder - falls 0 - alle NLEDS
    wire [IW:0] send_n = (count == 0) ? NLEDS[IW:0] : count;

    integer i;
    always @(posedge clk) begin
        if (!resetn) begin
            idx <= 0; count <= 0; state <= S_IDLE; dout <= 1'b0;
            ledpos <= 0; bitpos <= 5'd0; tcnt <= 16'd0; cur <= 24'd0; thigh <= 16'd0;
        end else begin
            // -------- Registerzugriffe (nur Schreiben beeinflusst Zustand) --------
            if (wen) begin
                case (addr[7:0])
                    8'h00: begin
                        pixram[idx[IW-1:0]] <= wdata[23:0];
                        idx <= (idx + 1'b1 >= NLEDS) ? 0 : idx + 1'b1;
                    end
                    8'h04: idx   <= wdata[IW:0];
                    8'h10: count <= wdata[IW:0];
                    // 0x08 START wird unten behandelt (nur wenn !busy)
                    default: ;
                endcase
            end

            // -------- Sende-FSM --------
            case (state)
                S_IDLE: begin
                    dout <= 1'b0;
                    if (wen && addr[7:0] == 8'h08 && send_n != 0) begin
                        ledpos <= 0;
                        cur    <= pixram[0];
                        bitpos <= 5'd23;
                        thigh  <= pixram[0][23] ? T1H[15:0] : T0H[15:0];
                        tcnt   <= 16'd0;
                        dout   <= 1'b1;
                        state  <= S_HIGH;
                    end
                end
                S_HIGH: begin
                    dout <= 1'b1;
                    if (tcnt + 1 >= thigh) begin
                        dout  <= 1'b0;
                        state <= S_LOW;
                        tcnt  <= tcnt + 16'd1;   // weiterzaehlen bis TBIT
                    end else begin
                        tcnt <= tcnt + 16'd1;
                    end
                end
                S_LOW: begin
                    dout <= 1'b0;
                    if (tcnt + 1 >= TBIT[15:0]) begin
                        // Bit fertig
                        if (bitpos != 5'd0) begin
                            // naechstes Bit derselben LED
                            bitpos <= bitpos - 5'd1;
                            thigh  <= cur[bitpos-1] ? T1H[15:0] : T0H[15:0];
                            tcnt   <= 16'd0;
                            dout   <= 1'b1;
                            state  <= S_HIGH;
                        end else if (ledpos + 1 < send_n) begin
                            // naechste LED
                            ledpos <= ledpos + 1'b1;
                            cur    <= pixram[ledpos + 1'b1];
                            bitpos <= 5'd23;
                            thigh  <= pixram[ledpos + 1'b1][23] ? T1H[15:0] : T0H[15:0];
                            tcnt   <= 16'd0;
                            dout   <= 1'b1;
                            state  <= S_HIGH;
                        end else begin
                            // alle LEDs raus -> Latch-Luecke
                            tcnt  <= 16'd0;
                            state <= S_RST;
                        end
                    end else begin
                        tcnt <= tcnt + 16'd1;
                    end
                end
                S_RST: begin
                    dout <= 1'b0;
                    if (tcnt + 1 >= TRST[15:0]) state <= S_IDLE;
                    else tcnt <= tcnt + 16'd1;
                end
            endcase
        end
    end

    // Kombinatorischer Lesewert (gueltig im Zugriffstakt)
    always @(*) begin
        case (addr[7:0])
            8'h0C:   rdata = {31'b0, busy};
            8'h14:   rdata = {{(31-IW){1'b0}}, count};
            default: rdata = 32'd0;
        endcase
    end
endmodule
`default_nettype wire
