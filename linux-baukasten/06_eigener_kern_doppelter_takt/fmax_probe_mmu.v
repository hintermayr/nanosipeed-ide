// fmax_probe_mmu.v – Timing-Pruefstand fuer rv32ima_mmu_pipe (Stufen-Aufbau).
// Kern + kleine BSRAM-I/D-Speicher; IRQs aus einem Zaehler (Anti-Prune);
// XOR-Akkumulation auf 6 LEDs. Nur Fmax, kein Bitstream.
module fmax_probe_mmu(
    input  wire       clk27,
    output wire [5:0] led
);
    reg [3:0] por = 4'd0;
    wire rstn = por[3];
    always @(posedge clk27) if (!por[3]) por <= por + 4'd1;

    wire [31:0] imem_addr, imem_rdata, dmem_addr, dmem_wdata, dmem_rdata;
    wire [3:0]  dmem_wstrb; wire [31:0] dbg_wb;

    reg [15:0] irqc = 16'd0;
    always @(posedge clk27) irqc <= irqc + 16'd1;

    rv32ima_mmu_pipe u_core(
        .clk(clk27), .rstn(rstn),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
        .dmem_wstrb(dmem_wstrb), .dmem_rdata(dmem_rdata),
        .irq_timer(irqc[13]), .irq_soft(irqc[14]), .irq_ext(irqc[15]),
        // mem_wait aus einem Zaehlerbit treiben: ECHTE Clock-Enable-Fanout zu allen
        // eingefrorenen Registern (eine Konstante wuerde wegoptimiert -> kein Pfad).
        .mem_wait(irqc[5]),
        .dbg_wb(dbg_wb)
    );

    reg [31:0] imem [0:1023]; reg [31:0] imem_q; integer i;
    initial for (i=0;i<1024;i=i+1)
        imem[i] = (32'h01234567 * (i+1)) ^ {i[9:0],22'd0} ^ 32'h00000013;
    always @(posedge clk27) imem_q <= imem[imem_addr[11:2]];
    assign imem_rdata = imem_q;

    reg [31:0] dmem [0:1023]; reg [31:0] dmem_q;
    initial for (i=0;i<1024;i=i+1) dmem[i] = 32'd0;
    wire [9:0] dwi = dmem_addr[11:2];
    always @(posedge clk27) begin
        if (dmem_wstrb[0]) dmem[dwi][7:0]   <= dmem_wdata[7:0];
        if (dmem_wstrb[1]) dmem[dwi][15:8]  <= dmem_wdata[15:8];
        if (dmem_wstrb[2]) dmem[dwi][23:16] <= dmem_wdata[23:16];
        if (dmem_wstrb[3]) dmem[dwi][31:24] <= dmem_wdata[31:24];
        dmem_q <= dmem[dwi];
    end
    assign dmem_rdata = dmem_q;

    reg [31:0] acc = 32'd0;
    always @(posedge clk27)
        acc <= acc ^ dbg_wb ^ {imem_addr[15:0], dmem_addr[15:0]};
    assign led = acc[5:0];
endmodule
