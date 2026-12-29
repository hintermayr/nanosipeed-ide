# KT1 – Working Material: the NPU Code to Rebuild

This appendix gathers the core code of the volume in one place – the hardware modules, the
driver and the quant math. Everything lives in the project under
`linux-baukasten/kern_mit_neuraler_CPU/` (hardware, driver, co-sim) and
`.../npu_studio/` (IDE, `quantize.py`) and `06_eigener_kern_doppelter_takt/`
(monitor board). The listings here are the ones you really need in order to understand and
rebuild.

## KT1.1 – File overview

| File | Purpose | Chapter |
|---|---|---|
| `npu_mac.v` | INT8 MAC compute unit (dot product → INT32) | [T4](T4-npu-hardware.md) |
| `npu_requant.v` | gemmlowp requantization INT32 → INT8 | [T2](T2-tflite-int8-quantisierung.md)/[T4](T4-npu-hardware.md) |
| `npu_mmio.v` | registers + scratchpads A/W/R + sequencing FSM | [T4](T4-npu-hardware.md) |
| `npu_soc.v` | bus adapter to the SoC (`0x0200E`) | [T4](T4-npu-hardware.md) |
| `npu.h` | portable C driver (bare-metal + Linux) | [T5](T5-npu-treiber-cosim.md) |
| `quantize.py` | `.tflite` → NPU parameters, bit-for-bit | [T2](T2-tflite-int8-quantisierung.md)/[T7](T7-npu-studio-ide.md) |
| `mlp_test.c`/`conv_test.c`/`cnn_test.c` | co-sim orchestration | [T5](T5-npu-treiber-cosim.md) |
| `npu_mon.c` | serial NPU monitor (`npu?`/`npu!`) | [T6](T6-modell-aufs-board.md) |

## KT1.2 – `npu_mac.v` (the MAC compute unit)

```verilog
module npu_mac #(
    parameter integer LANES = 8,      // INT8-MAC-Spuren pro Takt
    parameter integer ACCW  = 32      // Akkumulatorbreite (INT32)
)(
    input  wire                   clk, rstn,
    input  wire                   clr,       // mit erstem vld: Akkumulator bei 0 starten
    input  wire                   vld,       // a_data/w_data gültig
    input  wire                   last,      // letztes Teilstück -> quantisieren
    input  wire [LANES*8-1:0]     a_data, w_data,   // je LANES gepackte INT8
    input  wire [4:0]             shift,
    input  wire                   relu,
    output reg  signed [ACCW-1:0] acc,
    output reg  signed [7:0]      q_out,
    output reg                    q_vld
);
    integer i;
    reg signed [ACCW-1:0] psum;
    always @* begin
        psum = 0;
        for (i = 0; i < LANES; i = i + 1)
            psum = psum + $signed(a_data[i*8 +: 8]) * $signed(w_data[i*8 +: 8]);
    end
    wire signed [ACCW-1:0] acc_base = clr ? 0 : acc;
    wire signed [ACCW-1:0] acc_next = acc_base + psum;

    wire signed [ACCW-1:0] shifted = acc_next >>> shift;
    wire signed [ACCW-1:0] activ   = (relu && shifted[ACCW-1]) ? 0 : shifted;

    function signed [7:0] sat8(input signed [ACCW-1:0] v);
        if      (v >  127) sat8 =  8'sd127;
        else if (v < -128) sat8 = -8'sd128;
        else               sat8 =  v[7:0];
    endfunction

    always @(posedge clk) begin
        if (!rstn) begin acc <= 0; q_out <= 0; q_vld <= 0; end
        else begin
            q_vld <= 0;
            if (vld) begin
                acc <= acc_next;
                if (last) begin q_out <= sat8(activ); q_vld <= 1; end
            end
        end
    end
endmodule
```

