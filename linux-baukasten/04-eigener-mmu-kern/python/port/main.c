// main.c – MicroPython-Einstieg für den eigenen RV32IMA-SoC (bare-metal).
// start.S ruft main() auf (Stack gesetzt, bss genullt). REPL über UART.
#include <stdint.h>
#include <stdio.h>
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

extern mp_uint_t mp_hal_stdout_tx_strn(const char *str, mp_uint_t len);

static void banner(void) {
    const char *b =
        "\r\n"
        "=====================================================\r\n"
        "  MicroPython auf dem EIGENEN RISC-V (RV32IMA)\r\n"
        "  Tang Nano 20K - REPL ueber UART, Heap im SDRAM\r\n"
        "=====================================================\r\n";
    mp_hal_stdout_tx_strn(b, strlen(b));
}

int main(int argc, char **argv) {
    int stack_dummy;
    stack_top = (char *)&stack_dummy;

    #if MICROPY_ENABLE_GC
    gc_init(heap, heap + sizeof(heap));
    #endif
    mp_init();
    banner();
    for (;;) {
        pyexec_friendly_repl();        // der Python-REPL
    }
    mp_deinit();
    return 0;
}

#if MICROPY_ENABLE_GC
void gc_collect(void) {
    // einfacher gc_collect: nur Stack-Roots (keine CPU-Register-Spills)
    void *dummy;
    gc_collect_start();
    gc_collect_root(&dummy, ((mp_uint_t)stack_top - (mp_uint_t)&dummy) / sizeof(mp_uint_t));
    gc_collect_end();
}
#endif

mp_lexer_t *mp_lexer_new_from_file(qstr filename) {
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
