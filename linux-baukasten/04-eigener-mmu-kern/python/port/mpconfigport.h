// mpconfigport.h – MicroPython-Konfiguration für den eigenen RV32IMA-SoC
// (bare-metal, REPL über UART, Heap im 8-MB-SDRAM). Abgeleitet vom minimal-Port.
#include <stdint.h>

// Minimale Grundkonfiguration + Compiler/REPL/GC.
#define MICROPY_CONFIG_ROM_LEVEL          (MICROPY_CONFIG_ROM_LEVEL_MINIMUM)
#define MICROPY_ENABLE_COMPILER           (1)

#define MICROPY_ENABLE_GC                 (1)
#define MICROPY_HELPER_REPL               (1)
#define MICROPY_ENABLE_EXTERNAL_IMPORT    (0)
#define MICROPY_MODULE_FROZEN_MPY         (0)   // kein mpy-cross/frozentest nötig

#define MICROPY_ALLOC_PATH_MAX            (256)
#define MICROPY_ALLOC_PARSE_CHUNK_INIT    (16)

// ein paar nützliche Sprachfeatures (kosten wenig, SDRAM ist groß)
#define MICROPY_PY_BUILTINS_FLOAT         (0)   // keine FPU -> ohne Float (klein/schnell)
// Große Ganzzahlen (MPZ, self-contained ohne libgcc-64bit): nötig, weil die NPU-
// Quant-Multiplikatoren M0 im Bereich [2^30, 2^31) liegen (z.B. 0x40000000) und
// damit über den 31-Bit-Small-Int-Bereich hinausgehen.
#define MICROPY_LONGINT_IMPL              (MICROPY_LONGINT_IMPL_MPZ)

// Sys-Modul minimal
#define MICROPY_PY_SYS_MODULES            (0)
#define MICROPY_PY_SYS_EXIT               (0)
#define MICROPY_PY_SYS_PATH               (0)
#define MICROPY_PY_SYS_ARGV               (0)

typedef long mp_off_t;

#include <alloca.h>   // MicroPython-Parser nutzt alloca()

#define MICROPY_HW_BOARD_NAME "NanoSipeed RV32IMA"
#define MICROPY_HW_MCU_NAME   "eigener-riscv"

// Heap im SDRAM: großzügig (wir haben 8 MB). 2 MB Python-Heap.
#define MICROPY_HEAP_SIZE     (2 * 1024 * 1024)

#define MP_STATE_PORT MP_STATE_VM
