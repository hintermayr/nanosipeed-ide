// onewire_slave_model - einfaches 1-Wire-Slave-Modell (DS18B20-artig) NUR fuer
// die Simulation. Kein synthetisierbarer Produktivcode. Reagiert open-drain auf
// dem gemeinsamen Bus (zieht per s_oe nach LOW).
//
// Von der Testbench gesteuert (smode), dann mit s_arm (1-Takt-Puls) scharfschalten:
//   smode 0 RESET : wartet Reset-Low ab, gibt nach Freigabe einen Presence-Puls
//   smode 1 RECV  : empfaengt 8 Bit (LSB zuerst) -> s_rx, s_rx_valid=1
//   smode 2 SEND  : sendet s_tx (LSB zuerst): fuer Bit 0 Bus halten, fuer 1 freigeben
//
// Timing-Parameter passend zum Master (kleine Werte in der Sim).
`default_nettype none

module onewire_slave_model #(
    parameter PRES_DELAY = 2,
    parameter PRES_WIDTH = 15,
    parameter RD_SAMPLE  = 4,     // Abtastpunkt eingehender Schreibbits (ab Slot-Start)
    parameter SLOT       = 19,
    parameter HOLD       = 12     // Low-Haltedauer fuer gesendete 0 (> Master-RD_SAMPLE, < SLOT)
) (
    input  wire       clk,
    input  wire       resetn,
    input  wire [1:0] smode,
    input  wire       s_arm,
    input  wire [7:0] s_tx,
    input  wire       ow_in,     // Buspegel
    output reg        s_oe,      // 1 = Bus nach LOW
    output reg [7:0]  s_rx,
    output reg        s_rx_valid
);
    localparam W_FALL=0, W_RISE=1, PRES_W=2, PRES_D=3, SLOTW=4, DONE=5;
    reg [2:0]  st;
    reg [15:0] t;
    reg [3:0]  bitn;
    reg        prevbus;
    reg        curbit;

    always @(posedge clk) begin
        if (!resetn) begin
            st <= DONE; s_oe <= 1'b0; t <= 0; bitn <= 0; s_rx <= 0; s_rx_valid <= 0; prevbus <= 1'b1;
        end else begin
            prevbus <= ow_in;
            if (s_arm) begin
                s_oe <= 1'b0; t <= 0; bitn <= 0; s_rx_valid <= 1'b0;
                st <= W_FALL;          // in allen Modi: erst auf Master-Low warten
            end else begin
                case (st)
                    W_FALL: begin
                        // fallende Flanke = Master zieht LOW
                        if (prevbus && !ow_in) begin
                            t <= 0;
                            if (smode == 2'd0) st <= W_RISE;        // RESET: auf Freigabe warten
                            else if (smode == 2'd1) st <= SLOTW;    // RECV
                            else begin                               // SEND
                                curbit <= s_tx[bitn[2:0]];
                                s_oe   <= ~s_tx[bitn[2:0]];          // 0 -> LOW ziehen
                                st     <= SLOTW;
                            end
                        end
                    end
                    // ---- RESET: nach Freigabe Presence-Puls ----
                    W_RISE: begin
                        if (!prevbus && ow_in) begin t <= 0; st <= PRES_D; end
                    end
                    PRES_D: begin
                        t <= t + 16'd1;
                        if (t + 1 >= PRES_DELAY[15:0]) begin s_oe <= 1'b1; t <= 0; st <= PRES_W; end
                    end
                    PRES_W: begin
                        s_oe <= 1'b1; t <= t + 16'd1;
                        if (t + 1 >= PRES_WIDTH[15:0]) begin s_oe <= 1'b0; st <= DONE; end
                    end
                    // ---- ein Bit-Slot (RECV oder SEND) ----
                    SLOTW: begin
                        t <= t + 16'd1;
                        if (smode == 2'd1 && t == RD_SAMPLE[15:0])
                            s_rx[bitn[2:0]] <= ow_in;                // Schreibbit abtasten
                        if (smode == 2'd2 && s_oe && (t + 1 >= HOLD[15:0]))
                            s_oe <= 1'b0;                            // gesendete 0 wieder freigeben
                        if (t + 1 >= SLOT[15:0]) begin
                            if (bitn == 4'd7) begin
                                if (smode == 2'd1) s_rx_valid <= 1'b1;
                                st <= DONE;
                            end else begin
                                bitn <= bitn + 4'd1;
                                st <= W_FALL;
                            end
                        end
                    end
                    DONE: s_oe <= 1'b0;
                    default: st <= DONE;
                endcase
            end
        end
    end
endmodule
`default_nettype wire
