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
#include "py/lexer.h"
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
extern long   lx_read_file(const char *path, char *buf, long max);
extern mp_uint_t mp_hal_stdout_tx_strn(const char *str, mp_uint_t len);

// Puffer fuer ein per `run /micropython /pfad.py` uebergebenes Python-Programm
// (NPU Studio laedt den Editor-Inhalt via nsh `rx` nach /prog.py und startet ihn).
static char g_progbuf[32768];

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

// Eine Python-Quelle als Block ausfuehren (kein stdin noetig). Fuer den
// nicht-interaktiven Modus: die nsh-Konsole wird von nsh UND MicroPython
// gleichzeitig gelesen (geteiltes tty, nsh hat einen eigenen Raw-Zeileneditor),
// darum ist REPL-Eingabe ueber die Konsole unzuverlaessig. Ausgabe fliesst
// dagegen sauber -> wir fuehren ein festes Testprogramm aus und beenden.
static int exec_str(const char *src) {
    nlr_buf_t nlr;
    if (nlr_push(&nlr) == 0) {
        mp_lexer_t *lex = mp_lexer_new_from_str_len(MP_QSTR__lt_stdin_gt_,
                                                    src, strlen(src), 0);
        qstr src_name = lex->source_name;
        mp_parse_tree_t pt = mp_parse(lex, MP_PARSE_FILE_INPUT);
        mp_obj_t module_fun = mp_compile(&pt, src_name, false);
        mp_call_function_0(module_fun);
        nlr_pop();
        return 0;
    } else {
        mp_obj_print_exception(&mp_plat_print, (mp_obj_t)nlr.ret_val);
        return 1;
    }
}

// Eingebautes NPU-Selbsttestprogramm (laeuft ohne Benutzereingabe durch).
// Hinweis: der minimale Build hat den %-String-Format-Operator nicht ->
// mit str()+Konkatenation formatieren.
static const char NPU_SELFTEST_SRC[] =
    "import npu\r\n"
    "print('>>> NPU-SELBSTTEST (MicroPython unter Linux) <<<')\r\n"
    "ok = npu.selftest()\r\n"
    "print('R_SELF=' + str(ok))\r\n"
    "print('R_DOT1=' + str(npu.dot([1,2,3,4],[1,1,1,1])))\r\n"
    "print('R_DOT2=' + str(npu.dot([1,2,3,4],[2,2,2,2])))\r\n"
    "print('R_DOT3=' + str(npu.dot([10,20,30,40],[1,1,1,1])))\r\n"
    "print('R_DONE=' + ('PASS' if ok else 'FAIL'))\r\n";

int main(int argc, char **argv) {
    (void)argv;
    int stack_dummy;
    stack_top = (char *)&stack_dummy;

    npu_mmio_base = (volatile uint8_t *)lx_map_phys(NPU_PHYS, NPU_LEN);

    #if MICROPY_ENABLE_GC
    gc_init(heap, heap + sizeof(heap));
    #endif
    mp_init();
    banner();

    if (argc >= 2 && argv[1][0] == '/') {
        // Nicht-interaktiv, Datei: `run /micropython /prog.py` -> Datei lesen + ausfuehren.
        // (NPU Studio laedt den Editor-Inhalt vorher per nsh `rx` nach /prog.py.)
        say("\r\n");
        long n = lx_read_file(argv[1], g_progbuf, (long)sizeof(g_progbuf) - 1);
        if (n < 0) {
            say("[Fehler] Datei nicht lesbar: "); say(argv[1]); say("\r\n");
        } else {
            g_progbuf[n] = 0;
            exec_str(g_progbuf);
        }
        say("\r\n");
    } else if (argc >= 2) {
        // Nicht-interaktiv, ohne Pfad (z.B. `run /micropython t`): eingebauter Selbsttest.
        say("\r\n");
        exec_str(NPU_SELFTEST_SRC);
        say("\r\n");
    } else {
        // Ctrl-D am leeren Prompt beendet den REPL (pyexec_friendly_repl != 0) und
        // damit den Prozess -> zurueck zur nsh-Shell. (Hartes EOF auf stdin beendet
        // ohnehin direkt in mp_hal_stdin_rx_chr.)
        for (;;) {
            if (pyexec_friendly_repl() != 0) {
                break;
            }
        }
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