The `for` loop becomes **combinational** `LANES` multipliers + adder tree; the
synthesis maps it onto the DSP blocks of the GW2AR. `clr` starts a new dot product, `last`
completes it (requant path in the MAC = simple shift; the full TFLite path lives in
`npu_requant.v`).

## KT1.3 – `npu_requant.v` (the gemmlowp chain)

```verilog
module npu_requant (
    input  wire signed [31:0] acc, bias, m0,     // Akku, Bias, quantized multiplier
    input  wire signed [6:0]  shift,             // >0 links, <=0 rechts
    input  wire signed [31:0] out_zp,
    output wire signed [7:0]  q
);
    wire signed [31:0] x = acc + bias;                      // ① x = acc + bias
    wire        pos = (shift > 0);
    wire [5:0]  lsh = pos ? shift[5:0] : 6'd0;
    wire [5:0]  rsh = pos ? 6'd0 : (-shift);
    wire signed [31:0] a = x <<< lsh;                       //    Links-Shift

    // ② SaturatingRoundingDoublingHighMul(a, m0)
    wire               ov    = (a == m0) && (a == 32'sh80000000);
    wire signed [63:0] ab    = $signed(a) * $signed(m0);
    wire signed [63:0] nudge = (ab >= 0) ? 64'sd1073741824 : -64'sd1073741823;
    wire signed [63:0] divd  = (ab + nudge) / 64'sd2147483648;   // /2^31
    wire signed [31:0] srdhm = ov ? 32'sh7FFFFFFF : divd[31:0];

    // ③ RoundingDivideByPOT(srdhm, rsh)
    wire signed [31:0] mask   = (32'sd1 <<< rsh) - 32'sd1;
    wire signed [31:0] thr    = (mask >>> 1) + (srdhm[31] ? 32'sd1 : 32'sd0);
    wire signed [31:0] scaled = (srdhm >>> rsh) + (((srdhm & mask) > thr) ? 1 : 0);

    // ④ + Output-Zero-Point, Sättigung
    wire signed [31:0] o = scaled + out_zp;
    assign q = (o > 127) ? 8'sd127 : (o < -128) ? -8'sd128 : o[7:0];
endmodule
```

## KT1.4 – `npu.h` (driver core)

```c
#define NPU_BASE 0x0200E000u
#define NPU_CTRL 0x00u  #define NPU_STATUS 0x04u  #define NPU_NCHUNK 0x08u
#define NPU_RESULT_RQ 0x1Cu
#define NPU_M0 0x20u    #define NPU_BIAS 0x24u  #define NPU_OUT_ZP 0x28u
#define NPU_RQSHIFT 0x2Cu  #define NPU_NBATCH 0x30u
#define NPU_A 0x100u    #define NPU_W 0x200u    #define NPU_R 0x300u

static inline uint32_t npu_pack4(const int8_t *p) {        // 4 INT8 -> ein Wort
    return ((uint32_t)(uint8_t)p[0])       | ((uint32_t)(uint8_t)p[1] << 8)
         | ((uint32_t)(uint8_t)p[2] << 16) | ((uint32_t)(uint8_t)p[3] << 24);
}

// Eine Conv-/FC-Zelle: Punktprodukt a·w + volle TFLite-Requantisierung -> INT8
static inline int8_t npu_cell(uintptr_t base, const int8_t *a, const int8_t *w,
                              int len, int32_t m0, int shift, int32_t bias, int out_zp) {
    int nch = len >> 2;
    for (int c = 0; c < nch; c++) {
        *npu_reg(base, NPU_A + c*4) = npu_pack4(a + c*4);
        *npu_reg(base, NPU_W + c*4) = npu_pack4(w + c*4);
    }
    *npu_reg(base, NPU_NCHUNK) = nch;
    *npu_reg(base, NPU_M0) = m0; *npu_reg(base, NPU_BIAS) = bias;
    *npu_reg(base, NPU_OUT_ZP) = out_zp; *npu_reg(base, NPU_RQSHIFT) = shift;
    *npu_reg(base, NPU_CTRL) = 1u;
    while (!(*npu_reg(base, NPU_STATUS) & 0x2u)) { }        // poll done
    int8_t q = (int8_t)(*npu_reg(base, NPU_RESULT_RQ) & 0xFF);
    *npu_reg(base, NPU_IRQACK) = 1u;
    return q;
}
```

