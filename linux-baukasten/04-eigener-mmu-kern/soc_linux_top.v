// soc_linux_top.v – integrierter, synthetisierbarer SoC-Top (Milestone M9, Teil 1)
// für den eigenen Linux-fähigen RISC-V-Kern. Führt alle verifizierten Bausteine
// zusammen:
//
//   rv32ima_mmu_core  – CPU (RV32IMA + Zicsr + M/S/U + Sv32-MMU)      [M1-M5]
//   clint             – Maschinen-Timer + Software-IRQ               [M6]
//   plic              – externer Interrupt-Controller                [M6]
//   sdram + Brücke    – 8-MB-Hauptspeicher, 32<->16-Bit-Brücke (RMW) [M7]
//   uart_tx / uart_rx – serielle Konsole
//   Boot-BRAM         – On-Chip-RAM für Bootloader/Mini-SBI          [M8]
//
// Dies ist die Hardware-Hülle, in die später OpenSBI + Linux geladen werden (M9).
// Rein strukturell/synthetisierbar; in der Simulation gegen sdram_model.v geprüft
// (tb_soc_linux.v / sim_m9.sh). Für den echten Tang Nano 20K sind nur noch die
// SDRAM-Geometrie/Timing-Parameter ans GW2AR-Die anzupassen.
//
// Speicherkarte (Byte-Adressen):
//   0x0000_0000 .. BRAM-Ende : Boot-BRAM (Code/Daten/Stack des Bootloaders)
//   0x0200_0008              : UART_TX   (Schreiben = ein Byte senden)
//   0x0200_000C              : UART_STAT (Lesen: Bit0=tx_busy, Bit1=rx_valid)
//   0x0200_0014              : UART_RX   (Lesen = empfangenes Byte, löscht rx_valid)
//   0x0201_0000 .. 0x0201_FFFF : CLINT   (msip / mtimecmp / mtime)
//   0x0C00_0000 .. 0x0CFF_FFFF : PLIC    (Priorität/Enable/Threshold/Claim)
//   0x8000_0000 ..           : SDRAM    (Hauptspeicher, über 32<->16-Brücke)
`default_nettype none

module soc_linux_top #(
    parameter UART_DIV   = 234,     // 27 MHz / 115200 (Sim: klein setzen)
    parameter BRAM_WORDS = 32768,   // 128 KiB Boot-BRAM (32-Bit-Worte)
    // SDRAM-Geometrie/Timing (Sim: klein; echtes GW2AR-Die: anpassen)
    parameter ROWBITS = 4, parameter COLBITS = 4, parameter BABITS = 2,
    parameter T_RCD = 2, parameter T_RP = 2, parameter CL = 2,
    parameter T_RFC = 4, parameter T_MRD = 2, parameter INIT_WAIT = 8,
    parameter REF_INTERVAL = 128,
    parameter BRAM_INIT = "firmware.hex"
) (
    input  wire        clk,
    input  wire        resetn,
    // Konsole
    output wire        uart_txd,
    input  wire        uart_rxd,
    // SDRAM-Pins (an die GW2AR-SDRAM-Instanz / das Modell)
    output wire        sd_cke,
    output wire        sd_cs_n,
    output wire        sd_ras_n,
    output wire        sd_cas_n,
    output wire        sd_we_n,
    output wire [1:0]  sd_ba,
    output wire [12:0] sd_a,
    output wire [1:0]  sd_dqm,
    inout  wire [15:0] sd_dq
);
    localparam AW = BABITS + ROWBITS + COLBITS;   // 16-Bit-Wortadressbreite des SDRAM

    // ---------------- CPU-Bus ----------------
    wire        mem_valid, mem_instr;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    wire        mem_ready;
    wire [31:0] mem_rdata;
    wire        irq_timer, irq_soft, irq_ext;

    rv32ima_mmu_core cpu (
        .clk(clk), .resetn(resetn),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
        .mem_ready(mem_ready), .mem_rdata(mem_rdata),
        .irq_timer(irq_timer), .irq_soft(irq_soft), .irq_ext(irq_ext));

    // ---------------- Adressdekodierung ----------------
    wire is_ram   = (mem_addr < (BRAM_WORDS*4));
    wire is_sdram = (mem_addr[31] == 1'b1);                 // 0x8000_0000 ..
    wire is_clint = (mem_addr[31:16] == 16'h0201);
    wire is_plic  = (mem_addr[31:24] == 8'h0C);
    wire is_utx   = (mem_addr == 32'h0200_0008);
    wire is_ustat = (mem_addr == 32'h0200_000C);
    wire is_urx   = (mem_addr == 32'h0200_0014);

    wire        is_write = (mem_wstrb != 4'b0);
    // Einzeltakt-Slaves (alles außer SDRAM): Strobe, solange noch nicht quittiert.
    wire        sc_access = mem_valid && !mem_ready && !is_sdram;

    // ---------------- UART ----------------
    reg         utx_start;
    reg  [7:0]  utx_byte;
    wire        utx_busy;
    uart_tx #(.DIVISOR(UART_DIV)) u_tx (
        .clk(clk), .start(utx_start), .data(utx_byte), .tx(uart_txd), .busy(utx_busy));

    wire [7:0]  urx_byte;
    wire        urx_ready;
    uart_rx #(.DIVISOR(UART_DIV)) u_rx (
        .clk(clk), .rx(uart_rxd), .data(urx_byte), .ready(urx_ready));

    reg  [7:0]  rx_data;
    reg         rx_valid;

    // ---------------- CLINT ----------------
    wire        clint_wen = is_clint && sc_access && is_write;
    wire [31:0] clint_rdata;
    clint u_clint (.clk(clk), .resetn(resetn), .wen(clint_wen), .addr(mem_addr),
                   .wdata(mem_wdata), .rdata(clint_rdata),
                   .mtip(irq_timer), .msip_o(irq_soft));

    // ---------------- PLIC ----------------
    wire        plic_wen = is_plic && sc_access && is_write;
    wire        plic_ren = is_plic && sc_access && !is_write;
    wire [31:0] plic_rdata;
    // Externe Quelle 1 = UART-RX-„Byte verfügbar" (Pegel); 2..7 frei.
    plic u_plic (.clk(clk), .resetn(resetn), .ren(plic_ren), .wen(plic_wen),
                 .addr(mem_addr), .wdata(mem_wdata), .rdata(plic_rdata),
                 .src({6'b0, rx_valid}), .meip(irq_ext));

    // ---------------- Boot-BRAM + Einzeltakt-Antworten ----------------
    reg [31:0] bram [0:BRAM_WORDS-1];
    initial if (BRAM_INIT != "") $readmemh(BRAM_INIT, bram);
    wire [31:0] bram_widx = mem_addr >> 2;

    reg         sc_ready;
    reg  [31:0] sc_rdata;

    always @(posedge clk) begin
        sc_ready  <= 1'b0;
        utx_start <= 1'b0;
        // UART-RX: eintreffendes Byte puffern
        if (urx_ready) begin rx_data <= urx_byte; rx_valid <= 1'b1; end

        if (!resetn) begin
            rx_valid <= 1'b0;
        end else if (sc_access) begin
            sc_ready <= 1'b1;
            if (is_write) begin
                if (is_ram) begin
                    if (mem_wstrb[0]) bram[bram_widx][7:0]   <= mem_wdata[7:0];
                    if (mem_wstrb[1]) bram[bram_widx][15:8]  <= mem_wdata[15:8];
                    if (mem_wstrb[2]) bram[bram_widx][23:16] <= mem_wdata[23:16];
                    if (mem_wstrb[3]) bram[bram_widx][31:24] <= mem_wdata[31:24];
                end else if (is_utx) begin
                    utx_byte  <= mem_wdata[7:0];
                    utx_start <= 1'b1;
                end
                // CLINT/PLIC-Schreiben laufen über clint_wen/plic_wen.
            end else begin // Lesen
                if      (is_ram)   sc_rdata <= bram[bram_widx];
                else if (is_clint) sc_rdata <= clint_rdata;
                else if (is_plic)  sc_rdata <= plic_rdata;
                else if (is_ustat) sc_rdata <= {30'b0, rx_valid, utx_busy};
                else if (is_urx)   begin sc_rdata <= {24'b0, rx_data}; rx_valid <= 1'b0; end
                else               sc_rdata <= 32'd0;
            end
        end
    end

    // ================= SDRAM-Controller =================
    reg               sd_req, sd_we;
    reg  [AW-1:0]     sd_waddr;
    reg  [15:0]       sd_wdata;
    wire              sd_ready;
    wire [15:0]       sd_rdata;

    sdram #(.ROWBITS(ROWBITS), .COLBITS(COLBITS), .BABITS(BABITS),
            .T_RCD(T_RCD), .T_RP(T_RP), .CL(CL), .T_RFC(T_RFC), .T_MRD(T_MRD),
            .INIT_WAIT(INIT_WAIT), .REF_INTERVAL(REF_INTERVAL)) u_sdram (
        .clk(clk), .resetn(resetn),
        .req(sd_req), .we(sd_we), .addr(sd_waddr), .wdata(sd_wdata),
        .ready(sd_ready), .rdata(sd_rdata),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n),
        .sd_we_n(sd_we_n), .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm), .sd_dq(sd_dq));

    // ---- 32<->16-Brücke (zwei 16-Bit-Transfers je 32-Bit-Wort) ----
    // Byte-genaue Schreibzugriffe: Vollwort (wstrb==F) -> zwei Schreibtransfers;
    // sonst Read-Modify-Write (zwei Lese- + zwei Schreibtransfers). Der SDRAM-
    // Controller schreibt immer volle 16-Bit-Worte, darum die Zusammenführung hier.
    localparam SB_IDLE=0, SB_RD0=1, SB_RD0G=2, SB_RD1=3, SB_RD1G=4,
               SB_WR0=5, SB_WR0G=6, SB_WR1=7, SB_WR1G=8, SB_RESP=9, SB_LOW=10;
    reg [3:0]  bstate;
    reg        acc_wr, acc_full;
    reg [31:0] acc_addr, acc_wdata;
    reg [3:0]  acc_wstrb;
    reg [15:0] cap_lo, cap_hi;        // gelesene Hälften
    reg [15:0] wr_lo, wr_hi;          // zu schreibende Hälften
    reg        sdram_ready;
    reg [31:0] sdram_rdata;

    // 16-Bit-Wortadresse der unteren/oberen Hälfte eines 32-Bit-Wortes
    wire [AW-1:0] half0 = { acc_addr[AW:2], 1'b0 };
    wire [AW-1:0] half1 = { acc_addr[AW:2], 1'b1 };

    // zusammengeführtes 32-Bit-Wort für (partielles) Schreiben
    reg [31:0] merged;
    always @* begin
        merged = {cap_hi, cap_lo};
        if (acc_wstrb[0]) merged[7:0]   = acc_wdata[7:0];
        if (acc_wstrb[1]) merged[15:8]  = acc_wdata[15:8];
        if (acc_wstrb[2]) merged[23:16] = acc_wdata[23:16];
        if (acc_wstrb[3]) merged[31:24] = acc_wdata[31:24];
    end

    always @(posedge clk) begin
        if (!resetn) begin
            bstate <= SB_IDLE; sd_req <= 1'b0; sdram_ready <= 1'b0;
        end else begin
            sdram_ready <= 1'b0;
            case (bstate)
                SB_IDLE: begin
                    sd_req <= 1'b0;
                    if (mem_valid && is_sdram) begin
                        acc_addr  <= mem_addr;  acc_wdata <= mem_wdata;
                        acc_wstrb <= mem_wstrb; acc_wr <= is_write;
                        acc_full  <= (mem_wstrb == 4'hF);
                        if (is_write && (mem_wstrb == 4'hF)) begin
                            wr_lo <= mem_wdata[15:0]; wr_hi <= mem_wdata[31:16];
                            bstate <= SB_WR0;        // Vollwort: direkt schreiben
                        end else begin
                            bstate <= SB_RD0;        // Lesen oder RMW: erst lesen
                        end
                    end
                end
                // ---- zwei Lesetransfers ----
                SB_RD0: begin sd_req<=1'b1; sd_we<=1'b0; sd_waddr<=half0;
                              if (sd_ready) begin cap_lo<=sd_rdata; sd_req<=1'b0; bstate<=SB_RD0G; end end
                SB_RD0G:begin sd_req<=1'b0; bstate<=SB_RD1; end
                SB_RD1: begin sd_req<=1'b1; sd_we<=1'b0; sd_waddr<=half1;
                              if (sd_ready) begin cap_hi<=sd_rdata; sd_req<=1'b0; bstate<=SB_RD1G; end end
                SB_RD1G:begin sd_req<=1'b0;
                              if (acc_wr) begin wr_lo<=merged[15:0]; wr_hi<=merged[31:16]; bstate<=SB_WR0; end
                              else        bstate<=SB_RESP; end
                // ---- zwei Schreibtransfers ----
                SB_WR0: begin sd_req<=1'b1; sd_we<=1'b1; sd_waddr<=half0; sd_wdata<=wr_lo;
                              if (sd_ready) begin sd_req<=1'b0; bstate<=SB_WR0G; end end
                SB_WR0G:begin sd_req<=1'b0; bstate<=SB_WR1; end
                SB_WR1: begin sd_req<=1'b1; sd_we<=1'b1; sd_waddr<=half1; sd_wdata<=wr_hi;
                              if (sd_ready) begin sd_req<=1'b0; bstate<=SB_WR1G; end end
                SB_WR1G:begin sd_req<=1'b0; bstate<=SB_RESP; end
                // ---- Quittung an die CPU ----
                SB_RESP:begin sdram_ready<=1'b1; sdram_rdata<={cap_hi, cap_lo}; bstate<=SB_LOW; end
                SB_LOW: if (!mem_valid) bstate<=SB_IDLE;   // warten bis CPU valid zurücknimmt
                default: bstate<=SB_IDLE;
            endcase
        end
    end

    // ---------------- Bus-Rückführung zur CPU ----------------
    assign mem_ready = sc_ready | sdram_ready;
    assign mem_rdata = sdram_ready ? sdram_rdata : sc_rdata;
endmodule
