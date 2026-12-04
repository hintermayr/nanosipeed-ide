// soc_sdram_board.v – Board-Top mit eigenem Kern + eigenem 32-Bit-SDRAM-Controller
// am eingebetteten GW2AR-Die (Milestone M9b.3). Bringt den selbstgebauten RISC-V
// mitsamt 8-MB-Hauptspeicher auf den Tang Nano 20K.
//
//   rPLL              : 27 MHz -> 60 MHz Systemtakt (CLKOUT) und einen 180°-
//                       phasenverschobenen SDRAM-Takt (CLKOUTP) für sauberes
//                       Abtasten der Lesedaten.
//   soc_linux_top32   : CPU (rv32ima_mmu_core) + BRAM + UART + CLINT + PLIC +
//                       sdram32 (nativer 32-Bit-Controller).
//   O_sdram_* / IO_sdram_dq : „magische" Portnamen des eingebetteten 64-Mbit-
//                       x32-Die (512K×32×4 Bänke; 11-Bit-Adresse, 2-Bit-Bank,
//                       4-Bit-DQM). Diese Ports braucht die Toolchain NICHT in
//                       der CST – sie werden intern ans Die gebunden.
//
// HINWEIS: Die SDRAM-Funktion ist nur AM BOARD validierbar (kein Die-Modell in
// der Sim). Logik, rPLL und Pin-Anbindung werden hier über den vollen Flow
// (synth_gowin -> nextpnr -> gowin_pack) gebaut; CAS-Latenz (CL) und die
// O_sdram_clk-Phase sind ggf. auf der Hardware zu justieren.
`default_nettype none

module soc_sdram_board #(
    parameter BRAM_WORDS = 4096,         // 16 KiB Boot-BRAM
    parameter UART_DIV    = 234          // 27 MHz / 115200
) (
    input  wire        clk27,
    output wire        uart_tx_pin,
    input  wire        uart_rx_pin,
    output wire [5:0]  led,
    // Eingebettetes SDRAM (magische Ports, keine CST)
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_wen_n,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    output wire [3:0]  O_sdram_dqm,
    inout  wire [31:0] IO_sdram_dq
);
    // ---- rPLL: 27 MHz -> 27 MHz (CLKOUT, Logik) + 180°-Phase (CLKOUTP, SDRAM) ----
    // Bewusst 27 MHz: der mehrzyklige Kern erreicht ~38,6 MHz fmax, 27 MHz ist
    // sicher erfüllt. Der phasenverschobene CLKOUTP taktet den SDRAM-Die, damit
    // die Lesedaten in der Mitte des gültigen Fensters abgetastet werden.
    // (Höherer Takt später möglich, wenn der kritische Pfad des Kerns gepipelined
    // ist; die rPLL-Teiler dann anpassen.)
    wire sysclk, sdramclk, pll_lock;
    rPLL #(
        .FCLKIN("27"),
        .IDIV_SEL(0),       // /1
        .FBDIV_SEL(0),      // x1  -> CLKOUT = 27 MHz
        .ODIV_SEL(32),      // VCO = 27*32 = 864 MHz (gültig: 500-1250 MHz)
        .PSDA_SEL("1000"),  // CLKOUTP um 180° verschoben (SDRAM-Abtasttakt)
        .DYN_SDIV_SEL(2),
        .DEVICE("GW1N-9C")
    ) pll (
        .CLKIN(clk27), .CLKFB(1'b0),
        .RESET(1'b0), .RESET_P(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .DUTYDA(4'd0), .PSDA(4'd0), .FDLY(4'd0),
        .CLKOUT(sysclk), .CLKOUTP(sdramclk),
        .CLKOUTD(), .CLKOUTD3(), .LOCK(pll_lock));

    assign O_sdram_clk = sdramclk;

    // ---- Power-On-Reset (erst wenn die PLL eingerastet ist) ----
    reg [7:0] por = 8'd0;
    reg       resetn = 1'b0;
    always @(posedge sysclk) begin
        if (!pll_lock) begin por <= 8'd0; resetn <= 1'b0; end
        else if (por != 8'hFF) begin por <= por + 8'd1; resetn <= 1'b0; end
        else resetn <= 1'b1;
    end

    // ---- eigener SDRAM-Controller braucht sd_a[12:0]; Die hat 11 Adressbits ----
    wire [12:0] sd_a_full;
    assign O_sdram_addr = sd_a_full[10:0];

    // ---- SoC mit nativem 32-Bit-SDRAM (echte Geometrie/Timings für 60 MHz) ----
    wire fetch_stb;
    soc_linux_top32 #(
        .UART_DIV(UART_DIV), .BRAM_WORDS(BRAM_WORDS),
        .ROWBITS(11), .COLBITS(8), .BABITS(2),   // 512K×32×4 Bänke = 64 Mbit
        .T_RCD(2), .T_RP(2), .CL(2), .T_RFC(4), .T_MRD(2),
        .INIT_WAIT(2800),                        // ~100 µs Power-up bei 27 MHz
        .REF_INTERVAL(200),                      // ~7,4 µs Auto-Refresh-Abstand
        .SD_TIMEOUT(1023)                        // ~38 µs: bricht einen festhaengenden
                                                 // SDRAM-Zugriff auf (Wedge-Schutz; ein
                                                 // normaler Zugriff dauert <50 Takte)
    ) soc (
        .clk(sysclk), .resetn(resetn),
        .uart_txd(uart_tx_pin), .uart_rxd(uart_rx_pin),
        .sd_cke(O_sdram_cke), .sd_cs_n(O_sdram_cs_n), .sd_ras_n(O_sdram_ras_n),
        .sd_cas_n(O_sdram_cas_n), .sd_we_n(O_sdram_wen_n),
        .sd_ba(O_sdram_ba), .sd_a(sd_a_full), .sd_dqm(O_sdram_dqm), .sd_dq(IO_sdram_dq),
        .fetch_stb(fetch_stb));

    // ---- Diagnose-Heartbeats (klaeren: Takt tot vs. CPU verklemmt) ----
    // Alle FREILAUFEND (kein resetn), damit sie auch bei gehaltenem Reset blinken:
    //   LED5 ~1,6 Hz auf clk27   -> roher 27-MHz-Eingangstakt lebt?
    //   LED4 ~1,6 Hz auf sysclk  -> PLL-/Systemtakt (CPU-Takt) lebt?
    //   LED3 auf CPU-Fetch-Rate  -> holt die CPU noch Befehle? (friert bei Wedge ein)
    //   LED0 = PLL-Lock.
    // Deutung am Board nach dem stummen Kernel:
    //   LED5+LED4+LED3 blinken -> CPU verklemmt, Takte leben (Wedge im Kern).
    //   LED5 blinkt, LED4 tot  -> PLL/sysclk gestorben (clk27 lebt).
    //   alle tot               -> clk27 weg.
    reg [24:0] hb_c27 = 25'd0;  always @(posedge clk27)  hb_c27 <= hb_c27 + 25'd1;
    reg [24:0] hb_sys = 25'd0;  always @(posedge sysclk) hb_sys <= hb_sys + 25'd1;
    reg [23:0] hb_ft  = 24'd0;  always @(posedge sysclk) if (fetch_stb) hb_ft <= hb_ft + 24'd1;

    assign led = ~{ hb_c27[24], hb_sys[24], hb_ft[23], 2'b00, pll_lock };  // aktiv-low
endmodule
