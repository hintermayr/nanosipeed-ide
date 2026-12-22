// npu.h – portabler C-Treiber für den INT8-NPU-Beschleuniger (@ 0x0200E000).
//
// Funktioniert bare-metal (BASIS = 0x0200E000 direkt) ODER unter Linux (BASIS =
// per mmap(/dev/mem) gemappter Zeiger). Spiegelt exakt die in tb_npu_soc.v
// verifizierte Registerkarte wider. Rechnet ein INT8-Punktprodukt (= eine
// Conv-/FC-Ausgabezelle) auf der NPU; der Aufrufer orchestriert daraus eine Schicht.
//
// HINWEIS: Dieser Treiber ist korrekt-per-Konstruktion aus der (simulativ
// verifizierten) Registerkarte. Die Ausführung auf echtem RISC-V/Linux ist noch
// nicht hardware-validiert (P3-Board-Schritt bzw. CPU+NPU-Co-Simulation).

#ifndef NPU_H
#define NPU_H
#include <stdint.h>

#ifndef NPU_BASE
#define NPU_BASE 0x0200E000u          // bare-metal Standardadresse
#endif

// Registeroffsets (Byte) relativ zur Basis
#define NPU_CTRL    0x00u             // W: bit0 = start
#define NPU_STATUS  0x04u             // R: bit0 busy, bit1 done
#define NPU_NCHUNK  0x08u             // RW: Anzahl 4er-Chunks (Vektorlänge = NCHUNK*4)
#define NPU_CFG     0x0Cu             // RW: [4:0] shift, [8] relu
#define NPU_RESULT  0x10u             // R: INT8-Ergebnis (einfacher Shift-Pfad)
#define NPU_ACC     0x14u             // R: voller INT32-Akkumulator
#define NPU_IRQACK  0x18u             // W: löscht done/irq
#define NPU_RESULT_RQ 0x1Cu           // R: INT8 aus TFLite/gemmlowp-Requant. von ACC
#define NPU_M0      0x20u             // RW: quantized multiplier ([2^30,2^31))
#define NPU_BIAS    0x24u             // RW: INT32-Bias (vor Requant. zu ACC addiert)
#define NPU_OUT_ZP  0x28u             // RW: Output-Zero-Point
#define NPU_RQSHIFT 0x2Cu             // RW: signed Exponent (>0 links, <=0 rechts)
#define NPU_NBATCH  0x30u            // RW: Zellen pro start (Default 1). NBATCH*NCHUNK<=DEPTH
#define NPU_A       0x100u            // A-Scratchpad (Wörter, je 4 INT8)
#define NPU_W       0x200u            // W-Scratchpad
#define NPU_R       0x300u            // R-Scratchpad: Batch-Ergebnisse (INT8, vorz.erw.)
#define NPU_DEPTH   64               // max. Chunks (= 256 INT8-Elemente)

static inline volatile uint32_t *npu_reg(uintptr_t base, uint32_t off) {
    return (volatile uint32_t *)(base + off);
}

// 4 signed INT8 in ein 32-Bit-Wort packen (Lane0 in Bits [7:0])
static inline uint32_t npu_pack4(const int8_t *p) {
    return ((uint32_t)(uint8_t)p[0])        | ((uint32_t)(uint8_t)p[1] << 8)
         | ((uint32_t)(uint8_t)p[2] << 16)  | ((uint32_t)(uint8_t)p[3] << 24);
}

// Punktprodukt a·w (len INT8, VIELFACHES VON 4, <= 256) mit Requantisierung:
//   q = sat_int8( relu ? max(0, acc>>shift) : acc>>shift )
// Rückgabe: quantisiertes INT8-Ergebnis. acc32 (falls != 0) erhält den rohen INT32.
static inline int8_t npu_dot(uintptr_t base, const int8_t *a, const int8_t *w,
                             int len, unsigned shift, int relu, int32_t *acc32) {
    int nch = len >> 2;                              // 4 Elemente pro Chunk
    for (int c = 0; c < nch; c++) {
        *npu_reg(base, NPU_A + (uint32_t)c*4) = npu_pack4(a + c*4);
        *npu_reg(base, NPU_W + (uint32_t)c*4) = npu_pack4(w + c*4);
    }
    *npu_reg(base, NPU_CFG)    = (shift & 0x1F) | (relu ? (1u << 8) : 0u);
    *npu_reg(base, NPU_NCHUNK) = (uint32_t)nch;
    *npu_reg(base, NPU_NBATCH) = 1u;                 // Einzelzelle (evtl. Batch-Rest löschen)
    *npu_reg(base, NPU_CTRL)   = 1u;                 // start
    while (!(*npu_reg(base, NPU_STATUS) & 0x2u)) { } // auf done pollen
    int32_t acc = (int32_t)*npu_reg(base, NPU_ACC);
    int8_t  q   = (int8_t)(*npu_reg(base, NPU_RESULT) & 0xFF);
    *npu_reg(base, NPU_IRQACK) = 1u;                 // done/irq quittieren
    if (acc32) *acc32 = acc;
    return q;
}

