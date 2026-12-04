// ps2_host – bidirektionaler PS/2-Host (Empfang + Senden) für die NanoSipeed IDE
// CLK/DATA sind Open-Drain (inout): der Host zieht auf 0 oder gibt frei (Pull-Up).
// Empfang wie ps2_rx. Senden (Host->Gerät, z. B. Maus-Init 0xFF/0xF4):
//   1. CLK ~120 µs low ziehen (Inhibit)   2. DATA low = Startbit, CLK freigeben
//   3. an jeder fallenden Geräte-Taktflanke das nächste Bit (8 Daten LSB-first,
//      ungerade Parität), dann DATA freigeben (Stopp)   4. ACK-Bit vom Gerät lesen.
`default_nettype none

module ps2_host #(parameter INHIBIT = 3240) (   // 120 µs @27 MHz
    input  wire       clk,
    inout  wire       ps2_clk,
    inout  wire       ps2_data,
    // Senden
    input  wire       tx_start,
    input  wire [7:0] tx_byte,
    output reg        tx_busy,
    // Empfang
    output reg  [7:0] rx_data,
    output reg        rx_valid
);
    reg clk_oe = 1'b0, data_oe = 1'b0;      // 1 = aktiv auf 0 ziehen
    assign ps2_clk  = clk_oe  ? 1'b0 : 1'bz;
    assign ps2_data = data_oe ? 1'b0 : 1'bz;

    reg [1:0] csync = 2'b11, dsync = 2'b11;
    reg       cprev = 1'b1;
    wire fall = cprev && !csync[1];

    // Empfangs-Schieberegister
    reg [10:0] sh = 0;  reg [3:0] rcnt = 0;  reg [15:0] tout = 0;
    wire [10:0] sh_next = {dsync[1], sh[10:1]};

    // Sende-FSM
    localparam T_IDLE=2'd0, T_INH=2'd1, T_SEND=2'd2, T_ACK=2'd3;
    reg [1:0]  tstate = T_IDLE;
    reg [15:0] tcnt = 0;
    reg [8:0]  tframe = 0;   // {Parität, 8 Datenbits}
    reg [3:0]  tbit = 0;

    initial begin tx_busy=0; rx_data=0; rx_valid=0; end

    always @(posedge clk) begin
        rx_valid <= 1'b0;
        csync <= {csync[0], ps2_clk};
        dsync <= {dsync[0], ps2_data};
        cprev <= csync[1];

        case (tstate)
        // -------- Empfang (nur wenn nicht gesendet wird) --------
        T_IDLE: begin
            if (rcnt != 4'd0) tout <= tout + 16'd1; else tout <= 16'd0;
            if (&tout) rcnt <= 4'd0;
            if (fall) begin
                tout <= 16'd0;
                sh <= sh_next;
                if (rcnt == 4'd10) begin
                    rcnt <= 4'd0;
                    if (sh_next[0]==1'b0 && sh_next[10]==1'b1) begin rx_data <= sh_next[8:1]; rx_valid <= 1'b1; end
                end else rcnt <= rcnt + 4'd1;
            end
            if (tx_start) begin
                tx_busy <= 1'b1; tstate <= T_INH; tcnt <= 16'd0; clk_oe <= 1'b1; data_oe <= 1'b0;
                tframe <= {^(~tx_byte), tx_byte};   // ungerade Parität + Daten
                tbit <= 4'd0; rcnt <= 4'd0;
            end
        end
        // -------- Inhibit: CLK low halten --------
        T_INH: begin
            if (tcnt == INHIBIT-1) begin
                data_oe <= 1'b1;        // Startbit (DATA low)
                clk_oe  <= 1'b0;        // CLK freigeben
                tstate  <= T_SEND;
            end else tcnt <= tcnt + 16'd1;
        end
        // -------- Datenbits an fallenden Geräte-Taktflanken --------
        T_SEND: if (fall) begin
            if (tbit < 4'd8)      data_oe <= ~tframe[tbit];   // Datenbit (0 -> low ziehen)
            else if (tbit == 4'd8) data_oe <= ~tframe[8];     // Paritätsbit
            else begin data_oe <= 1'b0; tstate <= T_ACK; end  // Stopp: DATA freigeben
            tbit <= tbit + 4'd1;
        end
        // -------- ACK-Bit vom Gerät --------
        T_ACK: if (fall) begin
            tx_busy <= 1'b0;
            tstate  <= T_IDLE;          // dsync[1] == 0 wäre das ACK; wir fahren einfach fort
        end
        endcase
    end
endmodule
