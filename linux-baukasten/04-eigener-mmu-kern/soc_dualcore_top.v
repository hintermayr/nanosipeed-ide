// soc_dualcore_top.v – Variante 2: ZWEI eigene RV32IMA+Sv32-Kerne an einem
// gemeinsamen Speicher (SMP-Grundgeruest). Enthaelt:
//   - 2x rv32ima_mmu_core mit eindeutiger HARTID (0 und 1),
//   - einen 2-Master-Bus-Arbiter mit AMO-Lock (haelt den Grant waehrend eines
//     Atomics, damit Read-Modify-Write ueber Hart-Grenzen UNTEILBAR bleibt),
//   - gemeinsames Block-RAM, UART-TX und Multi-Hart-CLINT (per-Hart Timer + IPIs).
// Dieselbe Datei dient der Simulation (sim_dualcore.sh) UND der Synthese
// (Ressourcenmessung). Keine SDRAM/SD-Peripherie – bewusst schlank gehalten.
`default_nettype none

module soc_dualcore_top #(
    parameter UART_DIV   = 234,
    parameter BRAM_WORDS = 8192,           // 32 KiB gemeinsamer Speicher (passt in BSRAM)
    parameter BRAM_INIT  = "firmware.hex"
) (
    input  wire clk,
    input  wire resetn,
    output wire uart_txd
);
    localparam NH = 2;

    // ---- zwei Kerne ----
    wire        mv   [0:NH-1];
    wire        minst[0:NH-1];
    wire [31:0] maddr[0:NH-1];
    wire [31:0] mwd  [0:NH-1];
    wire [3:0]  mws  [0:NH-1];
    wire        ah   [0:NH-1];              // amo_hold je Kern
    reg         mrdy [0:NH-1];              // mem_ready je Kern (vom Arbiter)
    reg  [31:0] mrda [0:NH-1];              // mem_rdata je Kern

    wire [NH-1:0] mtip, msip;

    genvar g;
    generate for (g=0; g<NH; g=g+1) begin : cores
        rv32ima_mmu_core #(.HARTID(g[31:0])) cpu (
            .clk(clk), .resetn(resetn),
            .mem_valid(mv[g]), .mem_instr(minst[g]), .mem_addr(maddr[g]),
            .mem_wdata(mwd[g]), .mem_wstrb(mws[g]),
            .mem_ready(mrdy[g]), .mem_rdata(mrda[g]),
            .irq_timer(mtip[g]), .irq_soft(msip[g]), .irq_ext(1'b0),
            .amo_hold(ah[g]));
    end endgenerate

    // ================= Bus-Arbiter (2 Master -> 1 Speicherport) =================
    // gnt: 2 = frei, 0/1 = Master. Grant bleibt, solange der Master anfordert ODER
    // mitten in einem AMO steckt (amo_hold) -> Atomics sind ueber Harts unteilbar.
    reg [1:0] gnt;
    reg       last;                          // fuer faire Round-Robin-Vergabe
    always @(posedge clk) begin
        if (!resetn) begin gnt <= 2'd2; last <= 1'b0; end
        else case (gnt)
            2'd2: begin
                if (mv[0] && mv[1]) begin gnt <= last ? 2'd0 : 2'd1; last <= ~last; end
                else if (mv[0])     begin gnt <= 2'd0; last <= 1'b0; end
                else if (mv[1])     begin gnt <= 2'd1; last <= 1'b1; end
            end
            2'd0: if (!(mv[0] || ah[0])) gnt <= 2'd2;
            2'd1: if (!(mv[1] || ah[1])) gnt <= 2'd2;
            default: gnt <= 2'd2;
        endcase
    end

    // gewaehlter Master treibt den gemeinsamen Speicherport
    wire        sel      = gnt[0];
    wire        port_mv  = (gnt != 2'd2) && mv[sel];
    wire [31:0] port_addr= maddr[sel];
    wire [31:0] port_wd  = mwd[sel];
    wire [3:0]  port_ws  = mws[sel];

    // ================= gemeinsames Speichersystem =================
    wire is_ram   = (port_addr < (BRAM_WORDS*4));
    wire is_clint = (port_addr[31:16] == 16'h0201);
    wire is_utx   = (port_addr == 32'h0200_0008);
    wire is_ustat = (port_addr == 32'h0200_000C);
    wire is_write = (port_ws != 4'b0);

    reg  port_ready;
    wire access = port_mv && !port_ready;    // 1-Takt-Strobe pro Zugriff

    // UART-TX
    reg        utx_start; reg [7:0] utx_byte; wire utx_busy;
    uart_tx #(.DIVISOR(UART_DIV)) u_tx (.clk(clk), .start(utx_start), .data(utx_byte),
                                        .tx(uart_txd), .busy(utx_busy));

    // Multi-Hart-CLINT
    wire        clint_wen = is_clint && access && is_write;
    wire [31:0] clint_rdata;
    clint_mc #(.NHARTS(NH)) u_clint (
        .clk(clk), .resetn(resetn), .wen(clint_wen),
        .addr(port_addr), .wdata(port_wd), .rdata(clint_rdata),
        .mtip(mtip), .msip_o(msip));

    // Block-RAM
    (* syn_ramstyle = "block_ram" *)
    reg [31:0] bram [0:BRAM_WORDS-1];
    initial if (BRAM_INIT != "") $readmemh(BRAM_INIT, bram);
    wire [31:0] widx = port_addr >> 2;
    wire        ram_we = access && is_write && is_ram;
    reg  [31:0] bram_do;
    always @(posedge clk) begin
        if (ram_we) begin
            if (port_ws[0]) bram[widx][7:0]   <= port_wd[7:0];
            if (port_ws[1]) bram[widx][15:8]  <= port_wd[15:8];
            if (port_ws[2]) bram[widx][23:16] <= port_wd[23:16];
            if (port_ws[3]) bram[widx][31:24] <= port_wd[31:24];
        end
        bram_do <= bram[widx];
    end

    reg        sel_ram; reg [31:0] io_rdata;
    always @(posedge clk) begin
        port_ready <= 1'b0; utx_start <= 1'b0;
        if (access) begin
            port_ready <= 1'b1; sel_ram <= is_ram;
            if (is_write) begin
                if (is_utx) begin
                    utx_byte <= port_wd[7:0]; utx_start <= 1'b1;
`ifdef SIM_UART_TAP
                    $write("%c", port_wd[7:0]);   // nur Simulation: Byte direkt mitlesen
`endif
                end
            end else begin
                if      (is_clint) io_rdata <= clint_rdata;
                else if (is_ustat) io_rdata <= {30'b0, 1'b0, utx_busy};
                else               io_rdata <= 32'd0;
            end
        end
    end
    wire [31:0] port_rdata = sel_ram ? bram_do : io_rdata;

    // Rueckverteilung an den gewaehlten Master; der andere stallt (ready=0).
    integer k;
    always @* begin
        for (k=0;k<NH;k=k+1) begin mrdy[k]=1'b0; mrda[k]=32'd0; end
        if (gnt != 2'd2) begin mrdy[sel]=port_ready; mrda[sel]=port_rdata; end
    end
endmodule
