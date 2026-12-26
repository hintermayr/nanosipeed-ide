# KT7 – Vollständige Listings

[KT1](KT1-code-npu-material.md) zeigt die kompakten Kern-Listings (MAC, Requant, Treiber,
Quant-Mathematik). Dieser Anhang ergänzt die beiden größeren Hardware-Dateien –
`npu_mmio.v` (Register + Scratchpads + Ablauf-FSM) und `npu_soc.v` (Bus-Adapter) – sowie die
Monitor-Firmware `npu_mon.c`, damit man den ganzen Beschleuniger ohne Blick ins Repository
nachvollziehen kann.

## KT7.1 – `npu_mmio.v` (Register, Scratchpads, FSM)

```verilog
module npu_mmio #(parameter integer LANES = 4, parameter integer DEPTH = 64)(
    input  wire clk, rstn, sel, we,
    input  wire [7:0]  addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    output reg         irq
);
    localparam integer AW = $clog2(DEPTH);
    reg [31:0] amem [0:DEPTH-1];     // A-Scratchpad (Aktivierungen)
    reg [31:0] wmem [0:DEPTH-1];     // W-Scratchpad (Gewichte)
    reg [31:0] rmem [0:DEPTH-1];     // R-Scratchpad (Batch-Ergebnisse, INT8 vorz.erw.)

    reg [AW:0] nchunk, nbatch;
    reg [4:0]  cfg_shift;  reg cfg_relu;  reg busy, done;
    localparam S_IDLE=2'd0, S_RUN=2'd1, S_WAIT=2'd2;
    reg [1:0]  st;
    reg [AW:0] idx, cellno, abase;

    // --- MAC-Ansteuerung aus dem FSM-Zustand ---
    wire run  = (st == S_RUN);
    wire [AW-1:0] aidx = abase[AW-1:0] + idx[AW-1:0];   // Patch i: Wort i*NCHUNK+idx
    wire [AW-1:0] widx = idx[AW-1:0];                   // W für alle Zellen gemeinsam
    wire [31:0] a_word = amem[aidx];
    wire [31:0] w_word = wmem[widx];
    wire mac_vld  = run;
    wire mac_clr  = run && (idx == 0);
    wire mac_last = run && (idx == nchunk - 1);

    wire signed [31:0] mac_acc;  wire signed [7:0] mac_q;  wire mac_qvld;
    npu_mac #(.LANES(LANES), .ACCW(32)) u_mac (
        .clk(clk), .rstn(rstn), .clr(mac_clr), .vld(mac_vld), .last(mac_last),
        .a_data(a_word), .w_data(w_word), .shift(cfg_shift), .relu(cfg_relu),
        .acc(mac_acc), .q_out(mac_q), .q_vld(mac_qvld));

    reg signed [31:0] res_acc;  reg signed [7:0] res_q;

    // --- EINE Requant-Instanz, per Mux geteilt (kein zweiter DSP) ---
    reg signed [31:0] rq_m0, rq_bias, rq_zp;  reg signed [6:0] rq_shift;
    wire signed [31:0] rq_acc_in = (st == S_WAIT) ? mac_acc : res_acc;
    wire signed [7:0]  rq_q;
    npu_requant u_rq (.acc(rq_acc_in), .bias(rq_bias), .m0(rq_m0),
                      .shift(rq_shift), .out_zp(rq_zp), .q(rq_q));

    wire start = sel && we && (addr == 8'h00) && wdata[0];

    always @(posedge clk) begin
        if (!rstn) begin
            st<=S_IDLE; busy<=0; done<=0; irq<=0;
            idx<=0; cellno<=0; abase<=0; nchunk<=0; nbatch<=1;
            cfg_shift<=0; cfg_relu<=0; res_acc<=0; res_q<=0;
            rq_m0<=0; rq_bias<=0; rq_zp<=0; rq_shift<=0;
        end else begin
            if (sel && we) case (addr)
                8'h02: nchunk    <= wdata[AW:0];
                8'h03: begin cfg_shift<=wdata[4:0]; cfg_relu<=wdata[8]; end
                8'h06: begin done<=0; irq<=0; end
                8'h08: rq_m0    <= wdata;
                8'h09: rq_bias  <= wdata;
                8'h0A: rq_zp    <= wdata;
                8'h0B: rq_shift <= wdata[6:0];
                8'h0C: nbatch   <= wdata[AW:0];
                default: begin
                    if (addr>=8'h40 && addr<8'h40+DEPTH) amem[addr-8'h40]<=wdata;
                    else if (addr>=8'h80 && addr<8'h80+DEPTH) wmem[addr-8'h80]<=wdata;
                end
            endcase

            case (st)
                S_IDLE: if (start && nchunk!=0) begin
                            busy<=1; done<=0; idx<=0; cellno<=0; abase<=0; st<=S_RUN;
                        end
                S_RUN:  if (idx==nchunk-1) st<=S_WAIT; else idx<=idx+1'b1;
                S_WAIT: if (mac_qvld) begin
                            res_acc<=mac_acc; res_q<=mac_q;
                            rmem[cellno] <= {{24{rq_q[7]}}, rq_q};
                            if (cellno==nbatch-1) begin
                                done<=1; busy<=0; irq<=1; st<=S_IDLE;
                            end else begin
                                cellno<=cellno+1'b1; idx<=0;
                                abase<=abase+nchunk; st<=S_RUN;
                            end
                        end
            endcase
        end
    end

    always @* begin
        rdata = 32'd0;
        case (addr)
            8'h01: rdata = {30'd0, done, busy};
            8'h02: rdata = {{(32-(AW+1)){1'b0}}, nchunk};
            8'h03: rdata = {23'd0, cfg_relu, 3'd0, cfg_shift};
            8'h04: rdata = {{24{res_q[7]}}, res_q};
            8'h05: rdata = res_acc;
            8'h07: rdata = {{24{rq_q[7]}}, rq_q};
            8'h08: rdata = rq_m0;   8'h09: rdata = rq_bias;
            8'h0A: rdata = rq_zp;   8'h0B: rdata = {{25{rq_shift[6]}}, rq_shift};
            8'h0C: rdata = {{(32-(AW+1)){1'b0}}, nbatch};
            default: begin
                if (addr>=8'h40 && addr<8'h40+DEPTH) rdata=amem[addr-8'h40];
                else if (addr>=8'h80 && addr<8'h80+DEPTH) rdata=wmem[addr-8'h80];
                else if (addr>=8'hC0 && addr<8'hC0+DEPTH) rdata=rmem[addr-8'hC0];
            end
        endcase
    end
endmodule
```

