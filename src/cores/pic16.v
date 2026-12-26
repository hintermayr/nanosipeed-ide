// PIC16 – 16-Bit-Mikrocontroller im PIC-Stil mit Peripherie (NanoSipeed IDE)
// 16-bit W/ALU/Register, Harvard (256x32 ROM + 16 Register), 8-stufiger Stack.
// Peripherie (memory-mapped, Dateiadresse):
//   0x10 GPIO_OUT (6 LEDs)   0x11 GPIO_IN (2 Taster)   0x12 TMR (16-bit Timer)
//   Seriell senden:   0x13 UART_TX  0x14 UART_ST(busy)
//   Seriell empfangen:0x15 UART_RX   0x16 UART_RST (bit0=neu; schreiben löscht)
//   SPI-Master:       0x28 SPI_DATA(schreiben=senden, lesen=empfangen)
//                     0x29 SPI_ST(bit0=busy)  0x2A SPI_CS (bit0 -> CS-Pin)
//   I2C-Master:       0x30 I2C_ADDR(7-bit)  0x31 I2C_DATA  0x32 I2C_CMD
//                     (bit0=schreiben, bit1=lesen)  0x33 I2C_ST(bit0=busy,bit1=ackerr)
//   PWM:              0x34 PWM_DUTY (0..255)
//   SD-Karte (SPI):   0x36 SD_CTRL (schreiben bit0=init,bit1=lesen,bit2=schreiben;
//                     lesen bit0=busy,bit1=ready,bit2=error) 0x37/0x38 SD_BLKL/H
//                     (Blocknummer) 0x39 SD_DATA (Pufferbyte, Zeiger auto-inkrement)
//                     0x3A SD_IDX (Pufferzeiger setzen, 0=Anfang)
//   Interrupt:        0x17 INTCON (bit0=GIE, bit1=T0IE, bit7=T0IF)
//                     0x35 IRQ_PER (Timer-Interrupt alle IRQ_PER*256 Takte; 0=aus)
//                     Interrupt springt nach ISR_VECTOR (Adresse 1), RETI kehrt zurück.
//   UART-Bootloader:  Taster0 hält die CPU an und wartet auf 0xA5,0x5A gefolgt von
//                     256 Programmwörtern (je 4 Byte, MSB zuerst) über uartrx (Pin 70).
//                     Danach läuft das neue Programm – ohne Neusynthese/Flashen.
//   CAN senden: 0x18 CAN_ID  0x19 CAN_DLC  0x1A..0x1D CAN_D0..D3 (je 2 Bytes)  0x1E CAN_CTRL
//   CAN empfangen: 0x20 CAN_RSTAT (bit0=neu, bit1=CRCok; schreiben löscht)
//                  0x21 CAN_RID  0x22 CAN_RDLC  0x23..0x26 CAN_RD0..RD3
// Benötigt program.hex, can_tx.v, can_rx.v, uart_rx.v, spi_master.v, i2c_master.v, pwm.v.
`default_nettype none

module pic16_top #(parameter DIVISOR = 234) (   // 27 MHz / 234 ≈ 115200 Baud (UART)
    input  wire       clk27,
    output wire [5:0] led,
    input  wire [1:0] btn,
    output wire       uart,       // serielle Sendeleitung (TX)
    input  wire       uartrx,     // serielle Empfangsleitung (RX)
    output wire       can,
    input  wire       canrx,
    output wire       sck,        // SPI-Takt
    output wire       mosi,       // SPI Master->Slave
    input  wire       miso,       // SPI Slave->Master
    output wire       spics,      // SPI Chip-Select (CPU-gesteuert)
    output wire       i2c_scl,    // I2C-Takt
    inout  wire       i2c_sda,    // I2C-Daten (Open-Drain)
    output wire       pwm_out,    // PWM-Ausgang
    output wire       sd_sck,     // SD-Karte (SPI): Takt
    output wire       sd_mosi,    // SD MOSI (CMD)
    input  wire       sd_miso,    // SD MISO (DAT0)
    output wire       sd_cs       // SD Chip-Select (DAT3)
);
    localparam [7:0]
        NOP=8'h00, MOVLW=8'h01, MOVWF=8'h02, MOVF=8'h03, ADDLW=8'h04,
        ADDWF=8'h05, SUBLW=8'h06, SUBWF=8'h07, ANDLW=8'h08, IORLW=8'h09,
        XORLW=8'h0A, INCF=8'h0B, DECF=8'h0C, GOTO=8'h0D, BZ=8'h0E,
        BNZ=8'h0F, BC=8'h10, BNC=8'h11, CALL=8'h12, RET=8'h13,
        CLRW=8'h14, CLRF=8'h15, HALT=8'h16,
        BSF=8'h17, BCF=8'h18, BTFSS=8'h19, BTFSC=8'h1A, RLF=8'h1B, RRF=8'h1C,
        RETI=8'h1D;
    localparam [7:0] ISR_VECTOR = 8'd1;   // ISR liegt auf Adresse 1

    // ---- Debug-Protokoll (2-Byte-Rahmen 0xB7,<cmd> über uartrx) ----
    localparam [7:0] ATTN  = 8'hB7;
    localparam [7:0] C_HALT=8'h01, C_RUN=8'h02, C_STEP=8'h03,
                     C_DUMP=8'h04, C_LOAD=8'h05, C_RESET=8'h06,
                     C_BPCLR=8'h07, C_BPSET=8'h08;   // Breakpoints löschen / setzen (+Adr-Byte)
    localparam BPN = 8;          // Anzahl Hardware-Breakpoints

    localparam [7:0] GPIO_OUT=8'h10, GPIO_IN=8'h11, TMR=8'h12, UART_TX=8'h13,
        UART_ST=8'h14, UART_RX=8'h15, UART_RST=8'h16, INTCON=8'h17,
        SPI_DATA=8'h28, SPI_ST=8'h29, SPI_CS=8'h2A,
        I2C_ADDR=8'h30, I2C_DATA=8'h31, I2C_CMD=8'h32, I2C_ST=8'h33, PWM_DUTY=8'h34,
        IRQ_PER=8'h35, SD_CTRL=8'h36, SD_BLKL=8'h37, SD_BLKH=8'h38, SD_DATA=8'h39, SD_IDX=8'h3A,
        CAN_ID=8'h18, CAN_DLC=8'h19, CAN_D0=8'h1A, CAN_D1=8'h1B,
        CAN_D2=8'h1C, CAN_D3=8'h1D, CAN_CTRL=8'h1E,
        CAN_RSTAT=8'h20, CAN_RID=8'h21, CAN_RDLC=8'h22, CAN_RD0=8'h23,
        CAN_RD1=8'h24, CAN_RD2=8'h25, CAN_RD3=8'h26;

    // Programmspeicher: RAM, per $readmemh vorbelegt (Standardprogramm) und zur
    // Laufzeit über den UART-Bootloader überschreibbar.
    reg [31:0] pmem [0:255];
    reg [15:0] dmem [0:15];
    reg [15:0] stackmem [0:7];
    integer k;
    initial begin
        $readmemh("program.hex", pmem);
        for (k = 0; k < 16; k = k + 1) dmem[k] = 16'h0;
        for (k = 0; k < 8;  k = k + 1) stackmem[k] = 16'h0;
    end

    reg [7:0]  pc = 0;
    reg [31:0] ir = 0;
    reg        state = 1'b0;
    reg [15:0] W = 0;
    reg        Zf = 0, Cf = 0;
    reg [5:0]  leds_r = 0;
    reg [2:0]  sp = 0;
    reg [23:0] tmr_cnt = 0;

    // Peripherie-Register
    reg [7:0]  uart_byte;  reg uart_start;
    reg [10:0] can_id;     reg [3:0] can_dlc;  reg [63:0] can_data;  reg can_start;
    // CAN-Empfang
    reg        rx_newframe = 1'b0, rx_crcok = 1'b0;
    wire [10:0] rx_id;   wire [3:0] rx_dlc;  wire [63:0] rx_data;
    wire        rx_valid, rx_crcok_w, rx_busy;
    // UART-Empfang
    reg  [7:0] uart_rbyte = 0;  reg uart_rnew = 1'b0;
    wire [7:0] uart_rx_w;       wire uart_ready_w;
    // SPI-Master
    reg  [7:0] spi_byte;   reg spi_start;   reg spics_r = 1'b1;
    wire [7:0] spi_rx_w;   wire spi_busy;
    // I2C-Master
    reg  [6:0] i2c_addr_r;  reg [7:0] i2c_wbyte;  reg i2c_start_wr, i2c_start_rd;
    wire [7:0] i2c_rbyte;   wire i2c_busy, i2c_ackerr;
    // PWM
    reg  [7:0] pwm_duty = 0;
    // SD-Karte
    reg         sd_init = 0, sd_read = 0, sd_write = 0;
    reg  [31:0] sd_blk = 0;
    reg  [8:0]  sd_ptr = 0, sd_waddr = 0;
    reg  [7:0]  sd_wdata = 0;
    reg         sd_we = 0;
    wire [7:0]  sd_rdata;
    wire        sd_busy, sd_ready, sd_error;
    // Interrupt
    reg        gie = 1'b0, t0ie = 1'b0, t0if = 1'b0;
    reg [15:0] irq_per = 16'd0;
    reg [23:0] irqc = 24'd0;
    wire       irq_tick = (irq_per != 16'd0) && (irqc[23:8] == irq_per);

    // --- UART-Bootloader ---
    // BRUN: CPU läuft. Taster0 -> BWAIT: CPU im Reset, auf Sync (0xA5,0x5A) warten.
    // BRECV: 256 Programmwörter (je 4 Byte, MSB zuerst) in pmem schreiben, dann BRUN.
    localparam BRUN=2'd0, BWAIT=2'd1, BRECV=2'd2;
    localparam [27:0] BABORT_LIMIT = 28'd135000000;   // ~5 s @27 MHz
    reg  [1:0]  bstate = BRUN;
    reg  [31:0] bword = 0;
    reg  [1:0]  bbyte = 0;
    reg  [8:0]  bwidx = 0;
    reg         bsync = 0, btn0_prev = 0;
    reg  [27:0] babort = 0;
    reg         dbg_load = 1'b0;    // Puls aus Hauptblock -> Bootloader scharfschalten
    wire        cpu_rst = (bstate != BRUN);

    // ---- Debug-Monitor-Zustand ----
    reg        halted = 1'b0;       // 0 nach Flash: Programm läuft; LOAD/RESET -> anhalten
    reg        step_pulse = 1'b0;
    reg        dbg_esc = 1'b0;
    reg        reset_req = 1'b0;
    reg        dump_req = 1'b0;
    reg  [5:0] didx = 0;
    localparam [5:0] DUMP_LAST = 6'd36;
    localparam T_IDLE=2'd0, T_START=2'd1, T_BUSY=2'd2, T_DRAIN=2'd3;
    reg  [1:0] txst = T_IDLE;

    // ---- Hardware-Breakpoints ----
    reg  [7:0] bp_addr [0:BPN-1];       // Breakpoint-Adressen
    reg [BPN-1:0] bp_en = 0;            // gültig-Bits
    reg  [2:0] bp_wr = 0;               // Schreibindex fürs nächste C_BPSET
    reg        dbg_bparg = 1'b0;        // nächstes Byte = Breakpoint-Adresse
    reg        resumed = 1'b0;          // nach RUN ersten Befehl nicht sofort breaken
    wire [BPN-1:0] bp_m;
    genvar gi;
    generate for (gi = 0; gi < BPN; gi = gi + 1)
        assign bp_m[gi] = bp_en[gi] && (bp_addr[gi] == pc);
    endgenerate
    wire bp_hit  = |bp_m;
    wire bp_fire = !cpu_rst && !halted && (state == 1'b0) && !resumed && bp_hit;

    // CPU läuft, wenn nicht im Bootloader-Reset, kein Breakpoint zündet und (frei
    // laufend ODER mitten im Befehl ODER Einzelschritt angefordert).
    wire       run_en = !cpu_rst && !bp_fire && (!halted || (state != 1'b0) || step_pulse);
    // Dump-Byte-Auswahl: W(hi,lo), PC, STATUS{halted,Cf,Zf}, SP, dmem[0..15] (je hi,lo) = 37 Byte
    wire [4:0] dcell = (didx - 6'd5) >> 1;
    wire [7:0] dbyte = (didx == 6'd0) ? W[15:8]
                     : (didx == 6'd1) ? W[7:0]
                     : (didx == 6'd2) ? pc
                     : (didx == 6'd3) ? {5'b0, halted, Cf, Zf}
                     : (didx == 6'd4) ? {5'b0, sp}
                     : (didx[0])      ? dmem[dcell][15:8] : dmem[dcell][7:0];

    // LED5 leuchtet im Bootloader-Wartemodus, sonst zeigen die LEDs leds_r
    assign led = cpu_rst ? ~6'b100000 : ~leds_r;
    assign spics = spics_r;
    wire [1:0] btn_lvl = ~btn;
    wire uart_busy, can_busy;

    wire [7:0]  op    = ir[31:24];
    wire [15:0] arg   = ir[15:0];
    wire [7:0]  file8 = arg[7:0];
    wire [3:0]  bitn  = arg[11:8];

    wire [15:0] rdval = (file8 == GPIO_IN) ? {14'b0, btn_lvl}
                      : (file8 == TMR)     ? tmr_cnt[23:8]
                      : (file8 == UART_ST) ? {15'b0, uart_busy}
                      : (file8 == UART_RX) ? {8'b0, uart_rbyte}
                      : (file8 == UART_RST)? {15'b0, uart_rnew}
                      : (file8 == INTCON)  ? {8'b0, t0if, 5'b0, t0ie, gie}
                      : (file8 == SPI_DATA)? {8'b0, spi_rx_w}
                      : (file8 == SPI_ST)  ? {15'b0, spi_busy}
                      : (file8 == I2C_DATA)? {8'b0, i2c_rbyte}
                      : (file8 == I2C_ST)  ? {14'b0, i2c_ackerr, i2c_busy}
                      : (file8 == SD_CTRL) ? {13'b0, sd_error, sd_ready, sd_busy}
                      : (file8 == SD_DATA) ? {8'b0, sd_rdata}
                      : (file8 == CAN_CTRL)? {15'b0, can_busy}
                      : (file8 == CAN_RSTAT)? {14'b0, rx_crcok, rx_newframe}
                      : (file8 == CAN_RID) ? {5'b0, rx_id}
                      : (file8 == CAN_RDLC)? {12'b0, rx_dlc}
                      : (file8 == CAN_RD0) ? rx_data[15:0]
                      : (file8 == CAN_RD1) ? rx_data[31:16]
                      : (file8 == CAN_RD2) ? rx_data[47:32]
                      : (file8 == CAN_RD3) ? rx_data[63:48]
                      : dmem[file8[3:0]];
    wire [15:0] rmw = (file8 == GPIO_OUT) ? {10'b0, leds_r} : rdval;

    wire [16:0] sum_lw = {1'b0, W} + {1'b0, arg};
    wire [16:0] sum_wf = {1'b0, W} + {1'b0, rdval};
    wire [16:0] sub_lw = {1'b0, arg}   - {1'b0, W};
    wire [16:0] sub_wf = {1'b0, rdval} - {1'b0, W};
    wire [15:0] rlf_res = {rmw[14:0], Cf};
    wire [15:0] rrf_res = {Cf, rmw[15:1]};

    // --- Peripherie-Module ---
    uart_tx #(.DIVISOR(DIVISOR)) u_uart (.clk(clk27), .start(uart_start), .data(uart_byte), .tx(uart), .busy(uart_busy));
    can_tx  #(.DIV(54))      u_can  (.clk(clk27), .rst(1'b0), .start(can_start), .id(can_id),
                                     .dlc(can_dlc), .data(can_data), .can(can), .busy(can_busy), .done(), .bitstb());
    can_rx  #(.DIV(54))      u_canr (.clk(clk27), .rst(1'b0), .canrx(canrx), .rid(rx_id),
                                     .rdlc(rx_dlc), .rdata(rx_data), .valid(rx_valid),
                                     .crcok(rx_crcok_w), .busy(rx_busy));
    uart_rx #(.DIVISOR(DIVISOR)) u_urx  (.clk(clk27), .rx(uartrx), .data(uart_rx_w), .ready(uart_ready_w));
    spi_master #(.DIV(8))    u_spi  (.clk(clk27), .start(spi_start), .tx(spi_byte), .rx(spi_rx_w),
                                     .busy(spi_busy), .sck(sck), .mosi(mosi), .miso(miso));
    i2c_master #(.DIV(68))   u_i2c  (.clk(clk27), .start_wr(i2c_start_wr), .start_rd(i2c_start_rd),
                                     .addr(i2c_addr_r), .wdata(i2c_wbyte), .rdata(i2c_rbyte),
                                     .busy(i2c_busy), .ackerr(i2c_ackerr), .scl(i2c_scl), .sda(i2c_sda));
    pwm #(.BITS(8))          u_pwm  (.clk(clk27), .duty(pwm_duty), .out(pwm_out));
    sd_spi #(.DIV(34))       u_sd   (.clk(clk27), .rst(1'b0), .init_start(sd_init),
                                     .read_start(sd_read), .write_start(sd_write), .blk(sd_blk),
                                     .host_we(sd_we), .host_waddr(sd_waddr), .host_wdata(sd_wdata),
                                     .host_raddr(sd_ptr), .host_rdata(sd_rdata),
                                     .busy(sd_busy), .ready(sd_ready), .error(sd_error),
                                     .sck(sd_sck), .mosi(sd_mosi), .miso(sd_miso), .cs(sd_cs));

    task wmem(input [7:0] f, input [15:0] v);
        begin
            case (f)
                GPIO_OUT: leds_r <= v[5:0];
                TMR:      tmr_cnt <= 24'd0;
                UART_TX:  begin uart_byte <= v[7:0]; uart_start <= 1'b1; end
                UART_RST: uart_rnew <= 1'b0;          // Empfangs-Flag löschen
                SPI_DATA: begin spi_byte <= v[7:0]; spi_start <= 1'b1; end
                SPI_CS:   spics_r <= v[0];            // Chip-Select setzen
                I2C_ADDR: i2c_addr_r <= v[6:0];
                I2C_DATA: i2c_wbyte  <= v[7:0];
                I2C_CMD:  begin if (v[0]) i2c_start_wr <= 1'b1; if (v[1]) i2c_start_rd <= 1'b1; end
                PWM_DUTY: pwm_duty <= v[7:0];
                INTCON:   begin gie <= v[0]; t0ie <= v[1]; t0if <= v[7]; end
                IRQ_PER:  irq_per <= v;
                SD_CTRL:  begin sd_init <= v[0]; sd_read <= v[1]; sd_write <= v[2]; end
                SD_BLKL:  sd_blk[15:0]  <= v;
                SD_BLKH:  sd_blk[31:16] <= v;
                SD_IDX:   sd_ptr <= v[8:0];
                SD_DATA:  begin sd_waddr <= sd_ptr; sd_wdata <= v[7:0]; sd_we <= 1'b1; sd_ptr <= sd_ptr + 9'd1; end
                CAN_ID:   can_id  <= v[10:0];
                CAN_DLC:  can_dlc <= v[3:0];
                CAN_D0:   can_data[15:0]  <= v;
                CAN_D1:   can_data[31:16] <= v;
                CAN_D2:   can_data[47:32] <= v;
                CAN_D3:   can_data[63:48] <= v;
                CAN_CTRL:  if (v[0]) can_start <= 1'b1;
                CAN_RSTAT: rx_newframe <= 1'b0;   // Empfangs-Flag löschen
                default:   dmem[f[3:0]] <= v;
            endcase
        end
    endtask

    always @(posedge clk27) begin
        uart_start <= 1'b0;
        can_start  <= 1'b0;
        spi_start  <= 1'b0;
        i2c_start_wr <= 1'b0;
        i2c_start_rd <= 1'b0;
        sd_init <= 1'b0; sd_read <= 1'b0; sd_write <= 1'b0; sd_we <= 1'b0;
        step_pulse <= 1'b0;
        dbg_load   <= 1'b0;
        // Timer + Interrupt-Vorteiler halten mit der CPU an
        if (run_en) begin
            tmr_cnt <= tmr_cnt + 24'd1;
            irqc <= irqc + 24'd1;
            if (irq_tick) begin irqc <= 24'd0; t0if <= 1'b1; end
        end
        if (cpu_rst) begin
            // CPU zurücksetzen, solange der Bootloader aktiv ist
            pc <= 8'd0; state <= 1'b0; sp <= 3'd0; W <= 16'd0; Zf <= 1'b0; Cf <= 1'b0;
            leds_r <= 6'd0; gie <= 1'b0; t0ie <= 1'b0; t0if <= 1'b0;
            irq_per <= 16'd0; pwm_duty <= 8'd0; uart_rnew <= 1'b0; rx_newframe <= 1'b0;
            resumed <= 1'b0;
        end else begin
        // --- Breakpoint erreicht: CPU anhalten (PC steht auf dem BP-Befehl) ---
        if (bp_fire) halted <= 1'b1;
        if (reset_req) begin
            reset_req <= 1'b0;
            pc <= 8'd0; state <= 1'b0; sp <= 3'd0; W <= 16'd0; Zf <= 1'b0; Cf <= 1'b0;
            gie <= 1'b0; t0ie <= 1'b0; t0if <= 1'b0; resumed <= 1'b0;
        end else if (run_en) begin
        case (state)
        1'b0:
            if (gie && t0ie && t0if) begin
                // Interrupt annehmen: Rücksprung sichern, zum ISR-Vektor, GIE aus
                stackmem[sp] <= pc; sp <= sp + 3'd1; pc <= ISR_VECTOR; gie <= 1'b0;
                resumed <= 1'b0;
            end else begin
                ir <= pmem[pc]; state <= 1'b1; resumed <= 1'b0;
            end
        1'b1: begin
            state <= 1'b0;
            pc <= pc + 8'd1;
            case (op)
                MOVLW: W <= arg;
                MOVWF: wmem(file8, W);
                MOVF:  begin W <= rdval; Zf <= (rdval == 16'h0); if (file8 == SD_DATA) sd_ptr <= sd_ptr + 9'd1; end
                ADDLW: begin W <= sum_lw[15:0]; Cf <= sum_lw[16]; Zf <= (sum_lw[15:0] == 16'h0); end
                ADDWF: begin W <= sum_wf[15:0]; Cf <= sum_wf[16]; Zf <= (sum_wf[15:0] == 16'h0); end
                SUBLW: begin W <= sub_lw[15:0]; Cf <= ~sub_lw[16]; Zf <= (sub_lw[15:0] == 16'h0); end
                SUBWF: begin W <= sub_wf[15:0]; Cf <= ~sub_wf[16]; Zf <= (sub_wf[15:0] == 16'h0); end
                ANDLW: begin W <= W & arg; Zf <= ((W & arg) == 16'h0); end
                IORLW: begin W <= W | arg; Zf <= ((W | arg) == 16'h0); end
                XORLW: begin W <= W ^ arg; Zf <= ((W ^ arg) == 16'h0); end
                INCF:  begin wmem(file8, rdval + 16'd1); Zf <= ((rdval + 16'd1) == 16'h0); end
                DECF:  begin wmem(file8, rdval - 16'd1); Zf <= ((rdval - 16'd1) == 16'h0); end
                GOTO:  pc <= arg[7:0];
                BZ:    if (Zf)  pc <= arg[7:0];
                BNZ:   if (!Zf) pc <= arg[7:0];
                BC:    if (Cf)  pc <= arg[7:0];
                BNC:   if (!Cf) pc <= arg[7:0];
                CALL:  begin stackmem[sp] <= pc + 8'd1; sp <= sp + 3'd1; pc <= arg[7:0]; end
                RET:   begin sp <= sp - 3'd1; pc <= stackmem[sp - 3'd1]; end
                RETI:  begin sp <= sp - 3'd1; pc <= stackmem[sp - 3'd1]; gie <= 1'b1; end
                CLRW:  begin W <= 16'h0; Zf <= 1'b1; end
                CLRF:  begin wmem(file8, 16'h0); Zf <= 1'b1; end
                BSF:   wmem(file8, rmw | (16'd1 << bitn));
                BCF:   wmem(file8, rmw & ~(16'd1 << bitn));
                BTFSS: if (rmw[bitn])  pc <= pc + 8'd2;
                BTFSC: if (!rmw[bitn]) pc <= pc + 8'd2;
                RLF:   begin wmem(file8, rlf_res); Cf <= rmw[15]; end
                RRF:   begin wmem(file8, rrf_res); Cf <= rmw[0]; end
                HALT:  pc <= pc;
                default: ;
            endcase
        end
        endcase
        end   // if (run_en)

        // Empfangenes Frame übernehmen (hat Vorrang vor dem Löschen durch die CPU)
        if (rx_valid) begin rx_newframe <= 1'b1; rx_crcok <= rx_crcok_w; end

        // --- Debug-Befehle (2-Byte-Rahmen 0xB7,cmd) bzw. Programm-UART-Empfang ---
        if (uart_ready_w) begin
            if (dbg_esc) begin
                dbg_esc <= 1'b0;
                case (uart_rx_w)
                    C_HALT:  halted <= 1'b1;
                    C_RUN:   begin halted <= 1'b0; resumed <= 1'b1; end
                    C_STEP:  if (halted) step_pulse <= 1'b1;
                    C_DUMP:  dump_req <= 1'b1;
                    C_LOAD:  begin dbg_load <= 1'b1; halted <= 1'b1; end
                    C_RESET: begin reset_req <= 1'b1; halted <= 1'b1; end
                    C_BPCLR: begin bp_en <= {BPN{1'b0}}; bp_wr <= 3'd0; end
                    C_BPSET: dbg_bparg <= 1'b1;   // nächstes Byte = Adresse
                    default: ;
                endcase
            end else if (dbg_bparg) begin
                dbg_bparg <= 1'b0;
                bp_addr[bp_wr] <= uart_rx_w;
                bp_en[bp_wr]   <= 1'b1;
                bp_wr <= bp_wr + 3'd1;
            end else if (uart_rx_w == ATTN) begin
                dbg_esc <= 1'b1;
            end else begin
                uart_rbyte <= uart_rx_w; uart_rnew <= 1'b1;   // Programm-UART-Empfang
            end
        end

        // --- Dump-Sender: 37 Byte nacheinander über uart_tx ---
        case (txst)
        T_IDLE:  if (dump_req) begin dump_req <= 1'b0; didx <= 6'd0; txst <= T_START; end
        T_START: begin uart_byte <= dbyte; uart_start <= 1'b1; txst <= T_BUSY; end
        T_BUSY:  if (uart_busy) txst <= T_DRAIN;
        T_DRAIN: if (!uart_busy) begin
                     if (didx == DUMP_LAST) txst <= T_IDLE;
                     else begin didx <= didx + 6'd1; txst <= T_START; end
                 end
        endcase
        end
    end

    // --- Bootloader-Zustandsmaschine ---
    always @(posedge clk27) begin
        case (bstate)
        BRUN: begin
            bsync <= 1'b0; babort <= 28'd0;
            if ((btn_lvl[0] && !btn0_prev) || dbg_load) bstate <= BWAIT;   // Taster0/Debug-LOAD
        end
        BWAIT: begin
            babort <= babort + 28'd1;
            if (btn_lvl[0]) babort <= 28'd0;                  // gedrückt = offen halten
            if (uart_ready_w) begin
                babort <= 28'd0;
                if (!bsync) bsync <= (uart_rx_w == 8'hA5);
                else if (uart_rx_w == 8'h5A) begin bstate <= BRECV; bbyte <= 2'd0; bwidx <= 9'd0; end
                else bsync <= (uart_rx_w == 8'hA5);           // Resync
            end
            if (babort == BABORT_LIMIT) bstate <= BRUN;       // nichts kam -> weiterlaufen
        end
        BRECV: if (uart_ready_w) begin
            if (bbyte == 2'd3) begin
                pmem[bwidx[7:0]] <= {bword[23:0], uart_rx_w};  // Wort komplett (MSB zuerst)
                bbyte <= 2'd0;
                if (bwidx == 9'd255) bstate <= BRUN;           // alle 256 Wörter geladen
                else bwidx <= bwidx + 9'd1;
            end else begin
                bword <= {bword[23:0], uart_rx_w};
                bbyte <= bbyte + 2'd1;
            end
        end
        endcase
        btn0_prev <= btn_lvl[0];
    end
endmodule

// -------- einfacher UART-Sender (8N1) --------
module uart_tx #(parameter DIVISOR = 234) (
    input  wire clk, input wire start, input wire [7:0] data,
    output reg tx, output wire busy
);
    reg [31:0] clkcnt = 0; reg [3:0] bitidx = 0;
    reg [9:0] frame = 10'h3FF; reg sending = 1'b0;
    assign busy = sending;
    initial tx = 1'b1;
    always @(posedge clk) begin
        if (!sending) begin
            tx <= 1'b1;
            if (start) begin frame <= {1'b1, data, 1'b0}; bitidx <= 0; clkcnt <= 0; sending <= 1'b1; end
        end else begin
            tx <= frame[bitidx];
            if (clkcnt == DIVISOR - 1) begin
                clkcnt <= 0;
                if (bitidx == 4'd9) sending <= 1'b0; else bitidx <= bitidx + 4'd1;
            end else clkcnt <= clkcnt + 1;
        end
    end
endmodule
