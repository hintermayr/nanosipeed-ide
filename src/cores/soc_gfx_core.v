// soc_gfx_core – RISC-V + Grafik-Framebuffer (ohne Gowin-Primitive, simulierbar).
// Wie soc_hdmi_core, aber Ausgabe über gfx_gen (320x200, 4 Farben). Die CPU (bzw.
// ein CPU-Emulator als Firmware) schreibt Pixelbytes in den Framebuffer
// (0x03000000, 16 KiB, byteweise). Für den CPC-6128-Emulator.
//   0x02000000 LED  0x02000008/0C UART TX/Status  0x02000014 UART RX
//   0x03000000.. Framebuffer (Mode-1-Bytes: 4 Pixel/Byte, 2 bpp)
`default_nettype none

module soc_gfx_core #(parameter WORDS = 8192, parameter DIVISOR = 234) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        pclk,
    input  wire [9:0]  hc,
    input  wire [9:0]  vc,
    input  wire        de,
    input  wire        hs,
    input  wire        vs,
    input  wire        uart_rx_pin,
    output wire        uart_tx_pin,
    output wire        sd_sck,
    output wire        sd_mosi,
    input  wire        sd_miso,
    output wire        sd_cs,
    output wire [5:0]  led,
    output wire [7:0]  red,
    output wire [7:0]  green,
    output wire [7:0]  blue,
    output wire        de_o,
    output wire        hs_o,
    output wire        vs_o
);
    localparam RAMB = WORDS*4;

    wire        mem_valid, mem_instr, mem_ready;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    reg  [31:0] mem_rdata;

    picorv32 #(
        .PROGADDR_RESET(32'h0000_0000), .STACKADDR(RAMB),
        .BARREL_SHIFTER(1), .COMPRESSED_ISA(0),
        .ENABLE_MUL(0), .ENABLE_DIV(0), .ENABLE_IRQ(0)
    ) cpu (
        .clk(clk), .resetn(resetn), .trap(),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_ready(mem_ready),
        .mem_addr(mem_addr), .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb), .mem_rdata(mem_rdata),
        .mem_la_read(), .mem_la_write(), .mem_la_addr(), .mem_la_wdata(), .mem_la_wstrb(),
        .pcpi_valid(), .pcpi_insn(), .pcpi_rs1(), .pcpi_rs2(),
        .pcpi_wr(1'b0), .pcpi_rd(32'b0), .pcpi_wait(1'b0), .pcpi_ready(1'b0),
        .irq(32'b0), .eoi(), .trace_valid(), .trace_data()
    );

    reg [31:0] ram [0:WORDS-1];
    initial $readmemh("firmware.hex", ram);
    wire [$clog2(WORDS)-1:0] widx = mem_addr[$clog2(WORDS)+1:2];

    wire is_ram  = (mem_addr < RAMB);
    wire is_gout = (mem_addr == 32'h0200_0000);
    wire is_utx  = (mem_addr == 32'h0200_0008);
    wire is_ust  = (mem_addr == 32'h0200_000C);
    wire is_urx  = (mem_addr == 32'h0200_0014);
    wire is_sdc  = (mem_addr == 32'h0200_0020);
    wire is_sdb  = (mem_addr == 32'h0200_0024);
    wire is_sdd  = (mem_addr == 32'h0200_0028);
    wire is_sdi  = (mem_addr == 32'h0200_002C);
    wire is_fb   = (mem_addr[31:24] == 8'h03);

    reg [5:0] gpio = 0;
    assign led = ~gpio;

    reg uart_start; reg [7:0] uart_byte; wire uart_busy;
    uart_tx #(.DIVISOR(DIVISOR)) utx (.clk(clk), .start(uart_start), .data(uart_byte),
                                      .tx(uart_tx_pin), .busy(uart_busy));
    wire [7:0] urx_data; wire urx_ready;
    uart_rx #(.DIVISOR(DIVISOR)) urx (.clk(clk), .rx(uart_rx_pin), .data(urx_data), .ready(urx_ready));
    reg [7:0] rx_byte = 0; reg rx_have = 0;

    // SD-Karte
    reg         sd_init = 0, sd_read = 0, sd_write = 0;
    reg  [31:0] sd_blk = 0;
    reg  [8:0]  sd_ptr = 0, sd_waddr = 0;
    reg  [7:0]  sd_wdata = 0;  reg sd_we = 0;
    wire [7:0]  sd_rdata;  wire sd_busy, sd_ready, sd_error;
    sd_spi #(.DIV(34)) u_sd (.clk(clk), .rst(!resetn), .init_start(sd_init), .read_start(sd_read),
        .write_start(sd_write), .blk(sd_blk), .host_we(sd_we), .host_waddr(sd_waddr),
        .host_wdata(sd_wdata), .host_raddr(sd_ptr), .host_rdata(sd_rdata),
        .busy(sd_busy), .ready(sd_ready), .error(sd_error),
        .sck(sd_sck), .mosi(sd_mosi), .miso(sd_miso), .cs(sd_cs));

    reg        fb_we; reg [13:0] fb_waddr; reg [7:0] fb_wdata;
    wire [1:0] vlane = mem_wstrb[0] ? 2'd0 : mem_wstrb[1] ? 2'd1 : mem_wstrb[2] ? 2'd2 : 2'd3;
    wire [7:0] vbyte = mem_wdata[vlane*8 +: 8];
    wire [13:0] faddr = mem_addr[13:0] + {12'd0, vlane};

    gfx_gen u_gfx (
        .pclk(pclk), .hc(hc), .vc(vc), .de(de), .hs(hs), .vs(vs),
        .wclk(clk), .we(fb_we), .waddr(fb_waddr), .wdata(fb_wdata),
        .red(red), .green(green), .blue(blue), .de_o(de_o), .hs_o(hs_o), .vs_o(vs_o)
    );

    reg ready;
    assign mem_ready = ready;

    always @(posedge clk) begin
        ready      <= 1'b0;
        uart_start <= 1'b0;
        fb_we      <= 1'b0;
        sd_init <= 1'b0; sd_read <= 1'b0; sd_write <= 1'b0; sd_we <= 1'b0;
        if (urx_ready) begin rx_byte <= urx_data; rx_have <= 1'b1; end
        if (!resetn) begin
            gpio <= 0; rx_have <= 1'b0;
        end else if (mem_valid && !ready) begin
            ready     <= 1'b1;
            mem_rdata <= 32'h0;
            if (is_ram) begin
                mem_rdata <= ram[widx];
                if (mem_wstrb[0]) ram[widx][ 7: 0] <= mem_wdata[ 7: 0];
                if (mem_wstrb[1]) ram[widx][15: 8] <= mem_wdata[15: 8];
                if (mem_wstrb[2]) ram[widx][23:16] <= mem_wdata[23:16];
                if (mem_wstrb[3]) ram[widx][31:24] <= mem_wdata[31:24];
            end else if (is_gout) begin
                if (mem_wstrb[0]) gpio <= mem_wdata[5:0];
                mem_rdata <= {26'b0, gpio};
            end else if (is_utx) begin
                if (|mem_wstrb) begin uart_byte <= mem_wdata[7:0]; uart_start <= 1'b1; end
            end else if (is_ust) begin
                mem_rdata <= {30'b0, rx_have, uart_busy};
            end else if (is_urx) begin
                mem_rdata <= {24'b0, rx_byte}; rx_have <= 1'b0;
            end else if (is_sdc) begin
                if (|mem_wstrb) begin sd_init <= mem_wdata[0]; sd_read <= mem_wdata[1]; sd_write <= mem_wdata[2]; end
                mem_rdata <= {29'b0, sd_error, sd_ready, sd_busy};
            end else if (is_sdb) begin
                if (|mem_wstrb) sd_blk <= mem_wdata; mem_rdata <= sd_blk;
            end else if (is_sdi) begin
                if (|mem_wstrb) sd_ptr <= mem_wdata[8:0]; mem_rdata <= {23'b0, sd_ptr};
            end else if (is_sdd) begin
                if (|mem_wstrb) begin sd_waddr <= sd_ptr; sd_wdata <= mem_wdata[7:0]; sd_we <= 1'b1; end
                mem_rdata <= {24'b0, sd_rdata};
                sd_ptr <= sd_ptr + 9'd1;
            end else if (is_fb) begin
                if (|mem_wstrb) begin fb_we <= 1'b1; fb_waddr <= faddr; fb_wdata <= vbyte; end
            end
        end
    end
endmodule