Das Lesenswerte ist die **FSM** (`S_IDLE/S_RUN/S_WAIT`): `S_RUN` schiebt `NCHUNK` Chunks
durchs MAC, `S_WAIT` requantisiert das Ergebnis und rückt entweder zur nächsten Batch-Zelle
vor oder meldet `done`. Der geteilte Requant-Multiplexer (`rq_acc_in`) spart den zweiten DSP.

## KT7.2 – `npu_soc.v` (Bus-Adapter)

```verilog
module npu_soc #(parameter integer LANES = 4, parameter integer DEPTH = 64)(
    input  wire clk, resetn, wen, ren,
    input  wire [31:0] addr, wdata,
    output wire [31:0] rdata,
    output wire        irq
);
    // Byte-Adresse -> Wortadresse im Modul = addr[9:2]
    npu_mmio #(.LANES(LANES), .DEPTH(DEPTH)) u_mmio (
        .clk(clk), .rstn(resetn), .sel(wen | ren), .we(wen),
        .addr(addr[9:2]), .wdata(wdata), .rdata(rdata), .irq(irq));
endmodule
```

Drei Zeilen Substanz: Lese- und Schreibstrobe zu `sel`/`we` zusammenfassen und die
Byte-Adresse zur Wortadresse machen. Damit verhält sich die NPU wie jedes andere
MMIO-Peripheriemodul des SoC.

## KT7.3 – `npu_mon.c` (serieller Monitor)

Die Debug-Firmware vom Board – Gegenstück zum NPU-Info-Tab in [T7](T7-npu-studio-ide.md):

