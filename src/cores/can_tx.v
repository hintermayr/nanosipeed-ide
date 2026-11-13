// can_tx – CAN-2.0A-Frame-Sender (NanoSipeed IDE)
// Erzeugt ein Standard-Datenframe: SOF, 11-Bit-ID, RTR/IDE/r0, DLC, Daten,
// CRC-15 (Poly 0x4599), Bit-Stuffing (SOF..CRC), CRC-Delimiter, ACK, EOF.
// Ein Sender, keine Arbitrierung/Fehlerbehandlung. Bitzeit = DIV Takte.
`default_nettype none

module can_tx #(parameter DIV = 8) (
    input  wire        clk,
    input  wire        rst,
    input  wire        start,          // Frame senden (wenn !busy)
    input  wire [10:0] id,
    input  wire [3:0]  dlc,            // 0..8 Datenbytes
    input  wire [63:0] data,           // data[7:0]=Byte0, data[15:8]=Byte1, ...
    output reg         can,            // Busleitung (rezessiv = 1)
    output reg         busy,
    output reg         done,
    output reg         bitstb          // Puls, wenn 'can' ein neues Busbit hält
);
    localparam LOGIC = 2'd0, CRCF = 2'd1, TAIL = 2'd2, FIN = 2'd3;

    // Datenbits MSB-first ab Byte0
    wire [63:0] dbits = { data[7:0], data[15:8], data[23:16], data[31:24],
                          data[39:32], data[47:40], data[55:48], data[63:56] };

    reg [82:0] frame;      // SOF, ID, RTR, IDE, r0, DLC, Daten
    reg [7:0]  nlog;       // gültige logische Bits = 19 + 8*dlc
    reg [14:0] crc;
    reg [1:0]  phase;
    reg [7:0]  li;
    reg [3:0]  ci, ti;
    reg [2:0]  scount;
    reg        slast;
    reg [15:0] dc = 0;
    reg        run = 1'b0;

    initial begin can = 1'b1; busy = 1'b0; done = 1'b0; bitstb = 1'b0; end

    function [14:0] crcnext;
        input [14:0] c;
        input b;
        reg x;
        begin
            x = b ^ c[14];
            crcnext = ({c[13:0], 1'b0}) ^ (x ? 15'h4599 : 15'h0000);
        end
    endfunction

    wire logbit = frame[82 - li[6:0]];
    wire crcbit = crc[14 - ci];

    always @(posedge clk) begin
        bitstb <= 1'b0;
        done   <= 1'b0;
        if (rst) begin
            can <= 1'b1; busy <= 1'b0; run <= 1'b0; dc <= 0;
        end else if (!run) begin
            can <= 1'b1;
            if (start) begin
                frame <= { 1'b0, id, 1'b0, 1'b0, 1'b0, dlc, dbits };
                nlog  <= 8'd19 + { 4'd0, dlc, 3'd0 };   // 19 + 8*dlc
                crc <= 15'd0; phase <= LOGIC; li <= 0; ci <= 0; ti <= 0;
                scount <= 3'd0; slast <= 1'b1; dc <= DIV - 1; run <= 1'b1; busy <= 1'b1;
            end
        end else begin
            if (dc == DIV - 1) begin
                dc <= 0;
                bitstb <= 1'b1;
                case (phase)
                LOGIC:
                    if (scount == 3'd5) begin
                        can <= ~slast; slast <= ~slast; scount <= 3'd1;
                    end else begin
                        can <= logbit;
                        crc <= crcnext(crc, logbit);
                        if (logbit == slast) scount <= scount + 3'd1; else begin scount <= 3'd1; slast <= logbit; end
                        if (li == nlog - 8'd1) begin phase <= CRCF; ci <= 0; end
                        else li <= li + 8'd1;
                    end
                CRCF:
                    if (scount == 3'd5) begin
                        can <= ~slast; slast <= ~slast; scount <= 3'd1;
                    end else begin
                        can <= crcbit;
                        if (crcbit == slast) scount <= scount + 3'd1; else begin scount <= 3'd1; slast <= crcbit; end
                        if (ci == 4'd14) begin phase <= TAIL; ti <= 0; end
                        else ci <= ci + 4'd1;
                    end
                TAIL: begin
                    can <= 1'b1;                 // CRC-Delim, ACK, ACK-Delim, EOF (rezessiv)
                    if (ti == 4'd9) phase <= FIN; else ti <= ti + 4'd1;
                end
                FIN: begin
                    can <= 1'b1; run <= 1'b0; busy <= 1'b0; done <= 1'b1; bitstb <= 1'b0;
                end
                endcase
            end else begin
                dc <= dc + 16'd1;
            end
        end
    end
endmodule
