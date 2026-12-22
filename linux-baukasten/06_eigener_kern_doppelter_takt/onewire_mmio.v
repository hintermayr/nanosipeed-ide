// onewire_mmio - 1-Wire-Busmaster (Dallas/Maxim, z.B. DS18B20) als MMIO-Peripherie.
//
// Der 1-Wire-Bus ist Open-Drain: der Master zieht die Leitung nur nach LOW
// (oe=1) oder gibt sie frei (oe=0, externer Pull-up zieht HIGH). Dieses Modul
// kapselt die drei Grundoperationen byteweise:
//   RESET : langer Low-Puls, danach Presence-Abtastung (Slave zieht kurz LOW)
//   WRITE : 8 Zeit-Slots, Bitwert ueber Low-Dauer kodiert (0=lang, 1=kurz)
//   READ  : 8 Zeit-Slots, Master initiiert kurz LOW, Slave haelt fuer 0 LOW
// Bitreihenfolge LSB zuerst (1-Wire-Standard).
//
// Timing in Takten - alle Parameter, Default fuer 27 MHz (1 Takt = 37,04 ns):
//   RST_LOW    480 us -> 12960   (Reset-Low des Masters)
//   RST_SAMPLE  70 us ->  1890   (ab Freigabe: Presence abtasten)
//   RST_END    480 us -> 12960   (ab Freigabe: Slot-Ende)
//   W0_LOW      60 us ->  1620   (Low-Dauer Schreib-0)
//   W1_LOW       6 us ->   162   (Low-Dauer Schreib-1 / Lese-Init)
//   RD_SAMPLE   13 us ->   351   (ab Slot-Start: Lesebit abtasten)
//   SLOT        70 us ->  1890   (Gesamtlaenge eines Bit-Slots inkl. Recovery)
//
// Register (Offset = addr[7:0]):
//   0x00  W  CMD  : wdata[1:0]=op (0=RESET,1=WRITE,2=READ), wdata[15:8]=Schreibbyte
//   0x04  R  STAT : bit0=busy, bit1=presence (gueltig nach RESET)
//   0x08  R  DATA : zuletzt gelesenes Byte
//
// wen/ren Ein-Takt-Pulse (aus sc_access), rdata kombinatorisch im Zugriffstakt.
`default_nettype none

module onewire_mmio #(
    parameter RST_LOW    = 12960,
    parameter RST_SAMPLE = 1890,
    parameter RST_END    = 12960,
    parameter W0_LOW     = 1620,
    parameter W1_LOW     = 162,
    parameter RD_SAMPLE  = 351,
    parameter SLOT       = 1890
) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    output reg         ow_oe,      // 1 = Bus nach LOW ziehen
    input  wire        ow_in       // aktueller Buspegel
);
    localparam OP_RESET=2'd0, OP_WRITE=2'd1, OP_READ=2'd2;
    localparam S_IDLE=3'd0, S_RLOW=3'd1, S_RWAIT=3'd2, S_BLOW=3'd3, S_BWAIT=3'd4, S_DONE=3'd5;

    reg [2:0]  st;
    reg        busy, presence;
    reg [7:0]  tx, rx;
    reg [3:0]  bitn;
    reg [1:0]  op;
    reg [15:0] t;

    // Low-Dauer des aktuellen Bits
    wire [15:0] lowlen = (op == OP_READ) ? W1_LOW[15:0]
                       : (tx[bitn[2:0]] ? W1_LOW[15:0] : W0_LOW[15:0]);

    always @(posedge clk) begin
        if (!resetn) begin
            st <= S_IDLE; busy <= 1'b0; presence <= 1'b0; ow_oe <= 1'b0;
            tx <= 8'd0; rx <= 8'd0; bitn <= 4'd0; op <= 2'd0; t <= 16'd0;
        end else begin
            case (st)
                S_IDLE: begin
                    ow_oe <= 1'b0;
                    if (wen && addr[7:0] == 8'h00) begin
                        op   <= wdata[1:0];
                        tx   <= wdata[15:8];
                        bitn <= 4'd0; t <= 16'd0; busy <= 1'b1;
                        if (wdata[1:0] == OP_RESET) begin ow_oe <= 1'b1; st <= S_RLOW; end
                        else                        begin ow_oe <= 1'b1; st <= S_BLOW; end
                    end
                end
                // ---- RESET + Presence ----
                S_RLOW: begin
                    ow_oe <= 1'b1; t <= t + 16'd1;
                    if (t + 1 >= RST_LOW[15:0]) begin ow_oe <= 1'b0; t <= 16'd0; st <= S_RWAIT; end
                end
                S_RWAIT: begin
                    ow_oe <= 1'b0; t <= t + 16'd1;
                    if (t == RST_SAMPLE[15:0]) presence <= ~ow_in;   // Slave zieht LOW = present
                    if (t + 1 >= RST_END[15:0]) st <= S_DONE;
                end
                // ---- ein Bit-Slot (WRITE oder READ) ----
                S_BLOW: begin
                    ow_oe <= 1'b1; t <= t + 16'd1;
                    if (t + 1 >= lowlen) begin ow_oe <= 1'b0; st <= S_BWAIT; end
                end
                S_BWAIT: begin
                    ow_oe <= 1'b0; t <= t + 16'd1;
                    if (op == OP_READ && t == RD_SAMPLE[15:0]) rx[bitn[2:0]] <= ow_in;
                    if (t + 1 >= SLOT[15:0]) begin
                        t <= 16'd0;
                        if (bitn == 4'd7) st <= S_DONE;
                        else begin bitn <= bitn + 4'd1; ow_oe <= 1'b1; st <= S_BLOW; end
                    end
                end
                S_DONE: begin busy <= 1'b0; st <= S_IDLE; end
                default: st <= S_IDLE;
            endcase
        end
    end

    always @(*) begin
        case (addr[7:0])
            8'h04:   rdata = {30'b0, presence, busy};
            8'h08:   rdata = {24'b0, rx};
            default: rdata = 32'd0;
        endcase
    end
endmodule
`default_nettype wire