```c
#define UART_DATA (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)   /* bit0=tx_busy, bit1=rx_valid */
#define UART_RX   (*(volatile unsigned*)0x02000014u)
#define NPU_BASE  0x0200E000u
#define NPU_REG(o) (*(volatile unsigned*)(NPU_BASE+(o)))

static void selftest(void){            /* A=[1,2,3,4]·W=[1,1,1,1] -> acc=10 */
    NPU_REG(0x100) = 0x04030201u;      /* pack4(1,2,3,4) */
    NPU_REG(0x200) = 0x01010101u;      /* pack4(1,1,1,1) */
    NPU_REG(0x08)  = 1u;               /* NCHUNK = 1 -> Länge 4 */
    NPU_REG(0x0C)  = 0u;               /* shift 0, relu aus */
    NPU_REG(0x30)  = 1u;               /* NBATCH = 1 */
    NPU_REG(0x00)  = 1u;               /* start */
    unsigned g=0; while(!(NPU_REG(0x04) & 0x2u)){ if(++g>100000u) break; }
    int acc=(int)NPU_REG(0x14), res=(int)NPU_REG(0x10);
    NPU_REG(0x18)=1u;                  /* IRQACK */
    ps("[NPU] acc="); pdec(acc); ps(" RESULT="); pdec(res);
    ps((acc==10 && res==10) ? "  OK\r\n" : "  FEHLER\r\n");
}

void main(void){
    ps("\r\n=== NPU-Monitor ===\r\nKommandos: npu?  npu!  help\r\n> ");
    char line[64]; int n=0;
    for(;;){
        if(!(UART_STAT & 2u)) continue;              /* kein RX-Byte */
        unsigned ch = UART_RX & 0xFFu;
        if(ch=='\r' || ch=='\n'){
            pc('\r'); pc('\n'); line[n]=0;
            if      (streq(line,"npu?")) dump_npu();
            else if (streq(line,"npu!")) selftest();
            else if (n)                  { ps("[NPU] unbekannt: "); ps(line); ps("\r\n"); }
            n=0; ps("> ");
        } else if(ch==0x08 || ch==0x7F){ if(n>0){ n--; pc('\b'); pc(' '); pc('\b'); } }
        else if(n<63){ line[n++]=(char)ch; pc((char)ch); }
    }
}
```

Gebaut wird das mit `build_npu_mon.sh` (Top `soc_npu_board`, 27 MHz, UART-Teiler 234 →
115200 Baud). `npu!` ist der kleinste denkbare Hardware-Beweis: Wenn `acc=10` und `RESULT=10`
über die Konsole zurückkommen, rechnet der DSP-MAC auf echtem Silizium.

## KT7.4 – Wo der Rest liegt

Nicht abgedruckt, aber im Projekt vorhanden (`kern_mit_neuraler_CPU/`):

| Datei | Inhalt |
|---|---|
| `tb_npu_mac.v` / `tb_npu_requant.v` / `tb_npu_mmio.v` / `tb_npu_soc.v` | Unit-Benches je Modul |
| `tb_npu_batch.v` | Batch-Modus-Bench |
| `tb_soc_mlp.v` / `tb_soc_conv.v` / `tb_soc_cnn.v` | End-zu-End-Co-Sim-Benches |
| `gen_mlp.py` / `gen_conv.py` / `gen_cnn.py` | numpy-Referenz + `*_data.h`-Generatoren |
| `mlp_test.c` / `conv_test.c` / `cnn_test.c` | die orchestrierende Board-/Co-Sim-Firmware |
| `run_*_cosim.sh` / `run_*_fuzz.sh` | die Testläufe aus [T5](T5-npu-treiber-cosim.md) |

> 🦣 **Die Lehre dieses Anhangs.** Der komplette Beschleuniger – Rechenwerk, Requantisierung,
> MMIO-Hülle, Bus-Adapter und Debug-Monitor – passt auf wenige Seiten lesbaren Code. Keine
> verborgene Komplexität: Wer diese Listings durchgeht, kann die NPU Zeile für Zeile
> nachbauen und erweitern.
