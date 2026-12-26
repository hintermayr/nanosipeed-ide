// fmax_probe.v – Timing-Pruefstand fuer rv32i_pipe.
// Zweck: den gerouteten Fmax des Pipeline-Kerns ISOLIERT messen, ohne den
// grossen SoC. Kern + kleine BSRAM-I/D-Speicher; I/O auf 1 Takt + 6 LEDs
// reduziert. Ein interner Power-on-Reset, eine XOR-Akkumulation von
// Kernzustaenden auf die LEDs stellt sicher, dass nichts wegoptimiert wird.
module fmax_probe(
    input  wire       clk27,
    output wire [5:0] led
);
    // Power-on-Reset: rstn erst nach ein paar Takten high
    reg [3:0] por = 4'd0;
    wire rstn = por[3];
    always @(posedge clk27) if (!por[3]) por <= por + 4'd1;

    // ---- Kern-Signale ----
    wire [31:0] imem_addr, imem_rdata;
    wire [31:0] dmem_addr, dmem_wdata, dmem_rdata;
    wire [3:0]  dmem_wstrb;
    wire [31:0] dbg_wb;

    rv32i_pipe u_core(
        .clk(clk27), .rstn(rstn),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
        .dmem_wstrb(dmem_wstrb), .dmem_rdata(dmem_rdata),
        .dbg_wb(dbg_wb)
    );

    // ---- Instruktionsspeicher (synchroner Read -> BSRAM) ----
    reg [31:0] imem [0:1023];
    reg [31:0] imem_q;
    integer i;
    initial begin
        // deterministisches, variiertes Muster (als "Befehle" interpretiert) –
        // Inhalt egal fuer Fmax, aber data-dependent PC haelt die BRAM als BRAM.
        for (i=0;i<1024;i=i+1)
            imem[i] = (32'h01234567 * (i+1)) ^ {i[9:0],22'd0} ^ 32'h00000013;
    end
    always @(posedge clk27) imem_q <= imem[imem_addr[11:2]];
    assign imem_rdata = imem_q;

    // ---- Datenspeicher (synchron, Byte-Strobes) ----
    reg [31:0] dmem [0:1023];
    reg [31:0] dmem_q;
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

    // ---- Beobachtung: XOR-Akkumulation auf LEDs (Anti-Prune) ----
    reg [31:0] acc = 32'd0;
    always @(posedge clk27)
        acc <= acc ^ dbg_wb ^ {imem_addr[15:0], dmem_addr[15:0]};
    assign led = acc[5:0];
endmodule
