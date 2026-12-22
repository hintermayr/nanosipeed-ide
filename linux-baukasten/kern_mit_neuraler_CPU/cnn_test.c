// cnn_test.c – End-zu-Ende-Inferenz eines kompletten winzigen INT8-CNN auf Kern+NPU:
//     8x8x1 -> Conv1(2x2,x4)+ReLU -> MaxPool2x2 -> Conv2(2x2,x4)+ReLU
//           -> Flatten(16) -> FC(16->4) -> Argmax -> Klasse 0..3
// Die MAC-lastigen Conv-/FC-Schichten laufen auf der NPU (pro Ausgabe ein npu_cell:
// im2col-Patch -> Dot + TFLite-Requant); ReLU/MaxPool/Flatten/Argmax macht der Kern.
// Ausgabe an die Konsole (0x02008000): (klasse<<28) | (FNV-1a-32-Pruefsumme ueber ALLE
// Schichtausgaben & 0x0FFFFFFF). Die Testbench prueft es gegen die numpy-Referenz aus
// gen_cnn.py. Alle Feature-Maps im HWC-Flachlayout. Boot ab Adresse 0 (crt0.S: gp+sp).
#include "npu.h"
#include "cnn_data.h"

#define CON (*(volatile uint32_t *)0x02008000u)

static uint32_t cs;                         // FNV-1a-32, laufend ueber alle Schichten
#ifdef NO_CHECKSUM
static inline void fnv(int8_t q) { (void)q; }   // Profiling: Pruefsumme (test-only) aus
#else
static inline void fnv(int8_t q) { cs = (cs ^ (uint32_t)(uint8_t)q) * 16777619u; }
#endif

// Eine Conv-Schicht (valid, stride1) mit ReLU; Ein-/Ausgabe HWC-flach.
// L = F*F*IC (Punktproduktlaenge). Schreibt Ausgabe nach out, zaehlt in die Pruefsumme.
static void conv_relu(const int8_t *in, int IH, int IW, int IC,
                      const int8_t *W, const int32_t *B, int O, int F, int L,
                      int32_t m0, int sh, int zp, int8_t *out)
{
    int OH = IH - F + 1, OW = IW - F + 1;
    int NP = OH * OW;                       // Patches je Ausgabekanal (= eine Batch)
    static int8_t abuf[256];                // alle Patches eines Kanals: NP*L <= DEPTH*4
    static int8_t rbuf[64];                 // NP requantisierte Ergebnisse
    for (int oc = 0; oc < O; oc++) {
        // Schicht-/Kanal-konstante Register NUR EINMAL pro Ausgabekanal schreiben:
        npu_load_w(NPU_BASE, &W[oc * L], L);        // Gewichte + NCHUNK
        npu_set_quant(NPU_BASE, m0, sh, B[oc], zp); // M0/Shift/Bias/ZP
        // im2col mit Strength-Reduction: eine Filterzeile (FW*IC Elemente) liegt im
        // Feature-Map-Speicher KONTIGUIERLICH -> als Lauf kopieren statt pro Element
        // eine Multiplikations-Index-Rechnung. rowstride/colstride sind inkrementell.
        int rowstride = IW * IC;                    // Zeilenschritt in der Feature-Map
        int run = F * IC;                           // kontiguierliche Bytes je Filterzeile
        int k = 0;
        for (int oy = 0; oy < OH; oy++) {
            const int8_t *orow = in + oy * rowstride;   // Zeilenanfang (1 Mult je oy)
            const int8_t *col  = orow;                  // wandert je ox um IC weiter
            for (int ox = 0; ox < OW; ox++) {
                const int8_t *r = col;                  // oberste Filterzeile
                for (int fy = 0; fy < F; fy++) {
                    for (int j = 0; j < run; j++) abuf[k++] = r[j];
                    r += rowstride;                     // nächste Filterzeile (kein Mult)
                }
                col += IC;                              // nächste Ausgabespalte (kein Mult)
            }
        }
        npu_run_batch(NPU_BASE, abuf, NP, L, rbuf); // ganzer Kanal in EINEM start+poll
        for (int i = 0; i < NP; i++) {              // ReLU + ins HWC-Ausgabelayout
            int8_t q = rbuf[i];
            if (q < zp) q = zp;
            out[i * O + oc] = q;                    // i = oy*OW+ox (Zeilen-Major)
        }
    }
}

// MaxPool p x p, stride p, pro Kanal; HWC-flach.
static void maxpool(const int8_t *in, int IH, int IW, int C, int p, int8_t *out)
{
    int OH = IH / p, OW = IW / p;
    for (int c = 0; c < C; c++)
        for (int oy = 0; oy < OH; oy++)
            for (int ox = 0; ox < OW; ox++) {
                int8_t m = -128;
                for (int dy = 0; dy < p; dy++)
                    for (int dx = 0; dx < p; dx++) {
                        int8_t v = in[((oy * p + dy) * IW + (ox * p + dx)) * C + c];
                        if (v > m) m = v;
                    }
                out[(oy * OW + ox) * C + c] = m;
            }
}

int main(void)
{
    static int8_t c1[CNN_C1H * CNN_C1W * CNN_C1O];
    static int8_t pl[CNN_PH  * CNN_PW  * CNN_C1O];
    static int8_t c2[CNN_C2H * CNN_C2W * CNN_C2O];

    cs = 2166136261u;

    // --- Conv1 + ReLU ---
    conv_relu(cnn_in, CNN_IH, CNN_IW, CNN_IC, (const int8_t *)cnn_w1, cnn_b1,
              CNN_C1O, CNN_C1F, CNN_L1, CNN_C1_M0, CNN_C1_SH, CNN_C1_ZP, c1);
    for (int i = 0; i < CNN_C1H * CNN_C1W * CNN_C1O; i++) fnv(c1[i]);

    // --- MaxPool ---
    maxpool(c1, CNN_C1H, CNN_C1W, CNN_C1O, CNN_P, pl);
    for (int i = 0; i < CNN_PH * CNN_PW * CNN_C1O; i++) fnv(pl[i]);

    // --- Conv2 + ReLU ---
    conv_relu(pl, CNN_PH, CNN_PW, CNN_C1O, (const int8_t *)cnn_w2, cnn_b2,
              CNN_C2O, CNN_C2F, CNN_L2, CNN_C2_M0, CNN_C2_SH, CNN_C2_ZP, c2);
    for (int i = 0; i < CNN_C2H * CNN_C2W * CNN_C2O; i++) fnv(c2[i]);

    // --- Flatten (c2 ist bereits HWC-flach = FLAT) + FC 16->NCLS + Argmax ---
    int8_t  logit[CNN_NCLS];
    int best = 0;
    for (int o = 0; o < CNN_NCLS; o++) {
        int8_t q = npu_cell(NPU_BASE, c2, &cnn_wf[o][0], CNN_FLAT,
                            CNN_FC_M0, CNN_FC_SH, cnn_bf[o], CNN_FC_ZP);
        logit[o] = q;
        fnv(q);
        if (q > logit[best]) best = o;
    }

    CON = ((uint32_t)(best & 0xF) << 28) | (cs & 0x0FFFFFFFu);
    for (;;) { }
    return 0;
}
