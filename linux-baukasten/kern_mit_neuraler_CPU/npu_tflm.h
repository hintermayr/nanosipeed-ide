// npu_tflm.h – TFLite-Micro-OFFLOAD-Kernel fuer INT8-FULLY_CONNECTED auf dem NPU.
//
// Spiegelt die Signatur und Integer-Semantik von
//   tflite::reference_integer_ops::FullyConnected
// wider, lagert aber die MAC-Lawine (das Punktprodukt pro Ausgangsneuron) auf den
// NPU-Beschleuniger (npu.h) aus. So wird aus TFLite-Micros CPU-Referenzkernel ein
// NPU-Delegate, ohne die Bit-Genauigkeit zu verlieren.
//
// KERN-TRICK (input_offset-Faltung): TFLite-Micro rechnet pro Ausgang
//   acc = sum_d (input[d] + input_offset) * filter[d] + bias
// Der NPU rechnet nur das ROHE Punktprodukt sum_d input[d]*filter[d]. Wegen
//   sum_d (input[d] + input_offset)*filter[d] = sum_d input[d]*filter[d]
//                                               + input_offset * sum_d filter[d]
// faltet dieser Kernel den Term input_offset*sum(filter) EINMAL pro Kanal in einen
// effektiven Bias. Danach ist NPU-Dot + gemmlowp-Requant bit-identisch zu TFLite-Micro.
// (Gewichte sind symmetrisch quantisiert, filter_offset = 0 – wie bei TFLite INT8.)
//
// Requant selbst (acc -> *M0 -> >>shift -> +output_offset -> saturate) macht die
// NPU-Hardware (npu_requant.v); dieser Kernel setzt nur M0/shift/bias/zp je Kanal und
// legt danach den fused-activation-Clamp [act_min,act_max] drueber (ReLU etc.).

#ifndef NPU_TFLM_H
#define NPU_TFLM_H
#include <stdint.h>
#include "npu.h"

// Quant-Parameter einer FULLY_CONNECTED-Schicht (TFLite-Micro-Aequivalent).
typedef struct {
    int32_t input_offset;    // = -input_zero_point
    int32_t output_offset;   // = output_zero_point
    int32_t act_min;         // fused-activation-Untergrenze (INT8, >= -128)
    int32_t act_max;         // fused-activation-Obergrenze  (INT8, <= 127)
} npu_fc_params;

// INT8-FULLY_CONNECTED, NPU-beschleunigt. Per-channel output_multiplier/shift.
//   input  : in_depth INT8 (Vielfaches von 4)
//   filter : out_depth*in_depth INT8, zeilenweise (filter[oc*in_depth + d])
//   bias   : out_depth INT32 (Akkumulator-Skala), darf 0 sein
//   out_mult/out_shift : je out_depth (gemmlowp: M0 in [2^30,2^31), signed shift)
//   output : out_depth INT8
static inline void npu_fully_connected_int8(
        uintptr_t base, const npu_fc_params *p, int in_depth, int out_depth,
        const int8_t *input, const int8_t *filter, const int32_t *bias,
        const int32_t *out_mult, const int32_t *out_shift, int8_t *output) {
    for (int oc = 0; oc < out_depth; oc++) {
        const int8_t *w = filter + (int32_t)oc * in_depth;
        // input_offset * sum(filter[oc]) in effektiven Bias falten
        int32_t wsum = 0;
        for (int d = 0; d < in_depth; d++) wsum += w[d];
        int32_t eff_bias = bias[oc] + p->input_offset * wsum;

        npu_load_w(base, w, in_depth);
        npu_set_quant(base, out_mult[oc], out_shift[oc], eff_bias, p->output_offset);
        int8_t q = npu_run_a(base, input, in_depth);   // Dot + HW-Requant (sat INT8)

        // fused-activation-Clamp (TFLite-Micro: clamp nach +output_offset)
        int32_t v = q;
        if (v < p->act_min) v = p->act_min;
        if (v > p->act_max) v = p->act_max;
        output[oc] = (int8_t)v;
    }
}

#endif // NPU_TFLM_H
