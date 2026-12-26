// sdram_model.v – vereinfachtes SDR-SDRAM-Verhaltensmodell zur Verifikation des
// eigenen Controllers (sdram.v). Dekodiert ACTIVE/READ/WRITE, speichert Daten in
// einem Array und treibt die Lesedaten CL Takte nach dem READ-Befehl. Prüft keine
// Timing-Grenzen (dient nur dem funktionalen Nachweis von Befehlsfolge + Datenpfad).
`default_nettype none

module sdram_model #(
    parameter ROWBITS=4, parameter COLBITS=4, parameter BABITS=2, parameter CL=2
) (
    input  wire        clk,
    input  wire        cke, cs_n, ras_n, cas_n, we_n,
    input  wire [1:0]  ba,
    input  wire [12:0] a,
    input  wire [1:0]  dqm,
    inout  wire [15:0] dq
);
    localparam DEPTH = (1 << (BABITS+ROWBITS+COLBITS));
    reg [15:0] mem [0:DEPTH-1];
    reg [ROWBITS-1:0] openrow [0:(1<<BABITS)-1];
    wire [2:0] c = {ras_n, cas_n, we_n};
    localparam [2:0] C_ACT=3'b011, C_READ=3'b101, C_WRITE=3'b100;

    function [BABITS+ROWBITS+COLBITS-1:0] lin(input [BABITS-1:0] b, input [ROWBITS-1:0] r, input [COLBITS-1:0] col);
        lin = {b, r, col};
    endfunction

    reg [COLBITS-1:0] rd_col; reg [BABITS-1:0] rd_ba;
    reg [15:0] rd_cnt;   // CL-Zähler

    integer k;
    initial begin rd_cnt=0; for (k=0;k<(1<<BABITS);k=k+1) openrow[k]=0; end

    // Lesedaten kombinatorisch im Takt rd_cnt==1 treiben (= CL Takte nach READ)
    assign dq = (rd_cnt==16'd1) ? mem[lin(rd_ba, openrow[rd_ba], rd_col)] : 16'bz;

    always @(posedge clk) begin
        if (cke && !cs_n) begin
            if (c==C_ACT)   openrow[ba] <= a[ROWBITS-1:0];
            if (c==C_WRITE) mem[lin(ba, openrow[ba], a[COLBITS-1:0])] <= dq;
            if (c==C_READ) begin rd_cnt <= CL; rd_ba <= ba; rd_col <= a[COLBITS-1:0]; end
        end
        if (rd_cnt != 0) rd_cnt <= rd_cnt - 16'd1;
    end
endmodule
