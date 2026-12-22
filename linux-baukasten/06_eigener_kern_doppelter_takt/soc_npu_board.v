// soc_npu_board.v – minimaler board-fertiger SoC-Top MIT INT8-NPU @0x0200E, um den
// NPU auf echter Hardware per Monitor-Firmware (npu_mon.c, 'npu?'/'npu!') zu prüfen.
// Kopie von soc_core_board.v (gleiche Ports -> gleiche soc_core_board.cst) + npu_soc.
// Tang Nano 20K (GW2AR-18C): der selbstgebaute Kern läuft auf echtem Silizium,
// Konsole über UART, Status über LEDs, NPU als MMIO-Peripherie @0x0200_E000.
//
//   rv32ima_mmu_core  – eigene CPU (RV32IMA + Zicsr + M/S/U + Sv32)  [M1-M5]
//   clint / plic      – Timer-/Software-/externer Interrupt          [M6]
//   uart_tx / uart_rx – serielle Konsole (115200 8N1 @ 27 MHz)
//   Boot-BRAM         – On-Chip-RAM mit der Boot-Firmware            [M8-Stil]
//   GPIO_OUT          – 6 Onboard-LEDs
//
// Bewusst OHNE den externen 8-MB-SDRAM: der eingebettete GW2AR-Die ist 32-Bit
// breit (IO_sdram_dq[31:0], „magische" Pins) und braucht einen 32-Bit-Controller
// + PLL – das ist der nächste M9b-Schritt. Dieser Build beweist zuerst den Kern
// selbst auf der Hardware. Funktional identisch zum in Sim geprüften Fabric
// (soc_linux_top ohne SDRAM-Fenster).
//
// Speicherkarte (Byte-Adressen):
//   0x0000_0000 .. BRAM-Ende : Boot-BRAM
//   0x0200_0000              : GPIO_OUT (Bits 5:0 -> LEDs; invertiert, LEDs aktiv-low)
//   0x0200_0008              : UART_TX   (Byte senden)
//   0x0200_000C              : UART_STAT (Bit0=tx_busy, Bit1=rx_valid)
//   0x0200_0014              : UART_RX   (empfangenes Byte, löscht rx_valid)
//   0x0201_0000 .. 0x0201_FFFF : CLINT
//   0x0C00_0000 .. 0x0CFF_FFFF : PLIC
//   0x0200_E000 .. 0x0200_EFFF : INT8-NPU (npu_soc -> npu_mmio)
`default_nettype none

module soc_npu_board #(
    parameter UART_DIV   = 234,      // 27 MHz / 115200
    parameter BRAM_WORDS = 4096,     // 16 KiB Boot-BRAM
    parameter BRAM_INIT  = "firmware.hex"
) (
    input  wire       clk27,
    output wire       uart_tx_pin,
    input  wire       uart_rx_pin,
    output wire [5:0] led
);
    wire clk = clk27;

    // ---- Power-On-Reset (kein externer Reset-Knopf nötig) ----
    reg [7:0] por = 8'd0;
    reg       resetn = 1'b0;
    always @(posedge clk) begin
        if (por != 8'hFF) begin por <= por + 8'd1; resetn <= 1'b0; end
        else resetn <= 1'b1;
    end

    // ---------------- CPU-Bus ----------------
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

    // ---------------- Adressdekodierung ----------------
    wire is_ram   = (mem_addr < (BRAM_WORDS*4));
    wire is_clint = (mem_addr[31:16] == 16'h0201);
    wire is_plic  = (mem_addr[31:24] == 8'h0C);
    wire is_gpio  = (mem_addr == 32'h0200_0000);
    wire is_utx   = (mem_addr == 32'h0200_0008);
    wire is_ustat = (mem_addr == 32'h0200_000C);
    wire is_urx   = (mem_addr == 32'h0200_0014);
    wire is_npu   = (mem_addr[31:12] == 20'h0200E);   // INT8-NPU-Beschleuniger

    wire is_write = (mem_wstrb != 4'b0);
    wire access   = mem_valid && !mem_ready;

    // ---------------- UART ----------------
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

    // ---------------- CLINT / PLIC ----------------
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

    // ---------------- INT8-NPU @0x0200E (gleiches Haus-Muster wie im grossen SoC) ----
    wire [31:0] npu_rdata; wire npu_irq;
    npu_soc u_npu (
        .clk(clk), .resetn(resetn),
        .wen(is_npu && access && is_write), .ren(is_npu && access && !is_write),
        .addr(mem_addr), .wdata(mem_wdata), .rdata(npu_rdata), .irq(npu_irq));

    // ---------------- GPIO / LEDs ----------------
    reg [5:0] gpio_out;
    assign led = ~gpio_out;    // Onboard-LEDs sind aktiv-low

    // ---------------- Boot-BRAM (eigener Block -> BSRAM-Inferenz) ----------------
    // Wichtig: unbedingter, registrierter Leseport in eigenem always-Block, damit
    // yosys/nextpnr dies auf echtes Block-RAM (BSRAM) abbilden statt auf LUT-RAM.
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
        bram_do <= bram[widx];      // jede Taktflanke: 1-Takt-Leselatenz
    end

    // ---------------- restlicher Bus (Einzeltakt) ----------------
    reg         sel_ram;            // merkt sich, ob der Zugriff ins BRAM ging
    reg  [31:0] sc_rdata;           // Lesedaten der Nicht-BRAM-Slaves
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
                // BRAM-Schreiben läuft über ram_we im BRAM-Block.
            end else begin
                if      (is_clint) sc_rdata <= clint_rdata;
                else if (is_plic)  sc_rdata <= plic_rdata;
                else if (is_npu)   sc_rdata <= npu_rdata;
                else if (is_gpio)  sc_rdata <= {26'b0, gpio_out};
                else if (is_ustat) sc_rdata <= {30'b0, rx_valid, utx_busy};
                else if (is_urx)   begin sc_rdata <= {24'b0, rx_data}; rx_valid <= 1'b0; end
                else               sc_rdata <= 32'd0;
            end
        end
    end
endmodule
