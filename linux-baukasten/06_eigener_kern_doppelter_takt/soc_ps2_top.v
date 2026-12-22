// soc_ps2_top.v – Test-SoC fuer die PS/2-Schnittstelle:
// Kern + Block-RAM + UART + PS/2-Empfaenger (ps2_rx) bei 0x0200_B000.
// Registerkarte (Basis 0x0200_B000):
//   0x00 R  PS2_DATA   zuletzt empfangener Scancode (8 Bit)
//   0x04 R  PS2_STAT   Bit0 = avail (neuer Scancode da), Bit1 = Paritaetsfehler
//   0x08 W  PS2_ACK    Schreiben quittiert/loescht avail
`default_nettype none

module soc_ps2_top #(
    parameter UART_DIV   = 234,
    parameter BRAM_WORDS = 8192,
    parameter BRAM_INIT  = "firmware.hex"
) (
    input  wire clk,
    input  wire resetn,
    output wire uart_txd,
    input  wire ps2_clk,
    input  wire ps2_data
);
    wire        mem_valid, mem_instr;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    reg         mem_ready;
    reg  [31:0] mem_rdata;

    rv32ima_mmu_core cpu (
        .clk(clk), .resetn(resetn),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
        .mem_ready(mem_ready), .mem_rdata(mem_rdata),
        .irq_timer(1'b0), .irq_soft(1'b0), .irq_ext(1'b0), .amo_hold());

    wire is_ram   = (mem_addr < (BRAM_WORDS*4));
    wire is_utx   = (mem_addr == 32'h0200_0008);
    wire is_ustat = (mem_addr == 32'h0200_000C);
    wire is_ps2   = (mem_addr[31:12] == 20'h0200B);
    wire [7:0] poff= mem_addr[7:0];
    wire is_write = (mem_wstrb != 4'b0);
    wire access   = mem_valid && !mem_ready;

    // UART-TX
    reg        utx_start; reg [7:0] utx_byte; wire utx_busy;
    uart_tx #(.DIVISOR(UART_DIV)) u_tx (.clk(clk), .start(utx_start), .data(utx_byte),
                                        .tx(uart_txd), .busy(utx_busy));

    // PS/2-Empfaenger
    wire [7:0] ps2_code; wire ps2_valid, ps2_perr;
    ps2_rx u_ps2 (.clk(clk), .resetn(resetn), .ps2_clk(ps2_clk), .ps2_data(ps2_data),
                  .scancode(ps2_code), .valid(ps2_valid), .perr(ps2_perr));
    reg [7:0] code_r; reg avail, perr_r;
    always @(posedge clk) begin
        if (!resetn) begin avail<=1'b0; perr_r<=1'b0; end
        else begin
            if (ps2_valid) begin code_r<=ps2_code; perr_r<=ps2_perr; avail<=1'b1; end
            if (is_ps2 && access && is_write && poff==8'h08) avail<=1'b0;   // ACK
        end
    end

    // Block-RAM
    (* syn_ramstyle = "block_ram" *)
    reg [31:0] bram [0:BRAM_WORDS-1];
    initial if (BRAM_INIT != "") $readmemh(BRAM_INIT, bram);
    wire [31:0] widx = mem_addr >> 2;
    wire        ram_we = access && is_write && is_ram;
    reg  [31:0] bram_do;
    always @(posedge clk) begin
        if (ram_we) begin
            if (mem_wstrb[0]) bram[widx][7:0]   <= mem_wdata[7:0];
            if (mem_wstrb[1]) bram[widx][15:8]  <= mem_wdata[15:8];
            if (mem_wstrb[2]) bram[widx][23:16] <= mem_wdata[23:16];
            if (mem_wstrb[3]) bram[widx][31:24] <= mem_wdata[31:24];
        end
        bram_do <= bram[widx];
    end

    reg        sel_ram; reg [31:0] io_rdata;
    always @(posedge clk) begin
        mem_ready <= 1'b0; utx_start <= 1'b0;
        if (access) begin
            mem_ready <= 1'b1; sel_ram <= is_ram;
            if (is_write) begin
                if (is_utx) begin
                    utx_byte <= mem_wdata[7:0]; utx_start <= 1'b1;
`ifdef SIM_UART_TAP
                    $write("%c", mem_wdata[7:0]);
`endif
                end
            end else begin
                if      (is_ustat) io_rdata <= {30'b0, 1'b0, utx_busy};
                else if (is_ps2 && poff==8'h00) io_rdata <= {24'b0, code_r};
                else if (is_ps2 && poff==8'h04) io_rdata <= {30'b0, perr_r, avail};
                else               io_rdata <= 32'd0;
            end
        end
    end
    always @* mem_rdata = sel_ram ? bram_do : io_rdata;
endmodule
