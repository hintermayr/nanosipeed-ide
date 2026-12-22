// mlp_test.c – rechnet ein kleines zweischichtiges INT8-MLP (8 -> 4 ReLU -> 2) auf
// der NPU: pro Neuron ein npu_cell()-Aufruf (Dot-Produkt + TFLite-Requantisierung)
// aus dem echten C-Treiber npu.h. Zwischen den Schichten ReLU (max(0,q), zero_point
// = 0). Packt die 2 Ausgabe-INT8 in ein Wort und schreibt es an die Konsole
// (0x02008000) -> die Testbench prueft es gegen die numpy-Referenz aus gen_mlp.py.
// Boot ab Adresse 0 (crt0.S). Zeigt echte MEHRSCHICHTIGE Inferenz auf Kern+NPU.
#include "npu.h"
#include "mlp_data.h"

#define CON (*(volatile uint32_t *)0x02008000u)

int main(void) {
    int8_t hidden[MLP_N1];

    // Schicht 1: 8 -> 4, ReLU (eigene Quant-Parameter)
    for (int n = 0; n < MLP_N1; n++) {
        int8_t q = npu_cell(NPU_BASE, mlp_in, mlp_w1[n], MLP_IN_LEN,
                            MLP_M0_1, MLP_SHIFT_1, mlp_b1[n], MLP_ZP_1);
#if MLP_RELU1
        if (q < MLP_ZP_1) q = MLP_ZP_1;   // ReLU-Untergrenze = Zero-Point
#endif
        hidden[n] = q;
    }

    // Schicht 2: 4 -> 2 (ohne Aktivierung, eigene Quant-Parameter)
    uint32_t packed = 0;
    for (int m = 0; m < MLP_N2; m++) {
        int8_t q = npu_cell(NPU_BASE, hidden, mlp_w2[m], MLP_N1,
                            MLP_M0_2, MLP_SHIFT_2, mlp_b2[m], MLP_ZP_2);
        packed |= ((uint32_t)(uint8_t)q) << (8 * m);
    }

    CON = packed;
    for (;;) { }
    return 0;
}
