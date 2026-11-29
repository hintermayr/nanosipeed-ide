// soc_crypto_top.v – schlankes Test-SoC fuer die SHA-256-Kryptoeinheit:
// 1 Kern + gemeinsames Block-RAM + UART-TX + sha256_accel (bei 0x0200_8000).
// Dient der Verifikation (sim_crypto.sh) und als Vorlage, wie die Einheit in
// einen groesseren SoC (Board/Linux) eingebunden wird.
`default_nettype none

module soc_crypto_top #(
    parameter UART_DIV   = 234,
    parameter BRAM_WORDS = 8192,          // 32 KiB
    parameter BRAM_INIT  = "firmware.hex"
) (
    input  wire clk,
    input  wire resetn,
    output wire uart_txd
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
        .irq_timer(1'b0), .irq_soft(1'b0), .irq_ext(1'b0),
        .amo_hold());

    wire is_ram   = (mem_addr < (BRAM_WORDS*4));
    wire is_utx   = (mem_addr == 32'h0200_0008);
    wire is_ustat = (mem_addr == 32'h0200_000C);
    wire is_sha   = (mem_addr[31:12] == 20'h02008);   // 0x0200_8000 SHA-256
    wire is_aes   = (mem_addr[31:12] == 20'h02009);   // 0x0200_9000 AES-128
    wire is_write = (mem_wstrb != 4'b0);
    wire access   = mem_valid && !mem_ready;

    // UART-TX
    reg        utx_start; reg [7:0] utx_byte; wire utx_busy;
    uart_tx #(.DIVISOR(UART_DIV)) u_tx (.clk(clk), .start(utx_start), .data(utx_byte),
                                        .tx(uart_txd), .busy(utx_busy));

    // SHA-256-Kryptoeinheit
    wire [31:0] sha_rdata;
    sha256_accel u_sha (
        .clk(clk), .resetn(resetn),
        .wen(is_sha && access && is_write), .ren(is_sha && access && !is_write),
        .addr(mem_addr), .wdata(mem_wdata), .rdata(sha_rdata));

    // AES-128-Kryptoeinheit
    wire [31:0] aes_rdata;
    aes_accel u_aes (
        .clk(clk), .resetn(resetn),
        .wen(is_aes && access && is_write), .ren(is_aes && access && !is_write),
        .addr(mem_addr), .wdata(mem_wdata), .rdata(aes_rdata));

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

    reg        sel_ram, sel_sha, sel_aes; reg [31:0] io_rdata;
    always @(posedge clk) begin
        mem_ready <= 1'b0; utx_start <= 1'b0;
        if (access) begin
            mem_ready <= 1'b1; sel_ram <= is_ram; sel_sha <= is_sha; sel_aes <= is_aes;
            if (is_write) begin
                if (is_utx) begin
                    utx_byte <= mem_wdata[7:0]; utx_start <= 1'b1;
`ifdef SIM_UART_TAP
                    $write("%c", mem_wdata[7:0]);
`endif
                end
            end else begin
                if      (is_ustat) io_rdata <= {30'b0, 1'b0, utx_busy};
                else               io_rdata <= 32'd0;
            end
        end
    end
    always @* begin
        if (sel_ram)      mem_rdata = bram_do;
        else if (sel_sha) mem_rdata = sha_rdata;
        else if (sel_aes) mem_rdata = aes_rdata;
        else              mem_rdata = io_rdata;
    end
endmodule
