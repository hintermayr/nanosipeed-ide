// PIC8 – kompakter 8-Bit-Mikrocontroller im PIC-Stil (NanoSipeed IDE)
// Akku-Architektur (W), Harvard: 256x16 Programm-RAM + 16 Datenregister.
// Memory-mapped IO:  0x10 = GPIO_OUT (6 LEDs),  0x11 = GPIO_IN (2 Taster).
// Zwei Takte pro Befehl (FETCH/EXEC). Benötigt program.hex, uart_tx.v, uart_rx.v.
//
// On-Chip-Debug & Programm-Laden über UART (TX Pin 69, RX Pin 70, 115200 8N1):
//   UART-Bootloader: Taster0 ODER Debug-Befehl LOAD hält die CPU an und wartet auf
//                    0xA5,0x5A gefolgt von 256 Programmwörtern (je 2 Byte, MSB
//                    zuerst). Danach läuft (bzw. hält, bei LOAD) das neue Programm –
//                    ohne Neusynthese/Flashen.
//   Debug-Monitor:   Befehle als 2-Byte-Rahmen 0xB7,<cmd> vom Host:
//                    0x01 HALT  0x02 RUN  0x03 STEP (ein Befehl)  0x04 DUMP
//                    0x05 LOAD (Bootloader scharf + anhalten)  0x06 RESET
//                    0x07 BPCLR (alle Breakpoints löschen)  0x08 BPSET,<adr>.
//                    DUMP sendet 20 Byte: W, PC, STATUS{halted,Cf,Zf}, SP, dmem[0..15].
//                    Breakpoints: bis zu 8 PC-Adressen; RUN hält automatisch an,
//                    wenn der PC eine davon erreicht (STATUS-Bit 2 = halted).
`default_nettype none

module pic8_top #(parameter DIVISOR = 234) (   // 27 MHz / 234 ≈ 115200 Baud
    input  wire       clk27,
    output wire [5:0] led,
    input  wire [1:0] btn,
    output wire       uart,       // serielle Sendeleitung (TX, Debug/Dump)
    input  wire       uartrx      // serielle Empfangsleitung (RX, Befehle/Laden)
);
    // ---- Opcodes ----
    localparam [7:0]
        NOP=8'h00, MOVLW=8'h01, MOVWF=8'h02, MOVF=8'h03, ADDLW=8'h04,
        ADDWF=8'h05, SUBLW=8'h06, SUBWF=8'h07, ANDLW=8'h08, IORLW=8'h09,
        XORLW=8'h0A, INCF=8'h0B, DECF=8'h0C, GOTO=8'h0D, BZ=8'h0E,
        BNZ=8'h0F, BC=8'h10, BNC=8'h11, CALL=8'h12, RET=8'h13,
        CLRW=8'h14, CLRF=8'h15, HALT=8'h16,
        BSF=8'h17, BCF=8'h18, BTFSS=8'h19, BTFSC=8'h1A, RLF=8'h1B, RRF=8'h1C;

    localparam [7:0] GPIO_OUT = 8'h10, GPIO_IN = 8'h11, TMR = 8'h12;

    // ---- Debug-Protokoll ----
    localparam [7:0] ATTN  = 8'hB7;
    localparam [7:0] C_HALT=8'h01, C_RUN=8'h02, C_STEP=8'h03,
                     C_DUMP=8'h04, C_LOAD=8'h05, C_RESET=8'h06,
                     C_BPCLR=8'h07, C_BPSET=8'h08;   // Breakpoints löschen / setzen (+Adr-Byte)
    localparam BPN = 8;          // Anzahl Hardware-Breakpoints

    // ---- Speicher (RAM, per $readmemh vorbelegt, per Bootloader überschreibbar) ----
    reg [15:0] rom [0:255];
    reg [7:0]  dmem [0:15];
    reg [7:0]  stackmem [0:7];
    integer i;
    initial begin
        $readmemh("program.hex", rom);
        for (i = 0; i < 16; i = i + 1) dmem[i] = 8'h00;
        for (i = 0; i < 8;  i = i + 1) stackmem[i] = 8'h00;
    end

    // ---- Zustand ----
    reg [7:0]  pc = 0;
    reg [15:0] ir = 0;
    reg        state = 1'b0;    // 0 = FETCH, 1 = EXEC
    reg [7:0]  W = 0;
    reg        Zf = 0, Cf = 0;
    reg [5:0]  leds_r = 0;
    reg [2:0]  sp = 0;
    reg [23:0] tmr_cnt = 0;          // frei laufender Timer

    wire [1:0] btn_lvl = ~btn;            // Taster aktiv-LOW -> gedrückt = 1

    // ---- UART ----
    reg  [7:0] uart_byte = 0;  reg uart_start = 0;
    wire       uart_busy;
    wire [7:0] urx_data;       wire urx_ready;
    uart_tx #(.DIVISOR(DIVISOR)) u_utx (.clk(clk27), .start(uart_start), .data(uart_byte),
                                    .tx(uart), .busy(uart_busy));
    uart_rx #(.DIVISOR(DIVISOR)) u_urx (.clk(clk27), .rx(uartrx), .data(urx_data), .ready(urx_ready));

    // ---- Debug-Monitor-Zustand ----
    reg        halted = 1'b0;    // 0 nach Flash: Programm läuft; LOAD/RESET -> anhalten
    reg        step_pulse = 1'b0;
    reg        dbg_esc = 1'b0;
    reg        dbg_load = 1'b0;  // Puls -> Bootloader scharfschalten
    reg        reset_req = 1'b0; // Puls -> CPU-Register nullen
    reg        dump_req = 1'b0;

    // ---- Hardware-Breakpoints ----
    reg  [7:0] bp_addr [0:BPN-1];       // Breakpoint-Adressen
    reg [BPN-1:0] bp_en = 0;            // gültig-Bits
    reg  [2:0] bp_wr = 0;               // Schreibindex fürs nächste C_BPSET
    reg        dbg_bparg = 1'b0;        // nächstes Byte = Breakpoint-Adresse
    reg        resumed = 1'b0;          // nach RUN ersten Befehl nicht sofort breaken
    // PC trifft einen aktiven Breakpoint?
    wire [BPN-1:0] bp_m;
    genvar gi;
    generate for (gi = 0; gi < BPN; gi = gi + 1)
        assign bp_m[gi] = bp_en[gi] && (bp_addr[gi] == pc);
    endgenerate
    wire bp_hit  = |bp_m;
    // Beim Befehlsanfang (FETCH) anhalten – bevor der Breakpoint-Befehl läuft.
    // (cpu_rst wird separat in run_en und im Reset-Zweig berücksichtigt.)
    wire bp_fire = !halted && (state == 1'b0) && !resumed && bp_hit;

    // ---- Bootloader ----
    localparam BRUN=2'd0, BWAIT=2'd1, BRECV=2'd2;
    localparam [27:0] BABORT_LIMIT = 28'd135000000;   // ~5 s @27 MHz
    reg  [1:0]  bstate = BRUN;
    reg  [15:0] bword = 0;
    reg         bbyte = 1'b0;
    reg  [8:0]  bwidx = 0;
    reg         bsync = 0, btn0_prev = 0;
    reg  [27:0] babort = 0;
    wire        cpu_rst = (bstate != BRUN);

    // LED5 leuchtet im Bootloader-Wartemodus, sonst zeigen die LEDs leds_r (aktiv-LOW)
    assign led = cpu_rst ? ~6'b100000 : ~leds_r;

    // ---- Dekodierung / ALU ----
    wire [7:0] op   = ir[15:8];
    wire [7:0] arg  = ir[7:0];
    wire [7:0] rdval = (arg == GPIO_IN) ? {6'b0, btn_lvl}
                     : (arg == TMR)     ? tmr_cnt[20:13]
                     : dmem[arg[3:0]];

    wire [2:0] bitn  = arg[7:5];
    wire [4:0] file5 = arg[4:0];
    wire [7:0] rmw   = (file5 == 5'h10) ? {2'b0, leds_r}
                     : (file5 == 5'h11) ? {6'b0, btn_lvl}
                     : (file5 == 5'h12) ? tmr_cnt[20:13]
                     : dmem[file5[3:0]];
    wire [7:0] rlf_res = {rmw[6:0], Cf};
    wire [7:0] rrf_res = {Cf, rmw[7:1]};

    wire [8:0] sum_lw = {1'b0, W} + {1'b0, arg};
    wire [8:0] sum_wf = {1'b0, W} + {1'b0, rdval};
    wire [8:0] sub_lw = {1'b0, arg}   - {1'b0, W};   // k - W
    wire [8:0] sub_wf = {1'b0, rdval} - {1'b0, W};   // f - W

    // CPU läuft, wenn nicht im Bootloader-Reset und (frei laufend ODER mitten im
    // Befehl ODER ein Einzelschritt angefordert wurde).
    wire run_en = !cpu_rst && !bp_fire && (!halted || (state != 1'b0) || step_pulse);

    // ---- Dump-Byte-Auswahl (20 Byte) ----
    localparam [4:0] DUMP_LAST = 5'd19;
    reg  [4:0] didx = 0;
    wire [7:0] dbyte = (didx == 5'd0) ? W
                     : (didx == 5'd1) ? pc
                     : (didx == 5'd2) ? {5'b0, halted, Cf, Zf}
                     : (didx == 5'd3) ? {5'b0, sp}
                     : dmem[didx - 5'd4];
    localparam T_IDLE=2'd0, T_START=2'd1, T_BUSY=2'd2, T_DRAIN=2'd3;
    reg [1:0] txst = T_IDLE;

    // ---- CPU + Debug-Monitor + Dump-Sender ----
    always @(posedge clk27) begin
        uart_start <= 1'b0;
        step_pulse <= 1'b0;
        dbg_load   <= 1'b0;
        if (run_en) tmr_cnt <= tmr_cnt + 24'd1;    // Timer hält mit der CPU an

        if (cpu_rst) begin
            pc <= 8'd0; state <= 1'b0; sp <= 3'd0; W <= 8'd0;
            Zf <= 1'b0; Cf <= 1'b0; leds_r <= 6'd0; resumed <= 1'b0;
        end else begin
            // --- Breakpoint erreicht: CPU anhalten (PC steht auf dem BP-Befehl) ---
            if (bp_fire) halted <= 1'b1;
            // --- CPU-Reset auf Befehl ---
            if (reset_req) begin
                reset_req <= 1'b0;
                pc <= 8'd0; state <= 1'b0; sp <= 3'd0; W <= 8'd0; Zf <= 1'b0; Cf <= 1'b0; resumed <= 1'b0;
            end else if (run_en) begin
                case (state)
                1'b0: begin                       // FETCH
                    ir <= rom[pc];
                    state <= 1'b1;
                    resumed <= 1'b0;              // ab jetzt greifen Breakpoints wieder
                end
                1'b1: begin                       // EXEC
                    state <= 1'b0;
                    pc <= pc + 8'd1;
                    case (op)
                        MOVLW: W <= arg;
                        MOVWF: if (arg == GPIO_OUT) leds_r <= W[5:0]; else if (arg == TMR) tmr_cnt <= 24'd0; else dmem[arg[3:0]] <= W;
                        MOVF:  begin W <= rdval; Zf <= (rdval == 8'h00); end
                        ADDLW: begin W <= sum_lw[7:0]; Cf <= sum_lw[8]; Zf <= (sum_lw[7:0] == 8'h00); end
                        ADDWF: begin W <= sum_wf[7:0]; Cf <= sum_wf[8]; Zf <= (sum_wf[7:0] == 8'h00); end
                        SUBLW: begin W <= sub_lw[7:0]; Cf <= ~sub_lw[8]; Zf <= (sub_lw[7:0] == 8'h00); end
                        SUBWF: begin W <= sub_wf[7:0]; Cf <= ~sub_wf[8]; Zf <= (sub_wf[7:0] == 8'h00); end
                        ANDLW: begin W <= W & arg; Zf <= ((W & arg) == 8'h00); end
                        IORLW: begin W <= W | arg; Zf <= ((W | arg) == 8'h00); end
                        XORLW: begin W <= W ^ arg; Zf <= ((W ^ arg) == 8'h00); end
                        INCF:  begin dmem[arg[3:0]] <= rdval + 8'd1; Zf <= ((rdval + 8'd1) == 8'h00); end
                        DECF:  begin dmem[arg[3:0]] <= rdval - 8'd1; Zf <= ((rdval - 8'd1) == 8'h00); end
                        GOTO:  pc <= arg;
                        BZ:    if (Zf)  pc <= arg;
                        BNZ:   if (!Zf) pc <= arg;
                        BC:    if (Cf)  pc <= arg;
                        BNC:   if (!Cf) pc <= arg;
                        CALL:  begin stackmem[sp] <= pc + 8'd1; sp <= sp + 3'd1; pc <= arg; end
                        RET:   begin sp <= sp - 3'd1; pc <= stackmem[sp - 3'd1]; end
                        CLRW:  begin W <= 8'h00; Zf <= 1'b1; end
                        CLRF:  begin if (arg == GPIO_OUT) leds_r <= 6'd0; else dmem[arg[3:0]] <= 8'h00; Zf <= 1'b1; end
                        BSF:   if (file5 == 5'h10) leds_r <= rmw[5:0] | (6'd1 << bitn); else dmem[file5[3:0]] <= rmw | (8'd1 << bitn);
                        BCF:   if (file5 == 5'h10) leds_r <= rmw[5:0] & ~(6'd1 << bitn); else dmem[file5[3:0]] <= rmw & ~(8'd1 << bitn);
                        BTFSS: if (rmw[bitn])  pc <= pc + 8'd2;
                        BTFSC: if (!rmw[bitn]) pc <= pc + 8'd2;
                        RLF:   begin if (file5 == 5'h10) leds_r <= rlf_res[5:0]; else dmem[file5[3:0]] <= rlf_res; Cf <= rmw[7]; end
                        RRF:   begin if (file5 == 5'h10) leds_r <= rrf_res[5:0]; else dmem[file5[3:0]] <= rrf_res; Cf <= rmw[0]; end
                        HALT:  pc <= pc;
                        default: ;
                    endcase
                end
                endcase
            end

            // --- Debug-Befehle (unabhängig vom CPU-Lauf, 2-Byte-Rahmen 0xB7,cmd) ---
            if (urx_ready) begin
                if (dbg_esc) begin
                    dbg_esc <= 1'b0;
                    case (urx_data)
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
                    bp_addr[bp_wr] <= urx_data;
                    bp_en[bp_wr]   <= 1'b1;
                    bp_wr <= bp_wr + 3'd1;            // läuft bei BPN=8 sauber um
                end else if (urx_data == ATTN) begin
                    dbg_esc <= 1'b1;
                end
                // PIC8 hat keinen Programm-UART-Empfang: sonstige Bytes verwerfen.
            end

            // --- Dump-Sender: 20 Byte nacheinander über uart_tx ---
            case (txst)
            T_IDLE:  if (dump_req) begin dump_req <= 1'b0; didx <= 5'd0; txst <= T_START; end
            T_START: begin uart_byte <= dbyte; uart_start <= 1'b1; txst <= T_BUSY; end
            T_BUSY:  if (uart_busy) txst <= T_DRAIN;
            T_DRAIN: if (!uart_busy) begin
                         if (didx == DUMP_LAST) txst <= T_IDLE;
                         else begin didx <= didx + 5'd1; txst <= T_START; end
                     end
            endcase
        end
    end

    // ---- Bootloader-Zustandsmaschine (schreibt rom) ----
    always @(posedge clk27) begin
        case (bstate)
        BRUN: begin
            bsync <= 1'b0; babort <= 28'd0;
            if ((btn_lvl[0] && !btn0_prev) || dbg_load) bstate <= BWAIT;
        end
        BWAIT: begin
            babort <= babort + 28'd1;
            if (btn_lvl[0]) babort <= 28'd0;
            if (urx_ready) begin
                babort <= 28'd0;
                if (!bsync) bsync <= (urx_data == 8'hA5);
                else if (urx_data == 8'h5A) begin bstate <= BRECV; bbyte <= 1'b0; bwidx <= 9'd0; end
                else bsync <= (urx_data == 8'hA5);
            end
            if (babort == BABORT_LIMIT) bstate <= BRUN;
        end
        BRECV: if (urx_ready) begin
            if (bbyte == 1'b1) begin
                rom[bwidx[7:0]] <= {bword[7:0], urx_data};   // Wort komplett (MSB zuerst)
                bbyte <= 1'b0;
                if (bwidx == 9'd255) bstate <= BRUN;
                else bwidx <= bwidx + 9'd1;
            end else begin
                bword <= {8'b0, urx_data};
                bbyte <= 1'b1;
            end
        end
        endcase
        btn0_prev <= btn_lvl[0];
    end
endmodule
