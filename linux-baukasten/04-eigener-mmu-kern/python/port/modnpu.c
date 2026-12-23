// modnpu.c – MicroPython-Modul `npu`: steuert den INT8-NPU-Beschleuniger des SoC
// (MMIO @ 0x0200E000) direkt aus Python heraus. Bare-metal, daher Zugriff auf die
// physische Registerkarte ohne /dev/mem. Spiegelt npu.h / npu_mon.c.
//
// Python-API (alle Werte INT8/INT32, keine Floats – der SoC hat keine FPU):
//   import npu
//   npu.acc(a, w)                         -> INT32-Roh-Akkumulator (Summe a[i]*w[i])
//   npu.dot(a, w, shift=0, relu=0)        -> INT8 (einfacher Shift-Pfad)
//   npu.cell(a, w, m0, shift, bias=0, zp=0) -> INT8 (TFLite/gemmlowp-Requant-Pfad)
//   npu.selftest()                        -> True/False (A=[1,2,3,4],W=[1,1,1,1] -> 10)
//
// a, w sind Listen/Tupel von Ganzzahlen (-128..127). Die Länge wird intern auf ein
// Vielfaches von 4 mit Nullen aufgefüllt (die NPU packt 4 INT8 pro Wort).
#include <stdint.h>
#include "py/runtime.h"
#include "py/obj.h"

// Registerbasis: bare-metal zeigt direkt auf die physische MMIO-Adresse; unter
// Linux (NPU_USE_DEVMEM) liegt die per /dev/mem gemappte virtuelle Basis in
// npu_mmio_base (gesetzt von main_linux.c). Sonst identischer Code.
#ifdef NPU_USE_DEVMEM
extern volatile uint8_t *npu_mmio_base;
#define NPU_REG(o)   (*(volatile uint32_t *)(npu_mmio_base + (o)))
#else
#define NPU_BASE     0x0200E000u
#define NPU_REG(o)   (*(volatile uint32_t *)(NPU_BASE + (o)))
#endif
#define NPU_CTRL     0x00u
#define NPU_STATUS   0x04u
#define NPU_NCHUNK   0x08u
#define NPU_CFG      0x0Cu
#define NPU_RESULT   0x10u
#define NPU_ACC      0x14u
#define NPU_IRQACK   0x18u
#define NPU_RESULT_RQ 0x1Cu
#define NPU_M0       0x20u
#define NPU_BIAS     0x24u
#define NPU_OUT_ZP   0x28u
#define NPU_RQSHIFT  0x2Cu
#define NPU_NBATCH   0x30u
#define NPU_A        0x100u
#define NPU_W        0x200u
#define NPU_DEPTH    64u              // max. Chunks (= 256 INT8-Elemente)

// --- A/W-Scratchpads aus zwei Python-Sequenzen füllen; gibt die Chunk-Zahl zurück ---
static unsigned load_aw(mp_obj_t a_obj, mp_obj_t w_obj) {
    size_t alen, wlen;
    mp_obj_t *aitems, *witems;
    mp_obj_get_array(a_obj, &alen, &aitems);
    mp_obj_get_array(w_obj, &wlen, &witems);
    if (alen != wlen) {
        mp_raise_ValueError(MP_ERROR_TEXT("a und w muessen gleich lang sein"));
    }
    if (alen == 0) {
        mp_raise_ValueError(MP_ERROR_TEXT("leere Vektoren"));
    }
    unsigned nch = (unsigned)((alen + 3) / 4);          // auf 4 aufrunden
    if (nch > NPU_DEPTH) {
        mp_raise_ValueError(MP_ERROR_TEXT("Vektor zu lang (max 256 Elemente)"));
    }
    for (unsigned i = 0; i < nch; i++) {
        uint32_t aw = 0, ww = 0;
        for (unsigned l = 0; l < 4; l++) {
            unsigned idx = i * 4 + l;
            int av = 0, wv = 0;
            if (idx < alen) { av = mp_obj_get_int(aitems[idx]); wv = mp_obj_get_int(witems[idx]); }
            aw |= ((uint32_t)(av & 0xFF)) << (l * 8);
            ww |= ((uint32_t)(wv & 0xFF)) << (l * 8);
        }
        NPU_REG(NPU_A + i * 4) = aw;
        NPU_REG(NPU_W + i * 4) = ww;
    }
    return nch;
}

