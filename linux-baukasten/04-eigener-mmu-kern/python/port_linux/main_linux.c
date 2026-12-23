// main_linux.c - MicroPython-Einstieg als RV32-Linux-Userspace-Programm.
// Unterschied zum bare-metal main.c: start.S (Linux) ruft main(); Heap liegt in
// einem statischen BSS-Array (vom Kernel nullgefuellt); die NPU wird NICHT per
// fester MMIO-Adresse angesprochen, sondern per /dev/mem gemappt (MMU-Userspace).
#include <stdint.h>
#include <string.h>

#include "py/builtin.h"
#include "py/compile.h"
#include "py/runtime.h"
#include "py/repl.h"
#include "py/gc.h"
#include "py/mperrno.h"
#include "shared/runtime/pyexec.h"

static char *stack_top;
#if MICROPY_ENABLE_GC
static char heap[MICROPY_HEAP_SIZE];
#endif

// NPU-Registerbasis (von modnpu.c referenziert): per /dev/mem gemappt.
volatile uint8_t *npu_mmio_base = 0;

#define NPU_PHYS 0x0200E000u       // physische MMIO-Adresse der NPU im SoC
#define NPU_LEN  0x1000u           // 4 KiB decken alle Register + Scratchpads

extern void  *lx_map_phys(uint32_t phys, uint32_t len);
extern mp_uint_t mp_hal_stdout_tx_strn(const char *str, mp_uint_t len);

static void say(const char *s) { mp_hal_stdout_tx_strn(s, strlen(s)); }

static void banner(void) {
    say("\r\n"
        "=====================================================\r\n"
        "  MicroPython UNTER LINUX auf dem eigenen RV32IMA\r\n"
        "  REPL ueber stdin/stdout, NPU via /dev/mem-mmap\r\n"
        "=====================================================\r\n");
    if (npu_mmio_base) {
        say("  [npu] /dev/mem @0x0200E000 gemappt -> import npu\r\n");
    } else {
        say("  [npu] WARNUNG: /dev/mem-mmap fehlgeschlagen "
            "(root? CONFIG_DEVMEM?) -> npu.* wird traps/0 liefern\r\n");
    }
}

int main(int argc, char **argv) {
    (void)argc; (void)argv;
    int stack_dummy;
    stack_top = (char *)&stack_dummy;

    npu_mmio_base = (volatile uint8_t *)lx_map_phys(NPU_PHYS, NPU_LEN);

    #if MICROPY_ENABLE_GC
    gc_init(heap, heap + sizeof(heap));
    #endif
    mp_init();
    banner();
    for (;;) {
        pyexec_friendly_repl();        // bei EOF beendet mp_hal_stdin_rx_chr() den Prozess
    }
    mp_deinit();
    return 0;
}

#if MICROPY_ENABLE_GC
void gc_collect(void) {
    void *dummy;
    gc_collect_start();
    gc_collect_root(&dummy, ((mp_uint_t)stack_top - (mp_uint_t)&dummy) / sizeof(mp_uint_t));
    gc_collect_end();
}
#endif

mp_lexer_t *mp_lexer_new_from_file(qstr filename) {
    (void)filename;
    mp_raise_OSError(MP_ENOENT);
}
mp_import_stat_t mp_import_stat(const char *path) {
    (void)path;
    return MP_IMPORT_STAT_NO_EXIST;
}
void nlr_jump_fail(void *val) {
    (void)val;
    for (;;) { }
}
void MP_NORETURN __fatal_error(const char *msg) {
    (void)msg;
    for (;;) { }
}
#ifndef NDEBUG
void MP_WEAK __assert_func(const char *file, int line, const char *func, const char *expr) {
    (void)file; (void)line; (void)func; (void)expr;
    __fatal_error("assert");
}
#endif
