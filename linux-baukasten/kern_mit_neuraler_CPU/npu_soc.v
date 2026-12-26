// npu_soc.v – SoC-Haus-Stil-Wrapper um npu_mmio, passend zu soc_sdlinux_top.
//
// Die anderen MMIO-Module (ws2812_mmio, onewire_mmio, …) sprechen das Muster
//   wen/ren = is_X && sc_access && (is_write / !is_write),
//   addr(mem_addr[31:0]), wdata(mem_wdata), rdata(X_rdata).
// Dieser Wrapper bildet das auf die generische npu_mmio-Schnittstelle ab, damit
// die NPU exakt wie jedes andere Peripheriemodul ab 0x0200E eingehängt werden kann.
// IRQ wird herausgeführt (für späteres PLIC-Einhängen); bis dahin pollt der Treiber
// das STATUS-done-Bit.
`default_nettype none

module npu_soc #(
    parameter integer LANES = 4,
    parameter integer DEPTH = 64
)(
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output wire [31:0] rdata,
    output wire        irq
);
    // mem_addr ist Byte-Adresse -> Wortadresse innerhalb des Moduls = addr[9:2]
    // (deckt Register 0x00.. und die Scratchpads 0x40../0x80.. als Wörter ab).
    npu_mmio #(.LANES(LANES), .DEPTH(DEPTH)) u_mmio (
        .clk(clk), .rstn(resetn),
        .sel(wen | ren), .we(wen),
        .addr(addr[9:2]), .wdata(wdata),
        .rdata(rdata), .irq(irq));
endmodule
`default_nettype wire
