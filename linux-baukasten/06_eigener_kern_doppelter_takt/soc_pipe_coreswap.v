// soc_pipe_coreswap.v – DROP-IN-Ersatz fuer rv32ima_mmu_core (Multi-Cycle) durch
// den Pipeline-Kern + Ein-Port-Bus-Adapter. Das Modul heisst bewusst
// `rv32ima_mmu_core` und hat EXAKT dessen Portliste -> der produktive
// `soc_sdlinux_top` (und sein Board-Wrapper) instanziieren es UNVERAENDERT; man
// baut nur mit DIESER Datei (+ rv32ima_mmu_pipe.v + soc_pipe_busadapter.v)
// STATT der echten rv32ima_mmu_core.v. So laesst sich der komplette Linux-SoC
// mit dem Pipeline-Kern synthetisieren/routen (voller SoC-Fmax) und – mit den
// SDRAM/SD-Modellen – auch simulieren.
//
// Der Adapter uebersetzt die zwei 1-Takt-Ports des Pipeline-Kerns in den einen
// valid/ready-Bus (mem_*) und friert den Kern via mem_wait, solange !mem_ready.
`default_nettype none
module rv32ima_mmu_core #(
    parameter [31:0] HARTID = 32'd0
) (
    input  wire        clk,
    input  wire        resetn,
    output wire        mem_valid,
    output wire        mem_instr,
    output wire [31:0] mem_addr,
    output wire [31:0] mem_wdata,
    output wire [3:0]  mem_wstrb,
    input  wire        mem_ready,
    input  wire [31:0] mem_rdata,
    input  wire        irq_timer,
    input  wire        irq_soft,
    input  wire        irq_ext,
    output wire        amo_hold,
    output wire [3:0]  dbg_state,
    output wire [31:0] dbg_pc
);
    wire [31:0] imem_addr, dmem_addr, dmem_wdata; wire [3:0] dmem_wstrb;
    wire        imem_valid, dmem_valid;
    wire [31:0] imem_rdata, dmem_rdata; wire mem_wait; wire [31:0] dbg_wb;

    rv32ima_mmu_pipe #(.HARTID(HARTID)) u_core(
        .clk(clk), .rstn(resetn),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata), .dmem_wstrb(dmem_wstrb),
        .dmem_rdata(dmem_rdata), .irq_timer(irq_timer), .irq_soft(irq_soft),
        .irq_ext(irq_ext), .mem_wait(mem_wait), .imem_valid(imem_valid),
        .dmem_valid(dmem_valid), .amo_hold(amo_hold), .dbg_wb(dbg_wb));

    soc_pipe_busadapter u_adap(
        .clk(clk), .rstn(resetn),
        .imem_addr(imem_addr), .imem_valid(imem_valid), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata), .dmem_wstrb(dmem_wstrb),
        .dmem_valid(dmem_valid), .dmem_rdata(dmem_rdata), .mem_wait(mem_wait),
        .bus_valid(mem_valid), .bus_instr(mem_instr), .bus_addr(mem_addr),
        .bus_wdata(mem_wdata), .bus_wstrb(mem_wstrb),
        .bus_ready(mem_ready), .bus_rdata(mem_rdata));

    // Diagnose-Ports (nur Wedge-Detektor): unkritisch -> konstant.
    assign dbg_state = 4'd0;
    assign dbg_pc    = dbg_wb;   // grober Lebenszeichen-Wert (letztes WB)
endmodule
`default_nettype wire
