// soc_wiz_top.v – Test-SoC fuer die WIZnet-W5500-Ethernet-Anbindung:
// 1 Kern + Block-RAM + UART + SPI-Master (bei 0x0200_A000) zu einem W5500.
// Die Software (Treiber) baut die W5500-SPI-Rahmen; CS wird per Register gesteuert.
// Registerkarte (Basis 0x0200_A000):
//   0x00 W  SPI_DATA   Byte senden (startet Transfer, wenn nicht busy)
//   0x00 R  SPI_DATA   zuletzt empfangenes Byte
//   0x04 R  SPI_STAT   Bit0 = busy
//   0x08 W  SPI_CS     Bit0 = CS-Pegel (0 = CS aktiv/low, 1 = CS inaktiv/high)
`default_nettype none

module soc_wiz_top #(
    parameter UART_DIV   = 234,
    parameter SPI_DIV    = 4,
    parameter BRAM_WORDS = 8192,
    parameter BRAM_INIT  = "firmware.hex"
) (
    input  wire clk,
    input  wire resetn,
    output wire uart_txd,
    output wire wiz_sck,
    output wire wiz_mosi,
    output reg  wiz_cs_n,
    input  wire wiz_miso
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
    wire is_spi   = (mem_addr[31:12] == 20'h0200A);
    wire [7:0] soff= mem_addr[7:0];
    wire is_write = (mem_wstrb != 4'b0);
    wire access   = mem_valid && !mem_ready;

    // UART-TX
    reg        utx_start; reg [7:0] utx_byte; wire utx_busy;
    uart_tx #(.DIVISOR(UART_DIV)) u_tx (.clk(clk), .start(utx_start), .data(utx_byte),
                                        .tx(uart_txd), .busy(utx_busy));

    // SPI-Master zum W5500
    reg        spi_start; reg [7:0] spi_tx; wire [7:0] spi_rx; wire spi_busy;
    spi_master #(.DIV(SPI_DIV)) u_spi (
        .clk(clk), .resetn(resetn), .start(spi_start), .tx(spi_tx),
        .rx(spi_rx), .busy(spi_busy), .sck(wiz_sck), .mosi(wiz_mosi), .miso(wiz_miso));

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

    reg        sel_ram, sel_spi; reg [31:0] io_rdata;
    initial wiz_cs_n = 1'b1;
    always @(posedge clk) begin
        mem_ready <= 1'b0; utx_start <= 1'b0; spi_start <= 1'b0;
        if (!resetn) wiz_cs_n <= 1'b1;
        if (access) begin
            mem_ready <= 1'b1; sel_ram <= is_ram; sel_spi <= is_spi;
            if (is_write) begin
                if (is_utx) begin
                    utx_byte <= mem_wdata[7:0]; utx_start <= 1'b1;
`ifdef SIM_UART_TAP
                    $write("%c", mem_wdata[7:0]);
`endif
                end else if (is_spi) begin
                    if      (soff==8'h00) begin spi_tx <= mem_wdata[7:0]; spi_start <= 1'b1; end
                    else if (soff==8'h08) wiz_cs_n <= mem_wdata[0];
                end
            end else begin
                if      (is_ustat) io_rdata <= {30'b0, 1'b0, utx_busy};
                else if (is_spi && soff==8'h00) io_rdata <= {24'b0, spi_rx};
                else if (is_spi && soff==8'h04) io_rdata <= {31'b0, spi_busy};
                else               io_rdata <= 32'd0;
            end
        end
    end
    always @* begin
        if (sel_ram) mem_rdata = bram_do;
        else         mem_rdata = io_rdata;
    end
endmodule
