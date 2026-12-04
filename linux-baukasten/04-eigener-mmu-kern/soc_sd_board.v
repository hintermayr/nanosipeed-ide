// soc_sd_board.v – Board-SoC wie soc_core_board, zusaetzlich mit SD-Controller
// (sd_mac -> sd_spi) an 0x0200_4000. Fuer den FAT32-Test auf echter Hardware:
// die Firmware (fat32_demo.c) initialisiert die microSD im SPI-Modus, mountet
// FAT32 und listet das Root-Verzeichnis ueber UART.
//
// SD-Pins laut offiziellem Tang-Nano-20K-Schaltplan (microSD im SPI-Modus):
//   sd_sck  = SDIO_CLK = Pin 83
//   sd_mosi = SDIO_CMD = Pin 82
//   sd_miso = SDIO_D0  = Pin 84
//   sd_cs   = SDIO_D3  = Pin 81
//
// Speicherkarte wie soc_core_board, plus:
//   0x0200_4000 .. 0x0200_4FFF : SD-Controller (CTRL/BLK/BUFPTR/BUFDATA)
`default_nettype none

module soc_sd_board #(
    parameter UART_DIV   = 234,
    parameter BRAM_WORDS = 4096,
    parameter BRAM_INIT  = "firmware.hex"
) (
    input  wire       clk27,
    output wire       uart_tx_pin,
    input  wire       uart_rx_pin,
    output wire [5:0] led,
    output wire       sd_sck,
    output wire       sd_mosi,
    output wire       sd_cs,
    input  wire       sd_miso
);
    wire clk = clk27;

    reg [7:0] por = 8'd0;
    reg       resetn = 1'b0;
    always @(posedge clk) begin
        if (por != 8'hFF) begin por <= por + 8'd1; resetn <= 1'b0; end
        else resetn <= 1'b1;
    end

    wire        mem_valid, mem_instr;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    reg         mem_ready;
    wire        irq_timer, irq_soft, irq_ext;
    wire [31:0] mem_rdata_w;

    rv32ima_mmu_core cpu (
        .clk(clk), .resetn(resetn),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
        .mem_ready(mem_ready), .mem_rdata(mem_rdata_w),
        .irq_timer(irq_timer), .irq_soft(irq_soft), .irq_ext(irq_ext));

    wire is_ram   = (mem_addr < (BRAM_WORDS*4));
    wire is_clint = (mem_addr[31:16] == 16'h0201);
    wire is_plic  = (mem_addr[31:24] == 8'h0C);
    wire is_sd    = (mem_addr[31:12] == 20'h02004);
    wire is_gpio  = (mem_addr == 32'h0200_0000);
    wire is_utx   = (mem_addr == 32'h0200_0008);
    wire is_ustat = (mem_addr == 32'h0200_000C);
    wire is_urx   = (mem_addr == 32'h0200_0014);

    wire is_write = (mem_wstrb != 4'b0);
    wire access   = mem_valid && !mem_ready;

    reg        utx_start;
    reg  [7:0] utx_byte;
    wire       utx_busy;
    uart_tx #(.DIVISOR(UART_DIV)) u_tx (
        .clk(clk), .start(utx_start), .data(utx_byte), .tx(uart_tx_pin), .busy(utx_busy));
    wire [7:0] urx_byte;
    wire       urx_ready;
    uart_rx #(.DIVISOR(UART_DIV)) u_rx (
        .clk(clk), .rx(uart_rx_pin), .data(urx_byte), .ready(urx_ready));
    reg  [7:0] rx_data;
    reg        rx_valid;

    wire        clint_wen = is_clint && access && is_write;
    wire [31:0] clint_rdata;
    clint u_clint (.clk(clk), .resetn(resetn), .wen(clint_wen), .addr(mem_addr),
                   .wdata(mem_wdata), .rdata(clint_rdata),
                   .mtip(irq_timer), .msip_o(irq_soft));
    wire        plic_wen = is_plic && access && is_write;
    wire        plic_ren = is_plic && access && !is_write;
    wire [31:0] plic_rdata;
    plic u_plic (.clk(clk), .resetn(resetn), .ren(plic_ren), .wen(plic_wen),
                 .addr(mem_addr), .wdata(mem_wdata), .rdata(plic_rdata),
                 .src({6'b0, rx_valid}), .meip(irq_ext));

    // ---------------- SD-Controller ----------------
    wire [31:0] sd_rdata;
    sd_mac #(.DIV(34)) u_sd (            // DIV=34 -> ~397 kHz, SD-Init-tauglich (<400 kHz)
        .clk(clk), .resetn(resetn),
        .wen(is_sd && access && is_write), .ren(is_sd && access && !is_write),
        .addr(mem_addr), .wdata(mem_wdata), .rdata(sd_rdata),
        .sd_sck(sd_sck), .sd_mosi(sd_mosi), .sd_cs(sd_cs), .sd_miso(sd_miso));

    reg [5:0] gpio_out;
    assign led = ~gpio_out;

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

    reg         sel_ram;
    reg  [31:0] sc_rdata;
    assign mem_rdata_w = sel_ram ? bram_do : sc_rdata;

    always @(posedge clk) begin
        mem_ready <= 1'b0;
        utx_start <= 1'b0;
        if (urx_ready) begin rx_data <= urx_byte; rx_valid <= 1'b1; end

        if (!resetn) begin
            rx_valid <= 1'b0; gpio_out <= 6'd0;
        end else if (access) begin
            mem_ready <= 1'b1;
            sel_ram   <= is_ram;
            if (is_write) begin
                if      (is_gpio) gpio_out <= mem_wdata[5:0];
                else if (is_utx)  begin utx_byte <= mem_wdata[7:0]; utx_start <= 1'b1; end
            end else begin
                if      (is_clint) sc_rdata <= clint_rdata;
                else if (is_plic)  sc_rdata <= plic_rdata;
                else if (is_sd)    sc_rdata <= sd_rdata;
                else if (is_gpio)  sc_rdata <= {26'b0, gpio_out};
                else if (is_ustat) sc_rdata <= {30'b0, rx_valid, utx_busy};
                else if (is_urx)   begin sc_rdata <= {24'b0, rx_data}; rx_valid <= 1'b0; end
                else               sc_rdata <= 32'd0;
            end
        end
    end
endmodule
