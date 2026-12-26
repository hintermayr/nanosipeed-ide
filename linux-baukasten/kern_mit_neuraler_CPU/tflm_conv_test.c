// tflm_conv_test.c – TFLite-Micro-OFFLOAD-Co-Sim fuer INT8-CONV_2D (P4b, Software):
// rechnet eine mehrkanalige Faltung (asymmetrische Eingabe + per-channel Mult + fused
// ReLU) ueber den NPU-Offload-Kernel npu_conv_per_channel_int8() durch den ECHTEN
// Pipeline-Kern. FNV-1a-32 ueber alle Ausgaben -> Konsole (0x02008000); die Testbench
// prueft gegen die numpy-TFLite-Referenz aus gen_tflm_conv.py.
#include "npu.h"
#include "npu_tflm.h"
#include "tflm_conv_data.h"

#define CON (*(volatile uint32_t *)0x02008000u)

int main(void) {
    static int8_t out[TCV_OH * TCV_OW * TCV_OC];
    int8_t patch[TCV_L];

    npu_fc_params p = { TCV_IN_OFF, TCV_OUT_ZP, TCV_ACT_MIN, TCV_ACT_MAX };
    npu_conv_per_channel_int8(NPU_BASE, &p,
                              TCV_IH, TCV_IW, TCV_IC, TCV_FH, TCV_FW, TCV_OC, TCV_STRIDE,
                              tcv_in, &tcv_w[0][0], tcv_bias, tcv_m0, tcv_shift,
                              patch, out);

    // FNV-1a-32 in derselben Reihenfolge wie gen_tflm_conv.py (oc, oy, ox)
    uint32_t cs = 2166136261u;
    for (int oc = 0; oc < TCV_OC; oc++)
        for (int oy = 0; oy < TCV_OH; oy++)
            for (int ox = 0; ox < TCV_OW; ox++)
                cs = (cs ^ (uint32_t)(uint8_t)out[(oy*TCV_OW + ox)*TCV_OC + oc]) * 16777619u;

    CON = cs;
    for (;;) { }
    return 0;
}
