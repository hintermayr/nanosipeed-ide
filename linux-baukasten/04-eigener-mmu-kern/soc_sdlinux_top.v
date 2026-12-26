// soc_sdlinux_top.v – wie soc_linux_top32 (Kern + 32-Bit-SDRAM + UART + CLINT/PLIC),
// ZUSAETZLICH ein memory-mapped SD-Karten-Controller (sd_mac -> sd_spi) bei
// 0x0200_4000. Fuer den "Kernel von SD laden"-Weg: die Boot-Firmware (boot_sd.c)
// liest Image + DTB von der FAT32-Karte ins SDRAM und springt nach S-Mode.
// Eigene Datei, damit der geprueFte soc_linux_top32 (Regression sim_m9b2) unberuehrt
// bleibt.
`default_nettype none

module soc_sdlinux_top #(
    parameter UART_DIV   = 234,
    parameter CON_DIV    = 27,    // Konsolen-UART: 27 MHz / 27 = exakt 1.000.000 Baud
                                  // (schneller Deploy ueber die Konsole; uart2 bleibt UART_DIV=115200)
    parameter BRAM_WORDS = 32768,
    // Default = reale SDRAM-Geometrie des Boards (AW=21); der Board-Top uebergibt
    // dieselben Werte. So ist auch die Default-Elaboration konsistent (kein
    // out-of-bounds-Select im l1cache bei AW<11).
    parameter ROWBITS = 11, parameter COLBITS = 8, parameter BABITS = 2,
    parameter T_RCD = 2, parameter T_RP = 2, parameter CL = 2,
    parameter T_RFC = 4, parameter T_MRD = 2, parameter INIT_WAIT = 8,
    parameter REF_INTERVAL = 128,
    // HDMI-Textkonsole optional: sie belegt die 2. rPLL (Video-Pixeltakt). Im
    // Zwei-Takt-Betrieb (CPU- + SDRAM-PLL) sind beide rPLLs vergeben -> HDMI aus.
    // Die Boot-/Linux-Konsole laeuft ohnehin ueber UART, nicht ueber HDMI.
    parameter USE_HDMI = 1,
    parameter BRAM_INIT = "firmware.hex"
) (
    input  wire        clk,             // schnelle CPU-/Cache-/MMIO-Taktdomaene
    input  wire        resetn,
    input  wire        clk_mem,         // langsame SDRAM-Taktdomaene (36 MHz, bewiesen)
    input  wire        resetn_mem,      // Reset in der SDRAM-Taktdomaene
    input  wire        clk27,           // Referenz fuer den HDMI-Video-PLL
    output wire        uart_txd,
    input  wire        uart_rxd,
    output wire        uart2_txd,       // 2. UART (Serial-SSH) @ 0x0200_1xxx
    input  wire        uart2_rxd,
    output wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n,
    output wire [1:0]  sd_ba,
    output wire [12:0] sd_a,
    output wire [3:0]  sd_dqm,
    inout  wire [31:0] sd_dq,
    // SD-Karte (SPI-Modus)
    output wire        sdc_sck,
    output wire        sdc_mosi,
    output wire        sdc_cs,
    input  wire        sdc_miso,
    // HDMI/DVI-Textkonsole (TMDS) + PS/2-Tastatur
    output wire        tmds_clk_p, tmds_clk_n,
    output wire        tmds_d0_p,  tmds_d0_n,
    output wire        tmds_d1_p,  tmds_d1_n,
    output wire        tmds_d2_p,  tmds_d2_n,
    inout  wire        ps2_clk,
    inout  wire        ps2_data,
    output wire        vid_lock,
    // Ethernet: SPI zum WIZnet W5500 (eth_mac)
    output wire        eth_sck,
    output wire        eth_mosi,
    output wire        eth_cs,
    input  wire        eth_miso,
    // Zusatz-Peripherie (eigene MMIO-Module ab 0x0200A)
    output wire        ws_dout,         // WS2812/NeoPixel-Datenleitung (0x0200A)
    output wire        ow_oe,           // 1-Wire: 1=Bus nach LOW (Tristate im Board-Top) (0x0200B)
    input  wire        ow_in,           // 1-Wire: aktueller Buspegel
    input  wire        quad_a,          // Quadratur-Encoder A (0x0200C)
    input  wire        quad_b,          // Quadratur-Encoder B
    input  wire        ir_in,           // IR-NEC-Empfaenger, aktiv-LOW (0x0200D)
    output wire [3:0]  dbg_wedge_state, // DIAGNOSE: FSM-Zustand beim laengsten Stall (fuer LEDs)
    output wire        dbg_fetch_stb    // DIAGNOSE: pulst je Befehls-Fetch (Heartbeat)
);
    assign dbg_wedge_state = wedge_state;
    assign dbg_fetch_stb   = fetch_stb;
    localparam AW = BABITS + ROWBITS + COLBITS;

    wire        mem_valid, mem_instr;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    wire        mem_ready;
    wire [31:0] mem_rdata;
    wire        irq_timer, irq_soft, irq_ext;
    wire [3:0]  cpu_dbg_state; wire [31:0] cpu_dbg_pc;
    // Wedge-Detektor-Register (vorzeitig deklariert, da im Lese-Mux genutzt)
    reg [27:0]  stall_cnt = 28'd0, wedge_max = 28'd0;
    reg [3:0]   wedge_state = 4'd0;
    reg [31:0]  wedge_pc = 32'd0;

    rv32ima_mmu_core cpu (
        .clk(clk), .resetn(resetn),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
        .mem_ready(mem_ready), .mem_rdata(mem_rdata),
        .irq_timer(irq_timer), .irq_soft(irq_soft), .irq_ext(irq_ext),
        .dbg_state(cpu_dbg_state), .dbg_pc(cpu_dbg_pc));

    wire is_ram   = (mem_addr < (BRAM_WORDS*4));
    wire is_sdram = (mem_addr[31] == 1'b1);
    wire is_clint = (mem_addr[31:16] == 16'h0201);
    wire is_plic  = (mem_addr[31:24] == 8'h0C);
    wire is_sdcard= (mem_addr[31:12] == 20'h02004);
    wire is_sdto  = (mem_addr[31:12] == 20'h02006);   // SDRAM-Timeout-Statusregister
    wire is_wedge = (mem_addr[31:12] == 20'h02007);   // Wedge-Detektor: 0x..00 {state,max}, 0x..04 pc
    wire is_console = (mem_addr[31:12] == 20'h02008);  // HDMI-Textkonsole + PS/2 (console_hdmi)
    wire is_eth   = (mem_addr[31:12] == 20'h02005);   // Ethernet SPI -> W5500 (eth_mac)
    wire is_coproc= (mem_addr[31:12] == 20'h02009);   // 2. CPU (Co-Prozessor) Mailbox
    wire is_ws    = (mem_addr[31:12] == 20'h0200A);   // WS2812/NeoPixel-Treiber
    wire is_ow    = (mem_addr[31:12] == 20'h0200B);   // 1-Wire-Busmaster (DS18B20)
    wire is_quad  = (mem_addr[31:12] == 20'h0200C);   // Quadratur-Encoder-Dekoder
    wire is_ir    = (mem_addr[31:12] == 20'h0200D);   // IR-NEC-Empfaenger
    wire is_npu   = (mem_addr[31:12] == 20'h0200E);   // INT8-NPU-Beschleuniger (TFLite-Kernels)
    wire is_utx   = (mem_addr == 32'h0200_0008);
    wire is_ustat = (mem_addr == 32'h0200_000C);
    wire is_urx   = (mem_addr == 32'h0200_0014);
    wire is_ucap  = (mem_addr == 32'h0200_0018);   // Konsolen-Capture: 1 = Firmware-getchar poppt die RX-FIFO NICHT (nsh rx exklusiv)
    wire is_uart2 = (mem_addr[31:12] == 20'h02001);   // 2. UART (sshd_nano-Leitung)
    wire is_write = (mem_wstrb != 4'b0);
    wire sc_access = mem_valid && !mem_ready && !is_sdram;
    // Host-Lesen des Co-Prozessor-Ausgabepuffers (SH-OUT, addr[11:10]=10) trifft
    // Block-RAM mit 1 Takt Leselatenz -> ein Wartetakt, damit coproc_rdata gueltig ist.
    wire cop_sh_read = is_coproc && !is_write && mem_addr[11] && !mem_addr[10];
    reg  cop_wait;

    // UART
    reg        utx_start; reg [7:0] utx_byte; wire utx_busy;
    uart_tx #(.DIVISOR(CON_DIV)) u_tx (.clk(clk), .start(utx_start), .data(utx_byte), .tx(uart_txd), .busy(utx_busy));
    wire [7:0] urx_byte; wire urx_ready;
    uart_rx #(.DIVISOR(CON_DIV)) u_rx (.clk(clk), .rx(uart_rxd), .data(urx_byte), .ready(urx_ready));
    // RX-FIFO 2048 Byte tief: haelt einen kompletten eingefuegten Kommando-Burst UND
    // ueberbrueckt Empfangs-Stalls. Beim schnellen Deploy (1 Mbaud) stiehlt ein
    // ~10ms-Timer-IRQ dem nsh-Leseloop die CPU; eine 256-B-FIFO (=2,56ms @ 1 Mbaud)
    // lief dabei ueber -> ~0,8 verlorene Bytes/s -> teure Resends. 2048 Byte (=16ms
    // @ 1 Mbaud) ueberstehen den IRQ-Stall -> praktisch verlustfreier Transfer.
    // 2048x8 = 16 Kbit = genau EIN BSRAM-Block (SDP) -> sauberes Mapping, kein LUT-RAM.
    reg [7:0] rxfifo[0:2047];
    reg [10:0] rxw=0, rxr=0; reg [11:0] rxcount=0;
    reg       con_cap=1'b0;               // Konsolen-Capture-Flag (von nsh ueber 0x02000018 gesetzt)
    wire rx_has  = (rxcount != 12'd0);
    wire rx_full = (rxcount == 12'd2048);

    // CLINT / PLIC
    wire        clint_wen = is_clint && sc_access && is_write;
    wire [31:0] clint_rdata;
    clint u_clint (.clk(clk), .resetn(resetn), .wen(clint_wen), .addr(mem_addr),
                   .wdata(mem_wdata), .rdata(clint_rdata), .mtip(irq_timer), .msip_o(irq_soft));
    wire        plic_wen = is_plic && sc_access && is_write;
    wire        plic_ren = is_plic && sc_access && !is_write;
    wire [31:0] plic_rdata;
    // NSRC=1: nur Quelle 1 (UART-RX) ist real verdrahtet; Linux nutzt den PLIC
    // ohnehin nicht (kein PLIC-Knoten im DTS). Das kürzt den kritischen Pfad
    // (Prioritäts-Resolver) von 7 auf 1 Vergleich -> höhere Fmax.
    plic #(.NSRC(1)) u_plic (.clk(clk), .resetn(resetn), .ren(plic_ren), .wen(plic_wen),
                 .addr(mem_addr), .wdata(mem_wdata), .rdata(plic_rdata),
                 .src(rx_has), .meip(irq_ext));

    // SD-Karte (SPI). Reset-Teiler 34 -> ~595 kHz @40,5 MHz (Init-tauglich, am
    // Board bewaehrt). Nach der Init schaltet die Firmware/der Treiber per
    // Register 0x14 auf Teiler 4 (~5 MHz) fuer den schnellen Datentransfer.
    wire [31:0] sdcard_rdata;
    sd_mac #(.DIV(34)) u_sdcard (
        .clk(clk), .resetn(resetn),
        .wen(is_sdcard && sc_access && is_write), .ren(is_sdcard && sc_access && !is_write),
        .addr(mem_addr), .wdata(mem_wdata), .rdata(sdcard_rdata),
        .sd_sck(sdc_sck), .sd_mosi(sdc_mosi), .sd_cs(sdc_cs), .sd_miso(sdc_miso));

    // HDMI/DVI-Textkonsole + PS/2-Tastatur (@0x0200_8000). Die SBI-Firmware
    // spiegelt die Konsolenausgabe hierher und liest Tastendruecke hieraus.
    wire [31:0] console_rdata;
    generate if (USE_HDMI) begin : g_hdmi
        console_hdmi u_console (
            .clk(clk), .resetn(resetn), .clk27(clk27),
            .wen(is_console && sc_access && is_write), .ren(is_console && sc_access && !is_write),
            .addr(mem_addr), .wdata(mem_wdata), .rdata(console_rdata),
            .tmds_clk_p(tmds_clk_p), .tmds_clk_n(tmds_clk_n),
            .tmds_d0_p(tmds_d0_p), .tmds_d0_n(tmds_d0_n),
            .tmds_d1_p(tmds_d1_p), .tmds_d1_n(tmds_d1_n),
            .tmds_d2_p(tmds_d2_p), .tmds_d2_n(tmds_d2_n),
            .ps2_clk(ps2_clk), .ps2_data(ps2_data), .vid_lock(vid_lock));
    end else begin : g_nohdmi
        // HDMI aus -> Video-PLL entfaellt (frei fuer die CPU-PLL). Ausgaenge tie-off.
        assign console_rdata = 32'd0;
        assign {tmds_clk_p,tmds_clk_n,tmds_d0_p,tmds_d0_n,
                tmds_d1_p,tmds_d1_n,tmds_d2_p,tmds_d2_n} = 8'd0;
        assign vid_lock = 1'b0;
        assign ps2_clk = 1'bz; assign ps2_data = 1'bz;
    end endgenerate

    // Ethernet-SPI-Master zum W5500 (DIV=4 -> SPI ~sysclk/8 ~5 MHz @40,5 MHz)
    wire [31:0] eth_rdata;
    eth_mac #(.DIV(4)) u_eth (
        .clk(clk), .resetn(resetn),
        .wen(is_eth && sc_access && is_write), .ren(is_eth && sc_access && !is_write),
        .addr(mem_addr), .wdata(mem_wdata), .rdata(eth_rdata),
        .eth_sck(eth_sck), .eth_mosi(eth_mosi), .eth_miso(eth_miso), .eth_cs(eth_cs));

    // Co-Prozessor (zweiter rv32i-Kern) als MMIO-Mailbox @ 0x0200_9000.
    // NO_COPROC (NPU-Variante): der 2. Kern wird NICHT instanziiert, um LUTs fuer
    // die NPU freizumachen (Standard-SoC bei 89% LUT -> Registerfile unplatzierbar).
    // 0x0200_9xxx liest dann 0; sshd_nano-SHA-Offload entfaellt in dieser Variante.
`ifdef NO_COPROC
    wire [31:0] coproc_rdata = 32'd0;
