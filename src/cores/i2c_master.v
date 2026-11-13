// i2c_master – einfacher I²C-Master für die NanoSipeed IDE
// Byte-orientiert: ein Kommando führt eine komplette Transaktion aus.
//   start_wr: START, Adresse+W, 1 Datenbyte, STOP
//   start_rd: START, Adresse+R, 1 Datenbyte lesen (NACK), STOP
// SDA ist Open-Drain (extern/Pull-Up nötig), SCL treibt der Master (kein Clock-
// Stretching). Jede Viertel-Bitzeit = DIV Takte. ackerr=1, wenn ein ACK fehlt.
`default_nettype none

module i2c_master #(parameter DIV = 64) (
    input  wire       clk,
    input  wire       start_wr,
    input  wire       start_rd,
    input  wire [6:0] addr,
    input  wire [7:0] wdata,
    output reg  [7:0] rdata,
    output reg        busy,
    output reg        ackerr,
    output reg        scl,
    inout  wire       sda
);
    localparam S_IDLE=3'd0, S_STA=3'd1, S_SEND=3'd2, S_ACK=3'd3,
               S_RECV=3'd4, S_PACK=3'd5, S_STO=3'd6;

    reg        sda_oe = 1'b0;      // 1 => SDA aktiv auf 0 ziehen
    assign sda = sda_oe ? 1'b0 : 1'bz;
    wire sda_i = sda;

    reg [2:0]  st = S_IDLE;
    reg [2:0]  step;
    reg [1:0]  ph;                 // Viertel-Phase 0..3
    reg [15:0] qt;                 // Viertel-Zeitgeber
    reg [3:0]  bcnt;               // Bitzähler
    reg [7:0]  shft;
    reg        reading;
    reg [6:0]  addr_r;
    reg [7:0]  wdata_r;

    initial begin scl = 1'b1; busy = 1'b0; ackerr = 1'b0; rdata = 8'h0; end

    wire prim_done = (ph == 2'd3) &&
        (((st == S_SEND || st == S_RECV) && bcnt == 4'd7) ||
         (st != S_SEND && st != S_RECV));

    always @(posedge clk) begin
        if (st == S_IDLE) begin
            scl <= 1'b1; sda_oe <= 1'b0;
            if (start_wr || start_rd) begin
                busy <= 1'b1; ackerr <= 1'b0; reading <= start_rd;
                addr_r <= addr; wdata_r <= wdata;
                step <= 3'd0; st <= S_STA; ph <= 2'd0; qt <= 16'd0; bcnt <= 4'd0;
            end
        end else if (qt != DIV - 1) begin
            qt <= qt + 16'd1;
        end else begin
            qt <= 16'd0;
            // --- Phasen-Aktionen ---
            case (st)
            S_STA: case (ph)
                0: begin sda_oe <= 1'b0; scl <= 1'b1; end
                1: scl <= 1'b1;
                2: sda_oe <= 1'b1;                 // SDA fällt bei SCL=1 => START
                3: scl <= 1'b0;
            endcase
            S_SEND: case (ph)
                0: begin scl <= 1'b0; sda_oe <= ~shft[7]; end
                1: scl <= 1'b1;
                2: ;
                3: begin scl <= 1'b0; shft <= {shft[6:0], 1'b0}; bcnt <= bcnt + 4'd1; end
            endcase
            S_ACK: case (ph)
                0: begin scl <= 1'b0; sda_oe <= 1'b0; end   // SDA freigeben
                1: scl <= 1'b1;
                2: if (sda_i) ackerr <= 1'b1;               // kein ACK
                3: scl <= 1'b0;
            endcase
            S_RECV: case (ph)
                0: begin scl <= 1'b0; sda_oe <= 1'b0; end
                1: scl <= 1'b1;
                2: shft <= {shft[6:0], sda_i};
                3: begin scl <= 1'b0; bcnt <= bcnt + 4'd1; end
            endcase
            S_PACK: case (ph)                               // NACK senden (SDA frei)
                0: begin scl <= 1'b0; sda_oe <= 1'b0; end
                1: scl <= 1'b1;
                2: ;
                3: scl <= 1'b0;
            endcase
            S_STO: case (ph)
                0: begin scl <= 1'b0; sda_oe <= 1'b1; end   // SDA low
                1: scl <= 1'b1;
                2: sda_oe <= 1'b0;                 // SDA steigt bei SCL=1 => STOP
                3: scl <= 1'b1;
            endcase
            endcase

            // --- Phasen-/Schritt-Fortschaltung ---
            if (prim_done) begin
                ph <= 2'd0; bcnt <= 4'd0;
                if (st == S_RECV) rdata <= shft;
                step <= step + 3'd1;
                if (!reading) begin
                    case (step + 3'd1)
                        1: begin st <= S_SEND; shft <= {addr_r, 1'b0}; end
                        2: st <= S_ACK;
                        3: begin st <= S_SEND; shft <= wdata_r; end
                        4: st <= S_ACK;
                        5: st <= S_STO;
                        default: begin st <= S_IDLE; busy <= 1'b0; end
                    endcase
                end else begin
                    case (step + 3'd1)
                        1: begin st <= S_SEND; shft <= {addr_r, 1'b1}; end
                        2: st <= S_ACK;
                        3: st <= S_RECV;
                        4: st <= S_PACK;
                        5: st <= S_STO;
                        default: begin st <= S_IDLE; busy <= 1'b0; end
                    endcase
                end
            end else begin
                ph <= ph + 2'd1;
            end
        end
    end
endmodule
