// clint.v – Core-Local Interruptor (CLINT) für den eigenen RISC-V-SoC (M6).
// Liefert den Maschinen-Timer (mtime/mtimecmp -> MTIP) und den Software-
// Interrupt (msip -> MSIP). Speicherabbildung wie bei QEMU/SiFive (relativ
// zur Basis): 0x0000 msip, 0x4000/0x4004 mtimecmp(lo/hi), 0xBFF8/0xBFFC
// mtime(lo/hi). mtime zählt 1/Takt (für die Simulation schnell genug).
`default_nettype none

module clint (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,        // 1-Takt-Schreibstrobe (Zugriff in CLINT-Bereich)
    input  wire [31:0] addr,       // volle Adresse (nur untere Bits relevant)
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,      // kombinatorisch
    output wire        mtip,       // -> irq_timer
    output wire        msip_o      // -> irq_soft
);
    reg [63:0] mtime, mtimecmp;
    reg        msip;
    wire [15:0] off = addr[15:0];
    initial begin mtime=0; mtimecmp=64'hFFFFFFFFFFFFFFFF; msip=0; end

    always @(posedge clk) begin
        if (!resetn) begin mtime<=0; mtimecmp<=64'hFFFFFFFFFFFFFFFF; msip<=0; end
        else begin
            mtime <= mtime + 64'd1;
            if (wen) case (off)
                16'h0000: msip <= wdata[0];
                16'h4000: mtimecmp[31:0]  <= wdata;
                16'h4004: mtimecmp[63:32] <= wdata;
                16'hBFF8: mtime[31:0]  <= wdata;   // (gewinnt gegen +1 bei gleichzeitigem Schreiben)
                16'hBFFC: mtime[63:32] <= wdata;
                default: ;
            endcase
        end
    end
    always @* case (off)
        16'h0000: rdata = {31'd0, msip};
        16'h4000: rdata = mtimecmp[31:0];
        16'h4004: rdata = mtimecmp[63:32];
        16'hBFF8: rdata = mtime[31:0];
        16'hBFFC: rdata = mtime[63:32];
        default:  rdata = 32'd0;
    endcase
    assign mtip   = (mtime >= mtimecmp);
    assign msip_o = msip;
endmodule
