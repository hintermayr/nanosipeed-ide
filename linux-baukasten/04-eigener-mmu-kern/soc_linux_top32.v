// soc_linux_top32.v – integrierter SoC-Top mit nativem 32-Bit-SDRAM (M9b.2).
// Wie soc_linux_top, aber der externe Speicher ist der 32-Bit-Controller
// (sdram32.v) für den echten GW2AR-Die. Ein 32-Bit-SoC-Zugriff = ein SDRAM-
// Zugriff: die 32↔16-Brücke und das Read-Modify-Write entfallen, byte-genaue
// Schreibzugriffe laufen direkt über DQM (wmask = mem_wstrb). Nur ein kleiner
// Request/Ready-Adapter mit `armed`-konformem Gap bleibt übrig.
//
// Speicherkarte identisch zu soc_linux_top (SDRAM ab 0x8000_0000).
// Verifiziert mit tb_soc_linux32.v / sim_m9b2.sh (gleiche Firmware test_m9soc.c).
`default_nettype none

module soc_linux_top32 #(
    parameter UART_DIV   = 234,
    parameter BRAM_WORDS = 32768,
    parameter ROWBITS = 4, parameter COLBITS = 4, parameter BABITS = 2,
    parameter T_RCD = 2, parameter T_RP = 2, parameter CL = 2,
    parameter T_RFC = 4, parameter T_MRD = 2, parameter INIT_WAIT = 8,
    parameter REF_INTERVAL = 128,
    parameter BRAM_INIT = "firmware.hex"
) (
    input  wire        clk,
    input  wire        resetn,
    output wire        uart_txd,
    input  wire        uart_rxd,
    output wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n,
    output wire [1:0]  sd_ba,
    output wire [12:0] sd_a,
    output wire [3:0]  sd_dqm,
    inout  wire [31:0] sd_dq,
    output wire        fetch_stb      // 1 je abgeschlossenem Befehls-Fetch (Diagnose-Heartbeat)
);
    localparam AW = BABITS + ROWBITS + COLBITS;

    wire        mem_valid, mem_instr;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    wire        mem_ready;
    wire [31:0] mem_rdata;
    assign fetch_stb = mem_valid && mem_instr && mem_ready;   // ein Befehl wurde geholt
    wire        irq_timer, irq_soft, irq_ext;

    rv32ima_mmu_core cpu (
        .clk(clk), .resetn(resetn),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
        .mem_ready(mem_ready), .mem_rdata(mem_rdata),
        .irq_timer(irq_timer), .irq_soft(irq_soft), .irq_ext(irq_ext));

    wire is_ram   = (mem_addr < (BRAM_WORDS*4));
    wire is_sdram = (mem_addr[31] == 1'b1);
    wire is_clint = (mem_addr[31:16] == 16'h0201);
    wire is_plic  = (mem_addr[31:24] == 8'h0C);
    wire is_utx   = (mem_addr == 32'h0200_0008);
    wire is_ustat = (mem_addr == 32'h0200_000C);
    wire is_urx   = (mem_addr == 32'h0200_0014);
    wire is_write = (mem_wstrb != 4'b0);
    wire sc_access = mem_valid && !mem_ready && !is_sdram;

    // UART
    reg        utx_start; reg [7:0] utx_byte; wire utx_busy;
    uart_tx #(.DIVISOR(UART_DIV)) u_tx (.clk(clk), .start(utx_start), .data(utx_byte), .tx(uart_txd), .busy(utx_busy));
    wire [7:0] urx_byte; wire urx_ready;
    uart_rx #(.DIVISOR(UART_DIV)) u_rx (.clk(clk), .rx(uart_rxd), .data(urx_byte), .ready(urx_ready));
    // 16-tiefer RX-FIFO: entkoppelt Empfang vom CPU-Lesen (Echo blockiert sonst RX)
    reg [7:0] rxfifo[0:15];
    reg [3:0] rxw=0, rxr=0; reg [4:0] rxcount=0;
    wire rx_has  = (rxcount != 5'd0);
    wire rx_full = (rxcount == 5'd16);

    // CLINT / PLIC
    wire        clint_wen = is_clint && sc_access && is_write;
    wire [31:0] clint_rdata;
    clint u_clint (.clk(clk), .resetn(resetn), .wen(clint_wen), .addr(mem_addr),
                   .wdata(mem_wdata), .rdata(clint_rdata), .mtip(irq_timer), .msip_o(irq_soft));
    wire        plic_wen = is_plic && sc_access && is_write;
    wire        plic_ren = is_plic && sc_access && !is_write;
    wire [31:0] plic_rdata;
    plic u_plic (.clk(clk), .resetn(resetn), .ren(plic_ren), .wen(plic_wen),
                 .addr(mem_addr), .wdata(mem_wdata), .rdata(plic_rdata),
                 .src({6'b0, rx_has}), .meip(irq_ext));

    // Boot-BRAM (eigener Block mit unbedingtem registriertem Leseport -> BSRAM)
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

    // Einzeltakt-Antworten (Nicht-BRAM-Slaves)
    reg        sc_ready, sel_ram; reg [31:0] sc_rdata;
    wire do_pop = sc_access && !is_write && is_urx && rx_has;   // CPU liest UART_RX
    always @(posedge clk) begin
        sc_ready <= 1'b0; utx_start <= 1'b0;
        if (!resetn) begin rxw<=0; rxr<=0; rxcount<=0; end
        else begin
            // FIFO befüllen (ankommendes Byte) und leeren (CPU-Lesen) – ggf. gleichzeitig
            if (urx_ready && !rx_full) begin rxfifo[rxw] <= urx_byte; rxw <= rxw + 4'd1; end
            if (do_pop) rxr <= rxr + 4'd1;
            rxcount <= rxcount + ((urx_ready && !rx_full) ? 5'd1 : 5'd0) - (do_pop ? 5'd1 : 5'd0);
            if (sc_access) begin
                sc_ready <= 1'b1; sel_ram <= is_ram;
                if (is_write) begin
                    if (is_utx) begin utx_byte <= mem_wdata[7:0]; utx_start <= 1'b1; end
                end else begin
                    if      (is_clint) sc_rdata <= clint_rdata;
                    else if (is_plic)  sc_rdata <= plic_rdata;
                    else if (is_ustat) sc_rdata <= {30'b0, rx_has, utx_busy};
                    else if (is_urx)   sc_rdata <= {24'b0, rxfifo[rxr]};   // Kopf des FIFO
                    else               sc_rdata <= 32'd0;
                end
            end
        end
    end
    wire [31:0] sc_rdata_mux = sel_ram ? bram_do : sc_rdata;

    // ================= 32-Bit-SDRAM =================
    reg           sd_req, sd_we; reg [3:0] sd_wmask;
    reg  [AW-1:0] sd_waddr; reg [31:0] sd_wdata32;
    wire          sd_ready; wire [31:0] sd_rdata;

    sdram32 #(.ROWBITS(ROWBITS), .COLBITS(COLBITS), .BABITS(BABITS),
              .T_RCD(T_RCD), .T_RP(T_RP), .CL(CL), .T_RFC(T_RFC), .T_MRD(T_MRD),
              .INIT_WAIT(INIT_WAIT), .REF_INTERVAL(REF_INTERVAL)) u_sdram (
        .clk(clk), .resetn(resetn),
        .req(sd_req), .we(sd_we), .wmask(sd_wmask), .addr(sd_waddr), .wdata(sd_wdata32),
        .ready(sd_ready), .rdata(sd_rdata),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n),
        .sd_we_n(sd_we_n), .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm), .sd_dq(sd_dq));

    // Request/Ready-Adapter (ein 32-Bit-Zugriff; Gap für `armed`, SB_LOW gegen Doppelstart)
    localparam A_IDLE=0, A_REQ=1, A_RESP=2, A_LOW=3;
    reg [1:0]  astate;
    reg        sdram_ready; reg [31:0] sdram_rdata;
    wire [AW-1:0] word_addr = mem_addr[AW+1:2];   // 32-Bit-Wortadresse im SDRAM

    always @(posedge clk) begin
        if (!resetn) begin astate<=A_IDLE; sd_req<=1'b0; sdram_ready<=1'b0; end
        else begin
            sdram_ready <= 1'b0;
            case (astate)
                A_IDLE: begin
                    sd_req <= 1'b0;
                    if (mem_valid && is_sdram) begin
                        sd_req   <= 1'b1; sd_we <= is_write;
                        sd_wmask <= is_write ? mem_wstrb : 4'hF;
                        sd_waddr <= word_addr; sd_wdata32 <= mem_wdata;
                        astate   <= A_REQ;
                    end
                end
                A_REQ: if (sd_ready) begin
                           sdram_rdata <= sd_rdata; sd_req <= 1'b0; astate <= A_RESP;
                       end
                A_RESP: begin sdram_ready <= 1'b1; astate <= A_LOW; end
                A_LOW:  if (!mem_valid) astate <= A_IDLE;
            endcase
        end
    end

    assign mem_ready = sc_ready | sdram_ready;
    assign mem_rdata = sdram_ready ? sdram_rdata : sc_rdata_mux;
endmodule
