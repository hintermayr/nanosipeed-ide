// conv_test.c – rechnet eine kleine INT8-2D-Faltung (mehrkanalig, 'valid', stride 1)
// auf der NPU: pro Ausgabepixel/-kanal ein im2col-Patch -> npu_cell() (Dot-Produkt +
// TFLite-Requant pro Ausgabekanal). Ueber alle Ausgabe-INT8 wird eine FNV-1a-32-
// Pruefsumme gebildet und an die Konsole (0x02008000) geschrieben -> die Testbench
// prueft sie gegen die numpy-Referenz aus gen_conv.py. Zeigt: die NPU traegt die
// dominante CNN-Operation (Faltung) rein per Treiber-Orchestrierung, ohne HW-Aenderung.
// Boot ab Adresse 0 (crt0.S, setzt gp + sp).
#include "npu.h"
#include "conv_data.h"

#define CON (*(volatile uint32_t *)0x02008000u)

static inline int8_t in_at(int y, int x, int c) {
    return conv_in[(y * CONV_IW + x) * CONV_IC + c];
}

int main(void) {
    uint32_t cs = 2166136261u;                 // FNV-1a-32 Offset-Basis
    int8_t patch[CONV_L];

    for (int oc = 0; oc < CONV_OC; oc++) {
        for (int oy = 0; oy < CONV_OH; oy++) {
            for (int ox = 0; ox < CONV_OW; ox++) {
                int k = 0;                      // im2col: Patch in Reihenfolge (fy,fx,ic)
                for (int fy = 0; fy < CONV_FH; fy++)
                    for (int fx = 0; fx < CONV_FW; fx++)
                        for (int ic = 0; ic < CONV_IC; ic++)
                            patch[k++] = in_at(oy + fy, ox + fx, ic);

                int8_t q = npu_cell(NPU_BASE, patch, conv_w[oc], CONV_L,
                                    conv_m0[oc], conv_shift[oc], conv_bias[oc], conv_zp[oc]);
                cs = (cs ^ (uint32_t)(uint8_t)q) * 16777619u;   // FNV-1a-32
            }
        }
    }

    CON = cs;
    for (;;) { }
    return 0;
}
