// w5500_model.v – Verhaltensmodell eines WIZnet W5500 fuer die Simulation.
// Emuliert das SPI-Frame-Protokoll des W5500 (2 Adressbytes + Kontrollbyte mit
// Block-Select/RW + Datenphase mit Auto-Inkrement) sowie die Common-Register und
// Socket 0 als TCP-Server. Ablauf: Host konfiguriert IP/MAC, OEFFNET Socket 0 als
// TCP-Port, geht in LISTEN; das Modell simuliert nach kurzer Zeit eine eingehende
// Verbindung (SR=ESTABLISHED) und legt eine HTTP-GET-Anfrage in den RX-Puffer. Was
// der Host per SEND in den TX-Puffer schreibt, gibt das Modell auf der Konsole aus
// (so sieht man die HTTP-Antwort des Webservers). Nur fuer die Simulation.
`default_nettype none
module w5500_model(
    input wire clk, input wire cs, input wire sck, input wire mosi, output wire miso);

    // --- Speicher ---
    reg [7:0] creg [0:63];     // Common-Register (0x00..0x3F)
    reg [7:0] s0reg[0:63];     // Socket-0-Register (0x00..0x2F)
    reg [7:0] txmem[0:2047];   // TX-Puffer Socket 0
    reg [7:0] rxmem[0:2047];   // RX-Puffer Socket 0
    integer k;

    // Socket-Status-Codes
    localparam SR_CLOSED=8'h00, SR_INIT=8'h13, SR_LISTEN=8'h14, SR_ESTAB=8'h17;
    // Kommandos (Sn_CR)
    localparam CR_OPEN=8'h01, CR_LISTEN=8'h02, CR_DISCON=8'h08, CR_CLOSE=8'h10,
               CR_SEND=8'h20, CR_RECV=8'h40;

    localparam REQLEN = 31;    // laenge der eingebetteten HTTP-Anfrage

    initial begin
        for (k=0;k<64;k=k+1)   begin creg[k]=8'h00; s0reg[k]=8'h00; end
        for (k=0;k<2048;k=k+1) begin txmem[k]=8'h00; rxmem[k]=8'h00; end
        creg[8'h39] = 8'h04;                 // VERSIONR: W5500 meldet 0x04
        s0reg[8'h03] = SR_CLOSED;            // Sn_SR
        s0reg[8'h20] = 8'h08; s0reg[8'h21]=8'h00; // Sn_TX_FSR = 2048 frei
        // eingebettete Anfrage "GET / HTTP/1.1\r\nHost: w5500\r\n\r\n"
        rxmem[0]="G"; rxmem[1]="E"; rxmem[2]="T"; rxmem[3]=" "; rxmem[4]="/";
        rxmem[5]=" "; rxmem[6]="H"; rxmem[7]="T"; rxmem[8]="T"; rxmem[9]="P";
        rxmem[10]="/"; rxmem[11]="1"; rxmem[12]="."; rxmem[13]="1";
        rxmem[14]=8'h0D; rxmem[15]=8'h0A;
        rxmem[16]="H"; rxmem[17]="o"; rxmem[18]="s"; rxmem[19]="t"; rxmem[20]=":";
        rxmem[21]=" "; rxmem[22]="w"; rxmem[23]="5"; rxmem[24]="5"; rxmem[25]="0"; rxmem[26]="0";
        rxmem[27]=8'h0D; rxmem[28]=8'h0A; rxmem[29]=8'h0D; rxmem[30]=8'h0A;
    end

    // --- SPI-Byte-Engine (Modus 0, MSB zuerst) ---
    reg [7:0] in_sh=0, out_sh=8'hFF;
    reg [3:0] bitc=0; reg sck_d=0;
    assign miso = cs ? 1'b1 : out_sh[7];

    // --- Frame-Zustand ---
    reg [2:0]  fb=0;            // Frame-Byteindex: 0,1=Adresse, 2=Kontrolle, >=3 Daten
    reg [15:0] fraddr=0;        // laufende Adresse (auto-inkrement)
    reg [4:0]  bsb=0;           // Block-Select
    reg        rw=0;            // 1=Schreiben
    reg [7:0]  cmd_req=0;       // zu bearbeitendes Sn_CR-Kommando (0=keins)

    // --- Socket-FSM (eingehende Verbindung + SEND-Capture) ---
    reg        connecting=0; integer conn_cnt=0; reg connected=0; reg arm_connect=0;

    function [7:0] rd_mem(input [4:0] b, input [15:0] a); begin
        case (b)
        5'h00: rd_mem = creg[a[5:0]];
        5'h01: rd_mem = s0reg[a[5:0]];
        5'h02: rd_mem = txmem[a[10:0]];
        5'h03: rd_mem = rxmem[a[10:0]];
        default: rd_mem = 8'h00;
        endcase
    end endfunction

    always @(posedge clk) begin
        sck_d <= sck;
        if (cs) begin
            bitc<=0; out_sh<=8'hFF; fb<=0;      // Frame-Ende: zuruecksetzen
        end else if (sck && !sck_d) begin       // steigende SCK-Flanke
            in_sh <= {in_sh[6:0], mosi};
            if (bitc==4'd7) begin byte_done({in_sh[6:0], mosi}); bitc<=4'd0; end
            else begin bitc<=bitc+4'd1; out_sh<={out_sh[6:0],1'b1}; end
        end

        // --- Socket-FSM (unabhaengig vom SPI-Takt) ---
        if (cmd_req != 8'h00) begin
            case (cmd_req)
            CR_OPEN:   s0reg[8'h03] <= SR_INIT;
            CR_LISTEN: s0reg[8'h03] <= SR_LISTEN;   // Verbindung erst, wenn der Host LISTEN gelesen hat
            CR_RECV:   begin s0reg[8'h26]<=8'h00; s0reg[8'h27]<=8'h00; end  // RX_RSR=0
            CR_DISCON, CR_CLOSE: begin s0reg[8'h03] <= SR_CLOSED; connected<=0; connecting<=0; end
            CR_SEND:   send_capture;
            default: ;
            endcase
            s0reg[8'h01] <= 8'h00;   // Sn_CR nach Ausfuehrung loeschen
            cmd_req <= 8'h00;
        end
        if (arm_connect && !connecting && !connected) begin
            connecting <= 1'b1; conn_cnt <= 0; arm_connect <= 1'b0;
        end
        if (connecting && !connected) begin
            if (conn_cnt < 40) conn_cnt <= conn_cnt + 1;
            else begin
                connected<=1; connecting<=0;
                s0reg[8'h03] <= SR_ESTAB;                 // Verbindung hergestellt
                s0reg[8'h26] <= 8'h00; s0reg[8'h27] <= REQLEN[7:0];  // Sn_RX_RSR = REQLEN
                s0reg[8'h28] <= 8'h00; s0reg[8'h29] <= 8'h00;        // Sn_RX_RD = 0
                s0reg[8'h2A] <= 8'h00; s0reg[8'h2B] <= REQLEN[7:0];  // Sn_RX_WR
            end
        end
    end

    // Byte empfangen: Frame dekodieren, Antwortbyte fuer die naechste Phase laden
    task byte_done(input [7:0] rb); begin
        out_sh <= 8'hFF;
        case (fb)
        3'd0: begin fraddr[15:8] <= rb; fb<=3'd1; end
        3'd1: begin fraddr[7:0]  <= rb; fb<=3'd2; end
        3'd2: begin                                  // Kontrollbyte
            bsb <= rb[7:3]; rw <= rb[2]; fb<=3'd3;
            if (!rb[2]) begin
                out_sh <= rd_mem(rb[7:3], fraddr);        // Lesen: erstes Datenbyte vorladen
                // Host liest Sn_SR waehrend LISTEN -> simulierte Verbindung anstossen
                if (rb[7:3]==5'd1 && fraddr==16'h0003 && s0reg[8'h03]==SR_LISTEN) arm_connect <= 1'b1;
            end
        end
        default: begin                               // Datenphase
            if (rw) begin                            // Schreiben
                case (bsb)
                5'h00: creg[fraddr[5:0]]  <= rb;
                5'h01: begin s0reg[fraddr[5:0]] <= rb;
                             if (fraddr[5:0]==6'h01) cmd_req <= rb; end  // Sn_CR geschrieben
                5'h02: txmem[fraddr[10:0]] <= rb;
                5'h03: rxmem[fraddr[10:0]] <= rb;
                default: ;
                endcase
                fraddr <= fraddr + 16'd1;
            end else begin                           // Lesen: naechstes Byte vorladen
                out_sh <= rd_mem(bsb, fraddr + 16'd1);
                fraddr <= fraddr + 16'd1;
            end
        end
        endcase
    end endtask

    // SEND: TX-Puffer von TX_RD bis TX_WR auf die Konsole ausgeben
    task send_capture; reg [15:0] wr, rd; integer i; begin
        rd = {s0reg[8'h22], s0reg[8'h23]};
        wr = {s0reg[8'h24], s0reg[8'h25]};
        $write("\n[W5500 TX %0d Byte]\n", wr - rd);
        for (i=rd; i<wr; i=i+1) $write("%c", txmem[i[10:0]]);
        $write("\n[/W5500 TX]\n");
        s0reg[8'h22] <= s0reg[8'h24]; s0reg[8'h23] <= s0reg[8'h25]; // TX_RD = TX_WR
    end endtask
endmodule