The `fast path` (`npu_load_w` / `npu_set_quant` / `npu_run_a` / `npu_run_batch`) separates the
layer-constant registers from the A patch that changes per cell – bit-identical, but about half as
many MMIO transactions (see [T5](T5-npu-treiber-cosim.md)).

## KT1.5 – `quantize.py` (the quant math, bit-for-bit)

```python
import math

def quantize_multiplier(M):                 # float M in (0,1) -> (M0q, exp)
    if M == 0: return 0, 0
    frac, exp = math.frexp(M)                # M = frac·2^exp, frac in [0.5,1)
    q = round(frac * (1 << 31))
    if q == (1 << 31): q //= 2; exp += 1     # Rundungs-Überlauf
    return q, exp                            # right_shift = -exp

def srdhm(a, b):                             # SaturatingRoundingDoublingHighMul
    if a == -2**31 and b == -2**31: return 2**31 - 1
    ab = a * b
    nudge = (1 << 30) if ab >= 0 else (1 - (1 << 30))
    return (2 * ab + nudge) >> 31

def rdbpot(x, exp):                          # RoundingDivideByPOT
    if exp == 0: return x
    mask = (1 << exp) - 1
    rem, thr = x & mask, (mask >> 1) + (1 if x < 0 else 0)
    return (x >> exp) + (1 if rem > thr else 0)

def mbqm(acc, M0q, shift):                   # MultiplyByQuantizedMultiplier
    if shift > 0: return srdhm(acc << shift, M0q)
    return rdbpot(srdhm(acc, M0q), -shift)

def requant(acc, bias, M0q, shift, out_zp):  # komplette INT8-Schicht-Ausgabe
    y = mbqm(acc + bias, M0q, shift) + out_zp
    return max(-128, min(127, y))
```

These five functions are the hinge of the entire volume: they are **bit-for-bit** identical to
`npu_requant.v` (hardware) and to the TFLite reference. Every fuzz run from
[T5](T5-npu-treiber-cosim.md) checks precisely this equality.

## KT1.6 – Build & check (commands)

```bash
# NPU-Einheiten simulieren (iverilog):
cd kern_mit_neuraler_CPU && ./run_npu_tests.sh         # MAC/Requant/MMIO/SoC-Benches

# End-zu-End-Co-Simulation (echter Kern + NPU, gegen numpy):
./run_mlp_cosim.sh        # 2-Schicht-MLP
./run_conv_cosim.sh       # Multichannel-Conv (im2col)
./run_cnn_cosim.sh        # ganzes CNN (Conv→ReLU→Pool→Conv→ReLU→FC→Argmax)

# Fuzzing (viele Zufallsnetze):
./run_mlp_fuzz.sh   ./run_conv_fuzz.sh   ./run_cnn_fuzz.sh

# Monitor-Board bauen + flashen (bare-metal npu?/npu!):
cd ../06_eigener_kern_doppelter_takt && ./build_npu_mon.sh
openFPGALoader -b tangnano20k soc_npu_board.fs

# IDE / Quant-Header aus .tflite:
cd ../kern_mit_neuraler_CPU/npu_studio
python3 quantize.py model.tflite npu_model.h
python3 npu_studio.py
```

> 🦣 **The lesson of this appendix.** The whole accelerator fits on a few pages of code: a
> MAC adder tree, a requant chain, a register file with FSM, a lean driver and
> five Python functions that connect hardware and TensorFlow Lite. Whoever understands these listings
> has the entire path from the neural network down into the DSP blocks of the FPGA in their
> own hands – and can walk it for their own model.