// --- eine Zelle rechnen (Shift-Pfad-CFG); danach halten ACC/RESULT/RESULT_RQ den Wert ---
static void run_cell(unsigned nch, int shift, int relu) {
    NPU_REG(NPU_NCHUNK) = nch;
    NPU_REG(NPU_CFG)    = ((uint32_t)shift & 0x1Fu) | (relu ? 0x100u : 0u);
    NPU_REG(NPU_NBATCH) = 1u;
    NPU_REG(NPU_CTRL)   = 1u;                         // start
    unsigned g = 0;
    while (!(NPU_REG(NPU_STATUS) & 0x2u)) { if (++g > 2000000u) break; }   // done
    NPU_REG(NPU_IRQACK) = 1u;
}

// npu.acc(a, w) -> INT32-Roh-Akkumulator
static mp_obj_t npu_acc(mp_obj_t a_obj, mp_obj_t w_obj) {
    unsigned nch = load_aw(a_obj, w_obj);
    run_cell(nch, 0, 0);
    return mp_obj_new_int((int32_t)NPU_REG(NPU_ACC));
}
static MP_DEFINE_CONST_FUN_OBJ_2(npu_acc_obj, npu_acc);

// npu.dot(a, w, shift=0, relu=0) -> INT8 (Shift-Pfad)
static mp_obj_t npu_dot(size_t n_args, const mp_obj_t *args) {
    unsigned nch = load_aw(args[0], args[1]);
    int shift = (n_args > 2) ? mp_obj_get_int(args[2]) : 0;
    int relu  = (n_args > 3) ? mp_obj_get_int(args[3]) : 0;
    run_cell(nch, shift, relu);
    return mp_obj_new_int((int32_t)NPU_REG(NPU_RESULT));   // vorzeichenerweiterter INT8
}
static MP_DEFINE_CONST_FUN_OBJ_VAR_BETWEEN(npu_dot_obj, 2, 4, npu_dot);

// npu.cell(a, w, m0, shift, bias=0, zp=0) -> INT8 (gemmlowp-Requant-Pfad)
static mp_obj_t npu_cell(size_t n_args, const mp_obj_t *args) {
    unsigned nch = load_aw(args[0], args[1]);
    run_cell(nch, 0, 0);                                   // ACC latchen
    NPU_REG(NPU_M0)      = (uint32_t)mp_obj_get_int(args[2]);
    NPU_REG(NPU_RQSHIFT) = (uint32_t)mp_obj_get_int(args[3]);
    NPU_REG(NPU_BIAS)    = (uint32_t)((n_args > 4) ? mp_obj_get_int(args[4]) : 0);
    NPU_REG(NPU_OUT_ZP)  = (uint32_t)((n_args > 5) ? mp_obj_get_int(args[5]) : 0);
    return mp_obj_new_int((int32_t)NPU_REG(NPU_RESULT_RQ));
}
static MP_DEFINE_CONST_FUN_OBJ_VAR_BETWEEN(npu_cell_obj, 4, 6, npu_cell);

// npu.selftest() -> True/False
static mp_obj_t npu_selftest(void) {
    NPU_REG(NPU_A)      = 0x04030201u;    // pack4(1,2,3,4)
    NPU_REG(NPU_W)      = 0x01010101u;    // pack4(1,1,1,1)
    run_cell(1u, 0, 0);
    int acc = (int32_t)NPU_REG(NPU_ACC);
    int res = (int32_t)NPU_REG(NPU_RESULT);
    return mp_obj_new_bool(acc == 10 && res == 10);
}
static MP_DEFINE_CONST_FUN_OBJ_0(npu_selftest_obj, npu_selftest);

static const mp_rom_map_elem_t npu_module_globals_table[] = {
    { MP_ROM_QSTR(MP_QSTR___name__), MP_ROM_QSTR(MP_QSTR_npu) },
    { MP_ROM_QSTR(MP_QSTR_acc),      MP_ROM_PTR(&npu_acc_obj) },
    { MP_ROM_QSTR(MP_QSTR_dot),      MP_ROM_PTR(&npu_dot_obj) },
    { MP_ROM_QSTR(MP_QSTR_cell),     MP_ROM_PTR(&npu_cell_obj) },
    { MP_ROM_QSTR(MP_QSTR_selftest), MP_ROM_PTR(&npu_selftest_obj) },
};
static MP_DEFINE_CONST_DICT(npu_module_globals, npu_module_globals_table);

const mp_obj_module_t npu_user_cmodule = {
    .base = { &mp_type_module },
    .globals = (mp_obj_dict_t *)&npu_module_globals,
};
MP_REGISTER_MODULE(MP_QSTR_npu, npu_user_cmodule);
