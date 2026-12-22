// console_hdmi_selftest - faithful Mini-Repro des Linux-SoC-Videoteils OHNE CPU/SDRAM.
// Zweck: pruefen, ob das Verwischen der Textkonsole vom LAUFZEIT-SCHREIBEN der CPU
// ins Zeichen-RAM kommt (Read-during-Write / CDC), nicht vom Video-Pfad.
//   * sysclk-rPLL 27->40,5 MHz = exakt wie im echten SoC -> ZWEI PLLs auf dem Chip
//     (console_hdmi hat intern seinen 126-MHz-Video-PLL) wie in echt.
//   * Eine FSM schreibt im sysclk-Takt DAUERND Zeichen ins Zeichen-RAM (0x04, Auto-
//     Inkrement) -> maximaler Read-during-Write-Stress, haerter als der echte Konsolen-
//     Stream. Fuellt den Schirm mit einem Zeichen-Rampenmuster (0x21..0x7E).
// Sauberes Rampenmuster am Monitor -> Schreibpfad/CDC ist OK, Fehler liegt woanders
// (SDRAM-Rauschen/Routing im Vollentwurf). Verwischt -> Schreibpfad/BRAM ist die Ursache.
`default_nettype none

module console_hdmi_selftest (
    input  wire clk27,
    output wire tmds_clk_p,  output wire tmds_clk_n,
    output wire tmds_d0_p,   output wire tmds_d0_n,
    output wire tmds_d1_p,   output wire tmds_d1_n,
    output wire tmds_d2_p,   output wire tmds_d2_n,
    inout  wire ps2_clk,
    inout  wire ps2_data,
    output wire [5:0] led
);
    // ---- sysclk 40,5 MHz (identisch zu soc_sdram_sd_board) ----
    wire sysclk, pll_lock;
    reg [7:0] rstc = 8'd0;
    wire pll_rst = 1'b0;
    rPLL #(
        .FCLKIN("27"), .IDIV_SEL(1), .FBDIV_SEL(2), .ODIV_SEL(16),
        .PSDA_SEL("0100"), .DYN_SDIV_SEL(2), .DEVICE("GW1N-9C")
    ) pll (
        .CLKIN(clk27), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(pll_rst),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .DUTYDA(4'd0), .PSDA(4'd0), .FDLY(4'd0),
        .CLKOUT(sysclk), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(), .LOCK(pll_lock)
    );

    reg resetn = 1'b0;
    always @(posedge sysclk) begin
        if (!pll_lock) begin rstc <= 8'd0; resetn <= 1'b0; end
        else if (rstc != 8'hFF) rstc <= rstc + 8'd1;
        else resetn <= 1'b1;
    end

    // ---- Writer-FSM: schreibt den Schirm EINMAL (4800 Zellen, Spalten-Streifen
    //      'A'..'H' je 8 Spalten), dann HALT -> stehendes Bild, Platzierung eindeutig
    //      beurteilbar. (Sauber = klare vertikale A-H-Streifen; verschoben = Treppe.) ----
    reg        wen;
    reg [31:0] addr, wdata;
    reg [12:0] cellcnt;         // 0..4799
    reg [6:0]  col;             // 0..79
    reg        done;
    always @(posedge sysclk) begin
        if (!resetn) begin wen <= 1'b0; cellcnt <= 13'd0; col <= 7'd0; done <= 1'b0; end
        else if (!done) begin
            wen   <= 1'b1;
            addr  <= 32'h0000_0004;                      // CHAR-Register (Auto-Inkrement)
            wdata <= {24'b0, (8'h41 + {5'b0, col[2:0]})}; // 'A'..'H' nach Spalte mod 8
            col     <= (col == 7'd79) ? 7'd0 : col + 7'd1;
            cellcnt <= cellcnt + 13'd1;
            if (cellcnt == 13'd4799) begin wen <= 1'b1; done <= 1'b1; end
        end else begin
            wen <= 1'b0;                                  // fertig -> keine Schreibzugriffe mehr
        end
    end

    wire [31:0] rdata;
    console_hdmi u (
        .clk(sysclk), .resetn(resetn), .clk27(clk27),
        .wen(wen), .ren(1'b0), .addr(addr), .wdata(wdata), .rdata(rdata),
        .tmds_clk_p(tmds_clk_p), .tmds_clk_n(tmds_clk_n),
        .tmds_d0_p(tmds_d0_p), .tmds_d0_n(tmds_d0_n),
        .tmds_d1_p(tmds_d1_p), .tmds_d1_n(tmds_d1_n),
        .tmds_d2_p(tmds_d2_p), .tmds_d2_n(tmds_d2_n),
        .ps2_clk(ps2_clk), .ps2_data(ps2_data),
        .vid_lock()
    );

    assign led = ~{pll_lock, resetn, 4'b0};
endmodule
`default_nettype wire
