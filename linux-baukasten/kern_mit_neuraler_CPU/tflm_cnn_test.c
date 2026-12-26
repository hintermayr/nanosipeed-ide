// tflm_cnn_test.c – End-zu-Ende-CNN ueber die TFLite-Micro-OFFLOAD-OPERATOREN (P4b-
// Capstone): ein komplettes winziges INT8-CNN (Conv->ReLU->MaxPool->Conv->ReLU->FC->
// Argmax) laeuft durch den ECHTEN Pipeline-Kern, wobei die MAC-lastigen Conv/FC ueber
// npu_conv_per_channel_int8()/npu_fully_connected_int8() aus npu_tflm.h auf den NPU
// ausgelagert werden – genau wie ein TFLite-Micro-Interpreter den Graphen faehrt.
// FNV-1a-32 ueber ALLE Schichtausgaben, (klasse<<28 | checksum) -> Konsole (0x02008000).
#include "npu.h"
#include "npu_tflm.h"
#include "tflm_cnn_data.h"

#define CON (*(volatile uint32_t *)0x02008000u)

static uint32_t fnv(uint32_t cs, const int8_t *v, int n) {
    for (int i = 0; i < n; i++) cs = (cs ^ (uint32_t)(uint8_t)v[i]) * 16777619u;
    return cs;
}

int main(void) {
    static int8_t c1[TCN_C1H * TCN_C1W * TCN_C1O];
    static int8_t pl[TCN_PH  * TCN_PW  * TCN_C1O];
    static int8_t c2[TCN_C2H * TCN_C2W * TCN_C2O];
    int8_t logits[TCN_NCLS];
    int8_t patch[TCN_L2];                       // groesster im2col-Patch

    // Conv1 (asymmetrische Eingabe, per-channel Mult, fused ReLU)
    npu_fc_params pc1 = { TCN_IN_OFF, TCN_ZP1, TCN_A1MIN, 127 };
    npu_conv_per_channel_int8(NPU_BASE, &pc1, TCN_IH, TCN_IW, TCN_IC,
                              TCN_C1F, TCN_C1F, TCN_C1O, 1,
                              tcn_in, &tcn_w1[0][0], tcn_b1, tcn_m1, tcn_s1, patch, c1);

    // MaxPool 2x2 s2 (CPU), HWC
    for (int c = 0; c < TCN_C1O; c++)
        for (int oy = 0; oy < TCN_PH; oy++)
            for (int ox = 0; ox < TCN_PW; ox++) {
                int8_t m = -128;
                for (int dy = 0; dy < TCN_P; dy++)
                    for (int dx = 0; dx < TCN_P; dx++) {
                        int8_t v = c1[((oy*TCN_P + dy)*TCN_C1W + (ox*TCN_P + dx))*TCN_C1O + c];
                        if (v > m) m = v;
                    }
                pl[(oy*TCN_PW + ox)*TCN_C1O + c] = m;
            }

    // Conv2 (Eingabe-Offset = -ZP1, per-channel Mult, fused ReLU)
    npu_fc_params pc2 = { -TCN_ZP1, TCN_ZP2, TCN_A2MIN, 127 };
    npu_conv_per_channel_int8(NPU_BASE, &pc2, TCN_PH, TCN_PW, TCN_C1O,
                              TCN_C2F, TCN_C2F, TCN_C2O, 1,
                              pl, &tcn_w2[0][0], tcn_b2, tcn_m2, tcn_s2, patch, c2);

    // Flatten (c2 ist bereits HWC = TCN_FLAT) -> FC 16->4 (Eingabe-Offset = -ZP2)
    npu_fc_params pf = { -TCN_ZP2, TCN_ZPF, -128, 127 };
    npu_fully_connected_int8(NPU_BASE, &pf, TCN_FLAT, TCN_NCLS,
                             c2, &tcn_wf[0][0], tcn_bf, tcn_mf, tcn_sf, logits);

    int cls = 0;
    for (int i = 1; i < TCN_NCLS; i++) if (logits[i] > logits[cls]) cls = i;

    // FNV ueber alle Schichten in gen-Reihenfolge (c1, pool, c2, logits)
    uint32_t cs = 2166136261u;
    cs = fnv(cs, c1, TCN_C1H*TCN_C1W*TCN_C1O);
    cs = fnv(cs, pl, TCN_PH*TCN_PW*TCN_C1O);
    cs = fnv(cs, c2, TCN_C2H*TCN_C2W*TCN_C2O);
    cs = fnv(cs, logits, TCN_NCLS);

    CON = ((uint32_t)(cls & 0xF) << 28) | (cs & 0x0FFFFFFFu);
    for (;;) { }
    return 0;
}