`else
    wire [31:0] coproc_rdata;
    coproc_soc u_coproc (
        .clk(clk), .resetn(resetn),
        .wen(is_coproc && sc_access && is_write), .ren(is_coproc && sc_access && !is_write),
        .addr(mem_addr), .wdata(mem_wdata), .rdata(coproc_rdata));
`endif

    // 2. UART @ 0x0200_1xxx: eigene serielle Leitung fuer sshd_nano am Board
    // (unabhaengig von der Konsolen-UART/Boot/Login). Gleiches 3-Register-
    // Interface wie die Konsolen-UART: 0x08=TX, 0x0C=STAT, 0x14=RX.
    wire [31:0] uart2_rdata;
    uart2_mmio #(.DIVISOR(UART_DIV)) u_uart2 (
        .clk(clk), .resetn(resetn),
        .wen(is_uart2 && sc_access && is_write), .ren(is_uart2 && sc_access && !is_write),
        .addr(mem_addr), .wdata(mem_wdata), .rdata(uart2_rdata),
        .uart_txd(uart2_txd), .uart_rxd(uart2_rxd));

    // ---- Zusatz-Peripherie ab 0x0200A (Default-Timing = 27 MHz) ----
    wire [31:0] ws_rdata;
    ws2812_mmio #(.NLEDS(8)) u_ws (
        .clk(clk), .resetn(resetn),
        .wen(is_ws && sc_access && is_write), .ren(is_ws && sc_access && !is_write),
        .addr(mem_addr), .wdata(mem_wdata), .rdata(ws_rdata), .dout(ws_dout));

    wire [31:0] ow_rdata;
    onewire_mmio u_ow (
        .clk(clk), .resetn(resetn),
        .wen(is_ow && sc_access && is_write), .ren(is_ow && sc_access && !is_write),
        .addr(mem_addr), .wdata(mem_wdata), .rdata(ow_rdata),
        .ow_oe(ow_oe), .ow_in(ow_in));

    wire [31:0] quad_rdata;
    quad_mmio u_quad (
        .clk(clk), .resetn(resetn),
        .wen(is_quad && sc_access && is_write), .ren(is_quad && sc_access && !is_write),
        .addr(mem_addr), .wdata(mem_wdata), .rdata(quad_rdata),
        .quad_a(quad_a), .quad_b(quad_b));

    wire [31:0] ir_rdata;
    irnec_mmio u_ir (
        .clk(clk), .resetn(resetn),
        .wen(is_ir && sc_access && is_write), .ren(is_ir && sc_access && !is_write),
        .addr(mem_addr), .wdata(mem_wdata), .rdata(ir_rdata), .ir_in(ir_in));

    // INT8-NPU-Beschleuniger (MMIO) @ 0x0200E - rechnet quantisierte TFLite-Kernels
    // (Conv/FC) auf den DSP-Bloecken; Linux orchestriert, pollt STATUS-done (npu_irq
    // fuer spaeteres PLIC-Einhaengen herausgefuehrt). Rein additiv.
    // DEPTH per Makro: Standard 64; NPU-Variante (-DNPU_DEPTH=32) halbiert die
    // amem/wmem/rmem-Scratchpads -> spart verteilte RAM16SDP4-Zellen, damit der
    // SoC+NPU platzierbar wird (SSRAM-Sites sind der Engpass, nicht LUT4).
