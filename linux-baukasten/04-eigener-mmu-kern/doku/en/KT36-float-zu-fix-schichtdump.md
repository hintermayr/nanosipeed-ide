# KT36 – From Float to Fixed: a Complete Layer Dump Side by Side

To close out the quant appendices, a direct comparison: the same small Dense layer once in
`float32` (as during training), once in INT8 (as on the NPU) – every number side by side. This way
you see with your own eyes that INT8 does not deliver a "different" result, but the same one,
rounded.

## KT36.1 – The layer

A Dense layer, 3 inputs → 2 outputs, ReLU:

```
float-Gewichte W = [[ 0.50, −0.25,  1.00],     float-Bias b = [ 0.10, −0.20]
                    [−1.00,  0.75,  0.25]]
float-Eingabe x = [1.0, 2.0, −1.0]
```

## KT36.2 – The float path (reference)

```
Neuron 0: z0 = 0.50·1 + (−0.25)·2 + 1.00·(−1) + 0.10 = 0.50 − 0.50 − 1.00 + 0.10 = −0.90
          a0 = ReLU(−0.90) = 0.00
Neuron 1: z1 = −1.00·1 + 0.75·2 + 0.25·(−1) + (−0.20) = −1.00 + 1.50 − 0.25 − 0.20 = 0.05
          a1 = ReLU(0.05) = 0.05
float-Ausgabe a = [0.00, 0.05]
```

## KT36.3 – The INT8 path (NPU)

Quant parameters (per-tensor, simplified): `S_in=0.0157 Z_in=−64`, `S_w=0.0079 Z_w=0`,
`S_out=0.0079 Z_out=0`.

**Quantize the input:**
```
q_in = round(x/S_in) + Z_in = round([63.7, 127.4, −63.7]) + (−64) = [0, 63, −128]
```

**Quantize the weights (`Z_w=0`):**
```
q_w = round(W/S_w) = [[63, −32, 127], [−127, 95, 32]]
```

**Accumulate (`acc = Σ q_w·(q_in − Z_in)`):**
```
Neuron 0: 63·(0+64) + (−32)·(63+64) + 127·(−128+64)
        = 63·64 + (−32)·127 + 127·(−64)
        = 4032 − 4064 − 8128 = −8160
Neuron 1: −127·64 + 95·127 + 32·(−64)
        = −8128 + 12065 − 2048 = 1889
```

**Bias (in scale `S_in·S_w = 0.000124`):**
```
BIAS0 = round(0.10/0.000124) = 806 ;  BIAS1 = round(−0.20/0.000124) = −1613
acc0 + BIAS0 = −8160 + 806 = −7354
acc1 + BIAS1 =  1889 − 1613 =   276
```

**Requant (`M = (S_in·S_w)/S_out = 0.000124/0.0079 = 0.0157`):**
```
quantize_multiplier(0.0157): frac≈0.8028, exp=−6 → M0q≈1724134840, shift=−6
Neuron 0: mbqm(−7354, M0q, −6) ≈ round(−7354·0.0157) = round(−115.5) = −115
Neuron 1: mbqm(  276, M0q, −6) ≈ round(  276·0.0157) = round(  4.33) =    4
```

**+Z_out, ReLU, clamp:**
```
Neuron 0: −115 + 0 = −115  → ReLU: < 0 → 0
Neuron 1:    4 + 0 =    4  → ReLU: bleibt 4
INT8-Ausgabe q_out = [0, 4]
```

## KT36.4 – Side by side

```
          float  →  zurück aus INT8 (S_out·q_out)
Neuron 0:  0.00       0.0079·0 = 0.000      ✔ identisch
Neuron 1:  0.05       0.0079·4 = 0.0316     ✔ bit-nah (Rundung)
```

Neuron 0 hits exactly (ReLU makes both 0). Neuron 1 lands at `0.0316` instead of `0.05` – a
narrow step off, the quantization error ([T2.2](T2-tflite-int8-quantisierung.md)). Over
a whole network such deviations average out; the recognized class stays the same
([KT33](KT33-konfusionsmatrix-analyse.md)).

## KT36.5 – What you see

| Stage | float | INT8 |
|---|---|---|
| Input | `[1.0, 2.0, −1.0]` | `[0, 63, −128]` |
| Accumulator | `z0=−0.90, z1=0.05` | `acc0=−8160, acc1=1889` (different scale!) |
| +Bias | in float | `+806 / −1613` (scale `S_in·S_w`) |
| Requant | — (float computes directly) | `×M, >>shift` → `−115 / 4` |
| ReLU+output | `[0.00, 0.05]` | `[0, 4]` → corresp. `[0.0, 0.0316]` |

The INT8 path has more steps (quantizing, requantizing), but **no** step is
floating point – everything is integer multiplication, addition, shift. That is exactly what the NPU
can do, and exactly the reason why it may be so small.

> 🦣 **The lesson of this appendix.** Laid side by side, quantization loses its
> terror: the INT8 path delivers the same answer as float, only over integers and with
> half a step of rounding. More steps, no floating point – the ideal trade for a small
> piece of hardware.
