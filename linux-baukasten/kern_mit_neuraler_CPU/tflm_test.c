// tflm_test.c – TFLite-Micro-OFFLOAD-Co-Simulation (P4b, Software): rechnet ein
// zweischichtiges INT8-Modell (16 -> 8 ReLU -> 4) ueber den NPU-Offload-Kernel
// npu_fully_connected_int8() aus npu_tflm.h durch den ECHTEN Pipeline-Kern. Die
// Schichten haben ASYMMETRISCHE Eingabe (input_offset != 0) und PER-CHANNEL
// Multiplizierer – genau die Faelle echter TFLite-Modelle. Packt (klasse<<28 |
// FNV-1a-32 ueber beide Schichtausgaben) und schreibt es an die Konsole
// (0x02008000); die Testbench prueft gegen die numpy-Referenz aus gen_tflm.py.
#include "npu.h"
#include "npu_tflm.h"
#include "tflm_data.h"

#define CON (*(volatile uint32_t *)0x02008000u)

static uint32_t fnv_update(uint32_t cs, const int8_t *v, int n) {
    for (int i = 0; i < n; i++)
        cs = (cs ^ (uint32_t)(uint8_t)v[i]) * 16777619u;
    return cs;
}

int main(void) {
    int8_t hidden[TFLM_N1];
    int8_t logits[TFLM_N2];

    // Schicht 1: 16 -> 8, fused ReLU, asymmetrische Eingabe, per-channel Mult
    npu_fc_params p1 = { TFLM_IN_OFF1, TFLM_ZP1, TFLM_ACT_MIN1, TFLM_ACT_MAX1 };
    npu_fully_connected_int8(NPU_BASE, &p1, TFLM_IN, TFLM_N1,
                             tflm_in, &tflm_w1[0][0], tflm_b1,
                             tflm_m1, tflm_s1, hidden);

    // Schicht 2: 8 -> 4, keine Aktivierung, Eingabe-Offset = -ZP1, per-channel Mult
    npu_fc_params p2 = { TFLM_IN_OFF2, TFLM_ZP2, TFLM_ACT_MIN2, TFLM_ACT_MAX2 };
    npu_fully_connected_int8(NPU_BASE, &p2, TFLM_N1, TFLM_N2,
                             hidden, &tflm_w2[0][0], tflm_b2,
                             tflm_m2, tflm_s2, logits);

    // Argmax ueber die Logits
    int cls = 0;
    for (int i = 1; i < TFLM_N2; i++)
        if (logits[i] > logits[cls]) cls = i;

    // FNV-1a-32 ueber beide Schichtausgaben (wie gen_tflm.py)
    uint32_t cs = 2166136261u;
    cs = fnv_update(cs, hidden, TFLM_N1);
    cs = fnv_update(cs, logits, TFLM_N2);

    CON = ((uint32_t)(cls & 0xF) << 28) | (cs & 0x0FFFFFFFu);
    for (;;) { }
    return 0;
}
