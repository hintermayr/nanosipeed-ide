// soc_hdmi_core – RISC-V-Terminal-Kern (ohne Gowin-Primitive, simulierbar).
// PicoRV32 + RAM + memory-mapped Peripherie (LED, UART TX+RX, Video-RAM) +
// Textgenerator. Die CPU schreibt Zeichen in den Video-RAM (0x03000000); das
// Bild entsteht über text_gen und wird vom Top (soc_hdmi) per HDMI ausgegeben.
// Terminal: UART-Eingabe -> Bildschirm, Echo zurück über UART.
//   0x02000000 GPIO-LED   0x02000008 UART-TX   0x0200000C UART-Status
//   (Bit0=TX busy, Bit1=RX-Byte da)   0x02000014 UART-RX (lesen leert)
//   0x03000000.. Video-RAM (80x60 Zeichen, byteweise)
`default_nettype none

module soc_hdmi_core #(parameter WORDS = 8192, parameter DIVISOR = 234) (
    input  wire        clk,          // CPU-/Schreibtakt (27 MHz)
    input  wire        resetn,
    // Anzeige-Domäne (vom Top)
    input  wire        pclk,
    input  wire [9:0]  hc,
    input  wire [9:0]  vc,
    input  wire        de,
    input  wire        hs,
    input  wire        vs,
    // UART
    input  wire        uart_rx_pin,
    output wire        uart_tx_pin,
    input  wire        ps2_clk,
    input  wire        ps2_data,
    output wire [5:0]  led,
    // Pixel-Ausgang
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
    wire is_ps2  = (mem_addr == 32'h0200_0018);                   // PS/2 (bit8=da, [7:0]=Scancode)
    wire is_vram = (mem_addr[31:24] == 8'h03) && !mem_addr[16];   // 0x03000000 Zeichen
    wire is_cram = (mem_addr[31:24] == 8'h03) &&  mem_addr[16];   // 0x03010000 Farbe

    reg  [5:0] gpio = 0;
    assign led = ~gpio;

    // UART-Sender
    reg        uart_start; reg [7:0] uart_byte; wire uart_busy;
    uart_tx #(.DIVISOR(DIVISOR)) utx (.clk(clk), .start(uart_start), .data(uart_byte),
                                      .tx(uart_tx_pin), .busy(uart_busy));
    // UART-Empfänger
    wire [7:0] urx_data; wire urx_ready;
    uart_rx #(.DIVISOR(DIVISOR)) urx (.clk(clk), .rx(uart_rx_pin), .data(urx_data), .ready(urx_ready));
    reg [7:0] rx_byte = 0; reg rx_have = 0;

    // PS/2-Tastatur
    wire [7:0] ps2_code; wire ps2_valid;
    ps2_rx u_ps2 (.clk(clk), .ps2_clk(ps2_clk), .ps2_data(ps2_data), .data(ps2_code), .valid(ps2_valid));
    reg [7:0] ps2_byte = 0; reg ps2_have = 0;

    // Video-RAM-Schreibport (byteweise, aktive Lane bestimmen)
    reg        txt_we, txt_cwe; reg [12:0] txt_waddr; reg [7:0] txt_wdata;
    wire [1:0] vlane = mem_wstrb[0] ? 2'd0 : mem_wstrb[1] ? 2'd1 : mem_wstrb[2] ? 2'd2 : 2'd3;
    wire [7:0] vbyte = mem_wdata[vlane*8 +: 8];
    wire [12:0] vaddr = mem_addr[12:0] + {11'd0, vlane};

    text_gen u_txt (
        .pclk(pclk), .hc(hc), .vc(vc), .de(de), .hs(hs), .vs(vs),
        .wclk(clk), .we(txt_we), .waddr(txt_waddr), .wdata(txt_wdata),
        .cwe(txt_cwe), .cwaddr(txt_waddr), .cwdata(txt_wdata),
        .red(red), .green(green), .blue(blue), .de_o(de_o), .hs_o(hs_o), .vs_o(vs_o)
    );

    reg ready;
    assign mem_ready = ready;

    always @(posedge clk) begin
        ready      <= 1'b0;
        uart_start <= 1'b0;
        txt_we     <= 1'b0;
        txt_cwe    <= 1'b0;
        if (urx_ready) begin rx_byte <= urx_data; rx_have <= 1'b1; end
        if (ps2_valid) begin ps2_byte <= ps2_code; ps2_have <= 1'b1; end
        if (!resetn) begin
            gpio <= 0; rx_have <= 1'b0; ps2_have <= 1'b0;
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
                mem_rdata <= {24'b0, rx_byte};
                rx_have   <= 1'b0;                 // Lesen leert
            end else if (is_ps2) begin
                mem_rdata <= {23'b0, ps2_have, ps2_byte};
                ps2_have  <= 1'b0;                 // Lesen leert
            end else if (is_vram) begin
                if (|mem_wstrb) begin
                    txt_we    <= 1'b1;
                    txt_waddr <= vaddr;
                    txt_wdata <= vbyte;
                end
            end else if (is_cram) begin
                if (|mem_wstrb) begin
                    txt_cwe   <= 1'b1;
                    txt_waddr <= vaddr;
                    txt_wdata <= vbyte;
                end
            end
        end
    end
endmodule
