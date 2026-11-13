// can_rx – CAN-2.0A-Frame-Empfänger (NanoSipeed IDE)
// Gegenstück zu can_tx: erkennt SOF (fallende Flanke), tastet jedes Bit in der
// Bitmitte ab, entfernt Stuff-Bits (De-Stuffing), zerlegt ID/RTR/IDE/r0/DLC/Daten
// und prüft die CRC-15 (Poly 0x4599). Standard-Datenframe, 11-Bit-ID.
// Bitzeit = DIV Takte (muss zum Sender passen). Kein Resync/Fehler-Frames.
`default_nettype none

module can_rx #(parameter DIV = 8) (
    input  wire        clk,
    input  wire        rst,
    input  wire        canrx,          // Busleitung (rezessiv = 1)
    output reg  [10:0] rid,            // empfangene ID
    output reg  [3:0]  rdlc,           // empfangene DLC
    output reg  [63:0] rdata,          // rdata[7:0]=Byte0, [15:8]=Byte1, ...
    output reg         valid,          // 1-Takt-Puls: Frame vollständig empfangen
    output reg         crcok,          // CRC stimmt (gültig mit 'valid')
    output reg         busy
);
    localparam IDLE = 1'b0, RECV = 1'b1;
    reg        st;
    reg [15:0] bc;          // Bitzeit-Zähler (Abtastung in Bitmitte)
    reg        prev;        // letzter Leitungspegel (Flankenerkennung)

    // De-Stuffing
    reg [2:0]  runlen;      // Lauflänge gleicher Bits
    reg        lastb;       // letztes logisches Bit

    // Feld-Dekodierung
    reg [8:0]  li;          // Index des logischen Bits (0=SOF)
    reg [14:0] crc;         // laufende CRC über SOF..Daten
    reg [14:0] rcrc;        // empfangene CRC-Bits
    reg [3:0]  dlc_r;
    reg [10:0] id_r;
    reg [8:0]  datalast, crclast;
    reg [5:0]  dbi;         // Datenbit-Index

    // Zielposition im rdata (MSB-first je Byte, Byte0 zuerst)
    wire [5:0] didx = {dbi[5:3], 3'b000} + (3'd7 - dbi[2:0]);

    initial begin
        st = IDLE; prev = 1'b1; valid = 1'b0; crcok = 1'b0; busy = 1'b0;
        rid = 0; rdlc = 0; rdata = 0;
    end

    function [14:0] crcnext;
        input [14:0] c;
        input b;
        reg x;
        begin
            x = b ^ c[14];
            crcnext = ({c[13:0], 1'b0}) ^ (x ? 15'h4599 : 15'h0000);
        end
    endfunction

    always @(posedge clk) begin
        valid <= 1'b0;
        if (rst) begin
            st <= IDLE; prev <= 1'b1; busy <= 1'b0;
        end else begin
            prev <= canrx;
            if (st == IDLE) begin
                if (prev == 1'b1 && canrx == 1'b0) begin   // SOF: fallende Flanke
                    st <= RECV; busy <= 1'b1;
                    bc <= (DIV / 2) - 1;                     // erste Abtastung = Bitmitte SOF
                    runlen <= 3'd0; lastb <= 1'b1;
                    li <= 0; crc <= 15'd0; rcrc <= 15'd0;
                    id_r <= 0; dlc_r <= 0; dbi <= 0; rdata <= 0;
                    datalast <= 9'd82; crclast <= 9'd97;      // sichere Startwerte
                end
            end else begin // RECV
                if (bc != 0) begin
                    bc <= bc - 16'd1;
                end else begin
                    bc <= DIV - 1;
                    // --- ein abgetastetes Rohbit ---
                    if (runlen == 3'd5) begin
                        // Stuff-Bit: verwerfen, Lauf mit diesem Bit neu starten
                        runlen <= 3'd1; lastb <= canrx;
                    end else begin
                        // logisches Bit verarbeiten
                        if (canrx == lastb) runlen <= runlen + 3'd1;
                        else begin runlen <= 3'd1; lastb <= canrx; end

                        // CRC über SOF..letztes Datenbit
                        if (li <= datalast) crc <= crcnext(crc, canrx);

                        // Felder
                        if (li >= 9'd1 && li <= 9'd11)
                            id_r <= {id_r[9:0], canrx};              // 11-Bit-ID
                        else if (li >= 9'd15 && li <= 9'd18) begin
                            dlc_r <= {dlc_r[2:0], canrx};            // 4-Bit-DLC
                            if (li == 9'd18) begin
                                // DLC vollständig -> Daten-/CRC-Grenzen
                                if ({dlc_r[2:0], canrx} > 4'd8) begin
                                    datalast <= 9'd18 + 9'd64; crclast <= 9'd18 + 9'd64 + 9'd15;
                                end else begin
                                    datalast <= 9'd18 + ({dlc_r[2:0], canrx} << 3);
                                    crclast  <= 9'd18 + ({dlc_r[2:0], canrx} << 3) + 9'd15;
                                end
                            end
                        end else if (li >= 9'd19 && li <= datalast) begin
                            rdata[didx] <= canrx;                    // Datenbit ablegen
                            dbi <= dbi + 6'd1;
                        end else if (li > datalast && li <= crclast) begin
                            rcrc <= {rcrc[13:0], canrx};             // CRC-Bits
                        end

                        // Frame fertig?
                        if (li == crclast) begin
                            rid   <= id_r;
                            rdlc  <= dlc_r;
                            crcok <= (crc == {rcrc[13:0], canrx});
                            valid <= 1'b1;
                            busy  <= 1'b0;
                            st    <= IDLE;
                            prev  <= 1'b1;                           // ACK/EOF ignorieren
                        end else begin
                            li <= li + 9'd1;
                        end
                    end
                end
            end
        end
    end
endmodule
