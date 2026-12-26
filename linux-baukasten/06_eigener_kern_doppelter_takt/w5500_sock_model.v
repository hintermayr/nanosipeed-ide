// w5500_sock_model.v – erweitertes WIZnet-W5500-Verhaltensmodell (nur SIMULATION)
// mit SOCKET-Semantik (Socket 0), um den Socket-Treiber zu verifizieren:
//   - Common-Block (BSB=0): VERSIONR 0x0039 = 0x04, sonst Scratch.
//   - Socket-0-Register (BSB=1): Sn_MR 0x00, Sn_CR 0x01, Sn_SR 0x03,
//     Sn_TX_WR 0x24/0x25, Sn_RX_RSR 0x26/0x27, Sn_RX_RD 0x28/0x29.
//   - Socket-0-TX-Puffer (BSB=2): txbuf.  RX-Puffer (BSB=3): Loopback auf txbuf.
//   Kommandos in Sn_CR: OPEN(0x01)->Sn_SR=SOCK_INIT(0x13); SEND(0x20)->Sn_RX_RSR=Sn_TX_WR
//   (Loopback: gesendete Daten erscheinen im RX-Puffer); RECV(0x40)->Sn_RX_RSR=0.
// SPI Mode 0, VDM-Auto-Increment. Deckt den Treiber-Ablauf open/send/recv ab.
`default_nettype none

module w5500_sock_model (
    input  wire clk,
    input  wire cs_n,
    input  wire sck,
    input  wire mosi,
    output wire miso
);
    reg [7:0] common [0:255];
    reg [7:0] sreg   [0:255];
    reg [7:0] txbuf  [0:255];
    reg [7:0] ireg, oreg;
    reg [2:0] bc;
    reg [2:0] byi;
    reg [15:0] addr;
    reg [4:0]  bsb;
    reg        rwb, skipshift, psck;
    integer i;
    initial begin
        for (i=0;i<256;i=i+1) begin common[i]=0; sreg[i]=0; txbuf[i]=0; end
        common[8'h39]=8'h04;                      // VERSIONR
        bc=0; byi=0; oreg=0; ireg=0; skipshift=0; psck=0; addr=0; bsb=0; rwb=0;
    end
    assign miso = cs_n ? 1'b1 : oreg[7];

    function [7:0] rdstore(input [4:0] bb, input [7:0] a);
        case (bb)
            5'd0: rdstore = common[a];
            5'd1: rdstore = sreg[a];
            5'd2: rdstore = txbuf[a];
            5'd3: rdstore = txbuf[a];        // RX-Puffer = Loopback auf TX-Puffer
            default: rdstore = 8'h00;
        endcase
    endfunction

    task do_byte(input [7:0] full);
        reg [15:0] len;
        begin
            case (byi)
                3'd0: addr[15:8] <= full;
                3'd1: addr[7:0]  <= full;
                3'd2: begin
                    bsb <= full[7:3]; rwb <= full[2];
                    if (!full[2]) begin oreg <= rdstore(full[7:3], addr[7:0]); skipshift <= 1'b1; end
                end
                default: begin
                    if (rwb) begin
                        case (bsb)
                            5'd0: common[addr[7:0]] <= full;
                            5'd2: txbuf[addr[7:0]]  <= full;
                            5'd1: begin
                                sreg[addr[7:0]] <= full;
                                if (addr[7:0]==8'h01) begin            // Sn_CR: Kommando
                                    if (full==8'h01) sreg[8'h03] <= 8'h13;        // OPEN -> SOCK_INIT
                                    else if (full==8'h20) begin                   // SEND -> Loopback
                                        sreg[8'h26] <= sreg[8'h24];               // RX_RSR = TX_WR
                                        sreg[8'h27] <= sreg[8'h25];
                                    end else if (full==8'h40) begin               // RECV
                                        sreg[8'h26] <= 8'h00; sreg[8'h27] <= 8'h00;
                                    end
                                end
                            end
                            default: ;
                        endcase
                    end else begin
                        oreg <= rdstore(bsb, addr[7:0]+8'd1); skipshift <= 1'b1;
                    end
                    addr <= addr + 16'd1;
                end
            endcase
            if (byi < 3'd3) byi <= byi + 3'd1;
        end
    endtask

    always @(posedge clk) begin
        psck <= sck;
        if (cs_n) begin bc<=0; byi<=0; skipshift<=0; end
        else begin
            if (sck && !psck) begin
                if (bc==3'd7) begin do_byte({ireg[6:0], mosi}); bc<=0; end
                else begin ireg <= {ireg[6:0], mosi}; bc <= bc + 3'd1; end
            end
            if (!sck && psck) begin
                if (skipshift) skipshift <= 1'b0;
                else oreg <= {oreg[6:0], 1'b0};
            end
        end
    end
endmodule
