// clint_mc.v – Multi-Hart-CLINT fuer das Dual-Core-System (Variante 2).
// Wie clint.v, aber per-Hart msip (fuer IPIs zwischen den Kernen) und per-Hart
// mtimecmp (eigener Timer je Hart), bei EINER gemeinsamen mtime. Speicherabbildung
// wie QEMU/SiFive (relativ zur Basis):
//   msip[hart]     : 0x0000 + 4*hart        (hart0=0x0000, hart1=0x0004)
//   mtimecmp[hart] : 0x4000 + 8*hart lo/hi  (hart0=0x4000/4, hart1=0x4008/C)
//   mtime          : 0xBFF8/0xBFFC          (gemeinsam, zaehlt 1/Takt)
// mtip[h]/msip_o[h] gehen an irq_timer/irq_soft des jeweiligen Kerns.
`default_nettype none

module clint_mc #(
    parameter NHARTS = 2
) (
    input  wire               clk,
    input  wire               resetn,
    input  wire               wen,        // 1-Takt-Schreibstrobe (Zugriff im CLINT-Bereich)
    input  wire [31:0]        addr,
    input  wire [31:0]        wdata,
    output reg  [31:0]        rdata,       // kombinatorisch
    output wire [NHARTS-1:0]  mtip,        // -> irq_timer je Hart
    output wire [NHARTS-1:0]  msip_o       // -> irq_soft je Hart
);
    reg [63:0] mtime;
    reg [63:0] mtimecmp [0:NHARTS-1];
    reg        msip     [0:NHARTS-1];
    wire [15:0] off = addr[15:0];
    integer i;

    initial begin
        mtime = 0;
        for (i=0;i<NHARTS;i=i+1) begin mtimecmp[i]=64'hFFFFFFFFFFFFFFFF; msip[i]=0; end
    end

    // Adressdekodierung: welcher Hart ist gemeint?
    wire        is_msip = (off < 16'h4000);                 // 0x0000..: msip-Block
    wire        is_cmp  = (off >= 16'h4000) && (off < 16'hBFF8);
    wire [15:0] msip_idx = off[15:2];                       // 4 Byte je Hart
    wire [15:0] cmp_idx  = (off - 16'h4000) >> 3;           // 8 Byte je Hart
    wire        cmp_hi   = off[2];                          // 0=lo, 1=hi

    always @(posedge clk) begin
        if (!resetn) begin
            mtime <= 0;
            for (i=0;i<NHARTS;i=i+1) begin mtimecmp[i]<=64'hFFFFFFFFFFFFFFFF; msip[i]<=0; end
        end else begin
            mtime <= mtime + 64'd1;
            if (wen) begin
                if (is_msip && (msip_idx < NHARTS))
                    msip[msip_idx] <= wdata[0];
                else if (is_cmp && (cmp_idx < NHARTS)) begin
                    if (!cmp_hi) mtimecmp[cmp_idx][31:0]  <= wdata;
                    else         mtimecmp[cmp_idx][63:32] <= wdata;
                end else if (off == 16'hBFF8) mtime[31:0]  <= wdata;
                else if (off == 16'hBFFC)     mtime[63:32] <= wdata;
            end
        end
    end

    always @* begin
        rdata = 32'd0;
        if (is_msip && (msip_idx < NHARTS))      rdata = {31'd0, msip[msip_idx]};
        else if (is_cmp && (cmp_idx < NHARTS))   rdata = cmp_hi ? mtimecmp[cmp_idx][63:32]
                                                                : mtimecmp[cmp_idx][31:0];
        else if (off == 16'hBFF8)                rdata = mtime[31:0];
        else if (off == 16'hBFFC)                rdata = mtime[63:32];
    end

    genvar h;
    generate for (h=0; h<NHARTS; h=h+1) begin : g_irq
        assign mtip[h]   = (mtime >= mtimecmp[h]);
        assign msip_o[h] = msip[h];
    end endgenerate
endmodule
