// sdram_stub.v – behaviorales Modell des sdram32-Controllers (CPU-seitiges
// req/ready-Einzelwort-Protokoll) fuer die Simulation. Ersetzt sdram32.v +
// Chip-Modell + CDC: feste kuenstliche Latenz LAT pro Wort, Gap-Regel beachtet
// (req muss zwischen Transaktionen >=1 Takt low sein -> `armed`). Nur fuer
// die funktionale L1-Cache-Integration; die echte SDRAM/CDC-Zeit ist board-
// gekoppelt und gehoert in den Board-Schritt.
`default_nettype none
module sdram_stub #(parameter AW = 21, parameter SAW = 16, parameter [3:0] LAT = 4'd6) (
    input  wire          clk, resetn,
    input  wire          sd_req, sd_we,
    input  wire [3:0]    sd_wmask,
    input  wire [AW-1:0] sd_addr,
    input  wire [31:0]   sd_wdata,
    output reg           sd_ready,
    output reg  [31:0]   sd_rdata
);
    reg [31:0] smem [0:(1<<SAW)-1]; integer i;
    initial begin
        for (i=0;i<(1<<SAW);i=i+1) smem[i]=32'h00000013;
        sd_ready=1'b0; sd_rdata=32'd0;
    end
    wire [SAW-1:0] a = sd_addr[SAW-1:0];
    reg armed, active; reg [3:0] cnt;
    initial begin armed=1'b1; active=1'b0; cnt=4'd0; end

    always @(posedge clk) begin
        if (!resetn) begin armed<=1'b1; active<=1'b0; cnt<=4'd0; sd_ready<=1'b0; end
        else begin
            sd_ready <= 1'b0;
            if (!sd_req) armed <= 1'b1;                 // Gap -> fuer naechste Transaktion scharf
            if (sd_req && armed && !active) begin
                active <= 1'b1; armed <= 1'b0; cnt <= LAT;
            end else if (active) begin
                if (cnt == 4'd0) begin
                    sd_ready <= 1'b1;
                    sd_rdata <= smem[a];
                    if (sd_we) begin
                        if (sd_wmask[0]) smem[a][ 7: 0] <= sd_wdata[ 7: 0];
                        if (sd_wmask[1]) smem[a][15: 8] <= sd_wdata[15: 8];
                        if (sd_wmask[2]) smem[a][23:16] <= sd_wdata[23:16];
                        if (sd_wmask[3]) smem[a][31:24] <= sd_wdata[31:24];
                    end
                    active <= 1'b0;
                end else cnt <= cnt - 4'd1;
            end
        end
    end
endmodule
`default_nettype wire