`ifndef NPU_DEPTH
 `define NPU_DEPTH 64
`endif
    wire [31:0] npu_rdata; wire npu_irq;
    npu_soc #(.DEPTH(`NPU_DEPTH)) u_npu (
        .clk(clk), .resetn(resetn),
        .wen(is_npu && sc_access && is_write), .ren(is_npu && sc_access && !is_write),
        .addr(mem_addr), .wdata(mem_wdata), .rdata(npu_rdata), .irq(npu_irq));

    // Boot-BRAM
    (* syn_ramstyle = "block_ram" *)
    reg [31:0] bram [0:BRAM_WORDS-1];
    initial if (BRAM_INIT != "") $readmemh(BRAM_INIT, bram);
    wire [31:0] bram_widx = mem_addr >> 2;
    wire        ram_we = sc_access && is_write && is_ram;
    reg  [31:0] bram_do;
    always @(posedge clk) begin
        if (ram_we) begin
            if (mem_wstrb[0]) bram[bram_widx][7:0]   <= mem_wdata[7:0];
            if (mem_wstrb[1]) bram[bram_widx][15:8]  <= mem_wdata[15:8];
            if (mem_wstrb[2]) bram[bram_widx][23:16] <= mem_wdata[23:16];
            if (mem_wstrb[3]) bram[bram_widx][31:24] <= mem_wdata[31:24];
        end
        bram_do <= bram[bram_widx];
    end

    reg        sc_ready, sel_ram; reg [31:0] sc_rdata;
    wire do_pop = sc_access && !is_write && is_urx && rx_has;
    always @(posedge clk) begin
        sc_ready <= 1'b0; utx_start <= 1'b0;
        if (!resetn) begin rxw<=0; rxr<=0; rxcount<=0; cop_wait<=1'b0; con_cap<=1'b0; end
        else begin
            if (urx_ready && !rx_full) begin rxfifo[rxw] <= urx_byte; rxw <= rxw + 11'd1; end
            if (do_pop) rxr <= rxr + 11'd1;
            rxcount <= rxcount + ((urx_ready && !rx_full) ? 12'd1 : 12'd0) - (do_pop ? 12'd1 : 12'd0);
            if (sc_access && cop_sh_read && !cop_wait) begin
                cop_wait <= 1'b1;               // einen Takt warten (Block-RAM-Leselatenz)
            end else if (sc_access) begin
                cop_wait <= 1'b0;
                sc_ready <= 1'b1; sel_ram <= is_ram;
                if (is_write) begin
                    if (is_utx)  begin utx_byte <= mem_wdata[7:0]; utx_start <= 1'b1; end
                    if (is_ucap) con_cap <= mem_wdata[0];
                end else begin
                    if      (is_clint) sc_rdata <= clint_rdata;
                    else if (is_plic)  sc_rdata <= plic_rdata;
                    else if (is_sdcard)sc_rdata <= sdcard_rdata;
                    else if (is_console)sc_rdata <= console_rdata;
                    else if (is_eth)   sc_rdata <= eth_rdata;
                    else if (is_coproc)sc_rdata <= coproc_rdata;
                    else if (is_uart2) sc_rdata <= uart2_rdata;
                    else if (is_ws)    sc_rdata <= ws_rdata;
                    else if (is_ow)    sc_rdata <= ow_rdata;
                    else if (is_quad)  sc_rdata <= quad_rdata;
                    else if (is_ir)    sc_rdata <= ir_rdata;
                    else if (is_npu)   sc_rdata <= npu_rdata;
                    else if (is_sdto)  sc_rdata <= mem_addr[2] ? {sdto_we, 10'b0, sdto_addr}
                                                               : {16'b0, sdto_count};
                    else if (is_wedge) sc_rdata <= mem_addr[2] ? wedge_pc
                                                               : {wedge_state, wedge_max};
                    else if (is_ustat) sc_rdata <= {30'b0, rx_has, utx_busy};
                    else if (is_urx)   sc_rdata <= {24'b0, rxfifo[rxr]};
                    else if (is_ucap)  sc_rdata <= {31'b0, con_cap};
                    else               sc_rdata <= 32'd0;
                end
            end
        end
    end
    wire [31:0] sc_rdata_mux = sel_ram ? bram_do : sc_rdata;

    // ================= 32-Bit-SDRAM in eigener langsamer Taktdomaene =================
    // Der Cache laeuft in der schnellen CPU-Domaene (clk), sdram32 in der langsamen,
    // bewiesen-stabilen SDRAM-Domaene (clk_mem, 36 MHz). Dazwischen die CDC-Bruecke:
    //   cache(clk) <-> u_cdc <-> sdram32(clk_mem).
    // So klopft nur der langsame Teil ans SDRAM; der Kern darf hoeher takten, ohne das
    // SDRAM-Read-Capture-Fenster zu verkuerzen.
    wire          sd_req, sd_we; wire [3:0] sd_wmask;   // CPU-Domaene: Cache <-> CDC
    wire [AW-1:0] sd_waddr; wire [31:0] sd_wdata32;
    wire          sd_ready; wire [31:0] sd_rdata;
    wire          m_req, m_we; wire [3:0] m_wmask;      // MEM-Domaene: CDC <-> sdram32
    wire [AW-1:0] m_addr; wire [31:0] m_wdata;
    wire          m_ready; wire [31:0] m_rdata;

    cdc_sdram #(.AW(AW)) u_cdc (
        .clk(clk), .resetn(resetn),
        .c_req(sd_req), .c_we(sd_we), .c_wmask(sd_wmask), .c_addr(sd_waddr), .c_wdata(sd_wdata32),
        .c_ready(sd_ready), .c_rdata(sd_rdata),
        .mclk(clk_mem), .mresetn(resetn_mem),
        .m_req(m_req), .m_we(m_we), .m_wmask(m_wmask), .m_addr(m_addr), .m_wdata(m_wdata),
        .m_ready(m_ready), .m_rdata(m_rdata));

    sdram32 #(.ROWBITS(ROWBITS), .COLBITS(COLBITS), .BABITS(BABITS),
              .T_RCD(T_RCD), .T_RP(T_RP), .CL(CL), .T_RFC(T_RFC), .T_MRD(T_MRD),
              .INIT_WAIT(INIT_WAIT), .REF_INTERVAL(REF_INTERVAL)) u_sdram (
        .clk(clk_mem), .resetn(resetn_mem),
        .req(m_req), .we(m_we), .wmask(m_wmask), .addr(m_addr), .wdata(m_wdata),
        .ready(m_ready), .rdata(m_rdata),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n),
        .sd_we_n(sd_we_n), .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm), .sd_dq(sd_dq));

    // ===== L1-Cache statt direkter Einzelwort-SDRAM-FSM =====
    // Unified Direct-Mapped Cache (4 KB) fuer den SDRAM-Bereich: Treffer aus BRAM
    // statt vielzyklischem SDRAM-Zugriff -> mehr effektive Rechenleistung. Write-
    // through + Invalidate -> kohaerent (nur die CPU schreibt ins SDRAM). Der Cache
    // treibt denselben sdram32-Handshake (sd_req/sd_ready) wie die alte FSM und
    // liefert sdram_ready/sdram_rdata + die Timeout-Diagnose (sdto_*).
    wire [AW-1:0] word_addr = mem_addr[AW+1:2];
    wire          sdram_ready; wire [31:0] sdram_rdata;
    wire [15:0]   sdto_count;  wire [AW-1:0] sdto_addr; wire sdto_we;
    l1cache #(.AW(AW)) u_l1 (
        .clk(clk), .resetn(resetn),
        .req(mem_valid && is_sdram), .we(is_write), .wstrb(mem_wstrb),
        .word_addr(word_addr), .wdata(mem_wdata),
        .ready(sdram_ready), .rdata(sdram_rdata),
        .sd_req(sd_req), .sd_we(sd_we), .sd_wmask(sd_wmask),
        .sd_addr(sd_waddr), .sd_wdata(sd_wdata32),
        .sd_ready(sd_ready), .sd_rdata(sd_rdata),
        .sdto_count(sdto_count), .sdto_addr(sdto_addr), .sdto_we(sdto_we)
    );

    assign mem_ready = sc_ready | sdram_ready;
    assign mem_rdata = sdram_ready ? sdram_rdata : sc_rdata_mux;

    // ===== Wedge-Detektor =====
    // fetch_stb pulst je abgeschlossenem Befehls-Fetch. stall_cnt = Takte seit dem letzten
    // Fetch. Bei jedem NEUEN Maximum werden FSM-Zustand + PC gelatcht -> zeigt, in welchem
    // CPU-Zustand (S_FETCH=0..S_TR_AD=11) und bei welchem PC der Kern am LAENGSTEN festhing.
    // Das liest die Firmware ueber 0x02007000 ({wedge_state,wedge_max}) / 0x02007004 (wedge_pc)
    // -> echter Stall-Zustand statt des Handler-Zustands beim Lesen.
    wire fetch_stb = mem_valid && mem_instr && mem_ready;
    always @(posedge clk) begin
        if (!resetn) begin stall_cnt<=28'd0; wedge_max<=28'd0; wedge_state<=4'd0; wedge_pc<=32'd0; end
        else begin
            if (fetch_stb) stall_cnt <= 28'd0;
            else           stall_cnt <= stall_cnt + 28'd1;
            if (stall_cnt > wedge_max) begin
                wedge_max   <= stall_cnt;
                wedge_state <= cpu_dbg_state;
                wedge_pc    <= cpu_dbg_pc;
            end
        end
    end
endmodule
