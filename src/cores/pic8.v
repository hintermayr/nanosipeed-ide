// PIC8 – kompakter 8-Bit-Mikrocontroller im PIC-Stil (NanoSipeed IDE)
// Akku-Architektur (W), Harvard: 256x16 Programm-ROM + 16 Datenregister.
// Memory-mapped IO:  0x10 = GPIO_OUT (6 LEDs),  0x11 = GPIO_IN (2 Taster).
// Zwei Takte pro Befehl (FETCH/EXEC). Benötigt program.hex ($readmemh).
`default_nettype none

module pic8_top (
    input  wire       clk27,
    output wire [5:0] led,
    input  wire [1:0] btn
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

    // ---- Speicher ----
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

    assign led = ~leds_r;                 // LEDs aktiv-LOW
    wire [1:0] btn_lvl = ~btn;            // Taster aktiv-LOW -> gedrückt = 1

    wire [7:0] op   = ir[15:8];
    wire [7:0] arg  = ir[7:0];
    wire [7:0] rdval = (arg == GPIO_IN) ? {6'b0, btn_lvl}
                     : (arg == TMR)     ? tmr_cnt[20:13]
                     : dmem[arg[3:0]];

    // Bit-Befehle: Operand = {bit[2:0], file[4:0]}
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

    always @(posedge clk27) begin
        tmr_cnt <= tmr_cnt + 24'd1;        // Timer läuft frei
        case (state)
        1'b0: begin                       // FETCH
            ir <= rom[pc];
            state <= 1'b1;
        end
        1'b1: begin                       // EXEC
            state <= 1'b0;
            pc <= pc + 8'd1;              // Vorgabe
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
                BTFSS: if (rmw[bitn])  pc <= pc + 8'd2;   // überspringe nächsten Befehl, wenn Bit gesetzt
                BTFSC: if (!rmw[bitn]) pc <= pc + 8'd2;   // ... wenn Bit gelöscht
                RLF:   begin if (file5 == 5'h10) leds_r <= rlf_res[5:0]; else dmem[file5[3:0]] <= rlf_res; Cf <= rmw[7]; end
                RRF:   begin if (file5 == 5'h10) leds_r <= rrf_res[5:0]; else dmem[file5[3:0]] <= rrf_res; Cf <= rmw[0]; end
                HALT:  pc <= pc;          // anhalten
                default: ;
            endcase
        end
        endcase
    end
endmodule