// Eine komplette INT8-Conv-/FC-Ausgabezelle: Punktprodukt a·w, dann TFLite/gemmlowp-
// Requantisierung (acc+bias, *m0, >>shift, +out_zp, sättigen auf INT8).
//   m0/shift = MultiplyByQuantizedMultiplier-Parameter des TFLite-Modells,
//   out_zp   = Output-Zero-Point, bias = INT32-Bias der Zelle.
static inline int8_t npu_cell(uintptr_t base, const int8_t *a, const int8_t *w,
                              int len, int32_t m0, int shift, int32_t bias, int out_zp) {
    int nch = len >> 2;
    for (int c = 0; c < nch; c++) {
        *npu_reg(base, NPU_A + (uint32_t)c*4) = npu_pack4(a + c*4);
        *npu_reg(base, NPU_W + (uint32_t)c*4) = npu_pack4(w + c*4);
    }
    *npu_reg(base, NPU_NCHUNK)  = (uint32_t)nch;
    *npu_reg(base, NPU_NBATCH)  = 1u;                // Einzelzelle (evtl. Batch-Rest löschen)
    *npu_reg(base, NPU_M0)      = (uint32_t)m0;
    *npu_reg(base, NPU_BIAS)    = (uint32_t)bias;
    *npu_reg(base, NPU_OUT_ZP)  = (uint32_t)out_zp;
    *npu_reg(base, NPU_RQSHIFT) = (uint32_t)shift;
    *npu_reg(base, NPU_CTRL)    = 1u;
    while (!(*npu_reg(base, NPU_STATUS) & 0x2u)) { }
    int8_t q = (int8_t)(*npu_reg(base, NPU_RESULT_RQ) & 0xFF);
    *npu_reg(base, NPU_IRQACK) = 1u;
    return q;
}

// ---------------------------------------------------------------------------------
// Geteilter ("fast path") Treiber: trennt die SCHICHT-KONSTANTEN Register (Gewichte,
// NCHUNK, M0/Shift/Bias/ZP) vom PRO-ZELLE wechselnden A-Scratchpad. In einer Conv-
// Schicht sind pro Ausgabekanal Gewichte UND Quant-Parameter konstant – nur der
// im2col-Patch A wechselt je Ausgabepixel. Diese drei Funktionen schreiben die
// konstanten Register nur EINMAL pro Kanal und je Pixel dann nur noch A + start +
// poll + Ergebnis. Das spart ~die Hälfte der MMIO-Transaktionen pro Zelle (der
// Flaschenhals laut Co-Sim-Messung), ohne HW-Änderung. Die NPU-Register halten ihren
// Wert zwischen zwei `start`, daher ist das bit-identisch zu wiederholtem npu_cell().

// Gewichte + Vektorlänge laden (einmal je Kanal/Filter). len = Vielfaches von 4, <=256.
static inline void npu_load_w(uintptr_t base, const int8_t *w, int len) {
    int nch = len >> 2;
    for (int c = 0; c < nch; c++)
        *npu_reg(base, NPU_W + (uint32_t)c*4) = npu_pack4(w + c*4);
    *npu_reg(base, NPU_NCHUNK) = (uint32_t)nch;
}

// Requant-Parameter setzen (einmal je Kanal/Filter).
static inline void npu_set_quant(uintptr_t base, int32_t m0, int shift,
                                 int32_t bias, int out_zp) {
    *npu_reg(base, NPU_M0)      = (uint32_t)m0;
    *npu_reg(base, NPU_BIAS)    = (uint32_t)bias;
    *npu_reg(base, NPU_OUT_ZP)  = (uint32_t)out_zp;
    *npu_reg(base, NPU_RQSHIFT) = (uint32_t)shift;
}

// Eine Zelle rechnen: nur A-Scratchpad schreiben, starten, auf done pollen, INT8 aus
// RESULT_RQ lesen, quittieren. Nutzt die zuvor per npu_load_w/npu_set_quant gesetzten
// konstanten Register. len MUSS zur vorherigen npu_load_w passen.
static inline int8_t npu_run_a(uintptr_t base, const int8_t *a, int len) {
    int nch = len >> 2;
    for (int c = 0; c < nch; c++)
        *npu_reg(base, NPU_A + (uint32_t)c*4) = npu_pack4(a + c*4);
    *npu_reg(base, NPU_NBATCH) = 1u;                 // Einzelzelle (evtl. Batch-Rest löschen)
    *npu_reg(base, NPU_CTRL) = 1u;
    while (!(*npu_reg(base, NPU_STATUS) & 0x2u)) { }
    int8_t q = (int8_t)(*npu_reg(base, NPU_RESULT_RQ) & 0xFF);
    *npu_reg(base, NPU_IRQACK) = 1u;
    return q;
}

// Batch: npatch Zellen in EINEM start. Alle teilen sich die zuvor per npu_load_w/
// npu_set_quant gesetzten Gewichte + Quant-Parameter (genau der Conv-Fall: ein Filter,
// viele im2col-Patches). a zeigt auf npatch Patches a je len INT8 (hintereinander);
// out[] bekommt die npatch requantisierten INT8. Bedingung: npatch*(len/4) <= NPU_DEPTH.
// Nur EIN start + EIN done-Poll statt npatch-mal -> spart den dominanten Overhead.
static inline void npu_run_batch(uintptr_t base, const int8_t *a, int npatch, int len,
                                 int8_t *out) {
    int nch = len >> 2;
    for (int p = 0; p < npatch; p++)                     // alle Patches ins A-Scratchpad
        for (int c = 0; c < nch; c++)
            *npu_reg(base, NPU_A + (uint32_t)(p * nch + c) * 4) = npu_pack4(a + p*len + c*4);
    *npu_reg(base, NPU_NBATCH) = (uint32_t)npatch;
    *npu_reg(base, NPU_CTRL)   = 1u;
    while (!(*npu_reg(base, NPU_STATUS) & 0x2u)) { }     // EIN Poll fuer den ganzen Batch
    for (int p = 0; p < npatch; p++)                     // Ergebnisse aus R-Scratchpad
        out[p] = (int8_t)(*npu_reg(base, NPU_R + (uint32_t)p * 4) & 0xFF);
    *npu_reg(base, NPU_IRQACK) = 1u;
}

#endif // NPU_H
