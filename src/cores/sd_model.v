// Vereinfachtes SD-Karten-Modell (SPI-Modus) – nur Simulation.
// Reagiert auf CMD0/CMD8/CMD55/CMD41/CMD58/CMD17/CMD24. Ein 512-Byte-Block.
`default_nettype none
module sd_model (input wire clk, input wire cs, input wire sck, input wire mosi, output wire miso);
    reg [7:0] cardmem [0:511];
    reg [7:0] in_sh=0, out_sh=8'hFF;
    reg [3:0] bitc=0;
    reg       sck_d=0;
    reg [7:0] cmdb [0:5];
    reg [2:0] ci=0;
    reg       in_cmd=0;
    reg [7:0] cmd_idx=0;
    reg [31:0] cmd_arg=0;
    // Antwort-Puffer
    reg [7:0] rbuf [0:600];
    integer   rlen=0, rsent=0;
    integer   mode;                  // 0=Kommandos, 1=Antwort senden, 2=Block empfangen
    integer   wcnt;
    reg       got_token;
    integer   k;
    localparam M_CMD=0, M_RESP=1, M_WRRECV=2;

    assign miso = cs ? 1'b1 : out_sh[7];

    initial begin
        for (k=0;k<512;k=k+1) cardmem[k]=8'h00;
        mode=M_CMD;
    end

    task setup_response;
        begin
            rsent = 0;
            case (cmd_idx)
            8'd0:  begin rbuf[0]=8'h01; rlen=1; end                       // CMD0 -> idle
            8'd8:  begin rbuf[0]=8'h01; rbuf[1]=8'h00; rbuf[2]=8'h00; rbuf[3]=8'h01; rbuf[4]=8'hAA; rlen=5; end
            8'd55: begin rbuf[0]=8'h01; rlen=1; end                       // CMD55 -> idle
            8'd41: begin rbuf[0]=8'h00; rlen=1; end                       // ACMD41 -> ready
            8'd58: begin rbuf[0]=8'h00; rbuf[1]=8'hC0; rbuf[2]=8'hFF; rbuf[3]=8'h80; rbuf[4]=8'h00; rlen=5; end // OCR CCS=1
            8'd17: begin                                                  // READ: R1 + FF + Token + 512 + CRC
                   rbuf[0]=8'h00; rbuf[1]=8'hFF; rbuf[2]=8'hFE;
                   for (k=0;k<512;k=k+1) rbuf[3+k]=cardmem[k];
                   rbuf[515]=8'hFF; rbuf[516]=8'hFF; rlen=517;
                   end
            8'd24: begin rbuf[0]=8'h00; rlen=1; end                       // WRITE: R1, danach Daten empfangen
            default: begin rbuf[0]=8'h00; rlen=1; end
            endcase
            mode = M_RESP;
        end
    endtask

    always @(posedge clk) begin
        sck_d <= sck;
        if (cs) begin
            bitc<=0; out_sh<=8'hFF; mode<=M_CMD; in_cmd<=0; ci<=0;
        end else if (sck && !sck_d) begin   // steigende Flanke: Bit tauschen
            // empfangenes Bit
            in_sh <= {in_sh[6:0], mosi};
            if (bitc==4'd7) begin
                // komplettes Byte empfangen
                byte_done({in_sh[6:0], mosi});
                bitc <= 4'd0;
            end else begin
                bitc <= bitc + 4'd1;
                out_sh <= {out_sh[6:0], 1'b1};   // weiter rausschieben
            end
        end
    end

    task byte_done(input [7:0] rb);
        begin
            // Standard: nächstes Ausgabebyte = 0xFF
            out_sh <= 8'hFF;
            case (mode)
            M_CMD: begin
                if (!in_cmd) begin
                    if ((rb & 8'hC0) == 8'h40) begin cmdb[0]<=rb; ci<=1; in_cmd<=1; end
                end else begin
                    cmdb[ci] <= rb;
                    if (ci==3'd5) begin
                        in_cmd <= 0; ci <= 0;
                        decode(rb);
                    end else ci <= ci + 3'd1;
                end
            end
            M_RESP: begin
                if (rsent < rlen) begin out_sh <= rbuf[rsent]; rsent <= rsent + 1; end
                else begin
                    // Antwort fertig
                    if (cmd_idx==8'd24) begin mode<=M_WRRECV; got_token<=0; wcnt<=0; end
                    else mode <= M_CMD;
                end
            end
            M_WRRECV: begin
                if (!got_token) begin
                    if (rb==8'hFE) got_token<=1;        // Daten-Token vom Master
                end else begin
                    if (wcnt < 512) begin cardmem[wcnt] <= rb; wcnt <= wcnt + 1; end
                    else if (wcnt < 514) wcnt <= wcnt + 1;   // 2 CRC-Bytes
                    else begin
                        out_sh <= 8'h05;                 // Data-Response: akzeptiert
                        mode <= M_CMD;                   // danach wieder Kommandos (Master pollt busy=FF)
                    end
                end
            end
            endcase
        end
    endtask

    task decode(input [7:0] last);
        begin
            cmd_idx = cmdb[0] & 8'h3F;
            cmd_arg = {cmdb[1], cmdb[2], cmdb[3], last};
            setup_response;
        end
    endtask
endmodule
