// fmax_probe_soc.v – Timing-Pruefstand fuer Kern + Ein-Port-Bus-Adapter.
// Kern + soc_pipe_busadapter + EIN registrierter BRAM-Slave (1-Takt-ready).
// Zeigt, ob der Adapter den Fmax des Kerns (71 MHz) verschlechtert. Kein Bitstream.
`default_nettype none
module fmax_probe_soc(
    input  wire       clk27,
    output wire [5:0] led
);
    reg [3:0] por = 4'd0;
    wire rstn = por[3];
    always @(posedge clk27) if (!por[3]) por <= por + 4'd1;

    wire [31:0] imem_addr, dmem_addr, dmem_wdata; wire [3:0] dmem_wstrb;
    wire        imem_valid, dmem_valid, amo_hold;
    wire [31:0] imem_rdata, dmem_rdata; wire mem_wait; wire [31:0] dbg_wb;
    wire        bus_valid, bus_ready; wire [31:0] bus_addr, bus_wdata, bus_rdata;
    wire [3:0]  bus_wstrb;

    reg [15:0] irqc = 16'd0;
    always @(posedge clk27) irqc <= irqc + 16'd1;

    rv32ima_mmu_pipe u_core(
        .clk(clk27), .rstn(rstn),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
        .dmem_wstrb(dmem_wstrb), .dmem_rdata(dmem_rdata),
        .irq_timer(irqc[13]), .irq_soft(irqc[14]), .irq_ext(irqc[15]),
        .mem_wait(mem_wait), .imem_valid(imem_valid), .dmem_valid(dmem_valid),
        .amo_hold(amo_hold), .dbg_wb(dbg_wb)
    );

    soc_pipe_busadapter u_adap(
        .clk(clk27), .rstn(rstn),
        .imem_addr(imem_addr), .imem_valid(imem_valid), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata), .dmem_wstrb(dmem_wstrb),
        .dmem_valid(dmem_valid), .dmem_rdata(dmem_rdata), .mem_wait(mem_wait),
        .bus_valid(bus_valid), .bus_addr(bus_addr), .bus_wdata(bus_wdata),
        .bus_wstrb(bus_wstrb), .bus_ready(bus_ready), .bus_rdata(bus_rdata)
    );

    // Ein registrierter BRAM-Slave, 1-Takt-ready (serving-FSM).
    reg [31:0] bram [0:2047]; integer i;
    initial for (i=0;i<2048;i=i+1)
        bram[i] = (32'h01234567 * (i+1)) ^ {i[10:0],21'd0} ^ 32'h00000013;
    wire [10:0] bwi = bus_addr[12:2];
    reg serving = 1'b0;
    always @(posedge clk27) begin
        if (!rstn) serving <= 1'b0;
        else serving <= bus_valid && !serving;   // 1 Takt Wartezeit -> ready
    end
    assign bus_ready = serving;
    reg [31:0] bram_q;
    always @(posedge clk27) begin
        if (bus_ready && bus_wstrb[0]) bram[bwi][ 7: 0] <= bus_wdata[ 7: 0];
        if (bus_ready && bus_wstrb[1]) bram[bwi][15: 8] <= bus_wdata[15: 8];
        if (bus_ready && bus_wstrb[2]) bram[bwi][23:16] <= bus_wdata[23:16];
        if (bus_ready && bus_wstrb[3]) bram[bwi][31:24] <= bus_wdata[31:24];
        bram_q <= bram[bwi];
    end
    assign bus_rdata = bram_q;

    reg [31:0] acc = 32'd0;
    always @(posedge clk27)
        acc <= acc ^ dbg_wb ^ {imem_addr[15:0], dmem_addr[15:0]} ^ {31'd0, mem_wait};
    assign led = acc[5:0];
endmodule
`default_nettype wire
