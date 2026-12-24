// linux_io.c - Low-Level-I/O fuer MicroPython als RV32-Linux-Userspace-Programm.
// Kein libc: alles ueber rohe Linux-Syscalls (ecall), genau wie nsh.c (/init).
// Liefert: stdin/stdout fuer den REPL, exit, und das /dev/mem-mmap der NPU.
#include <stdint.h>
#include <stddef.h>
#include "py/mpconfig.h"

// --- generischer Syscall (RV32, asm-generic ABI: a7=Nr, a0..a5=Args) ---------
static inline long lx_syscall(long n, long a0, long a1, long a2,
                              long a3, long a4, long a5) {
    register long x10 __asm__("a0") = a0;
    register long x11 __asm__("a1") = a1;
    register long x12 __asm__("a2") = a2;
    register long x13 __asm__("a3") = a3;
    register long x14 __asm__("a4") = a4;
    register long x15 __asm__("a5") = a5;
    register long x17 __asm__("a7") = n;
    __asm__ volatile("ecall"
                 : "+r"(x10)
                 : "r"(x11), "r"(x12), "r"(x13), "r"(x14), "r"(x15), "r"(x17)
                 : "memory");
    return x10;
}

// riscv (asm-generic unistd, gilt auch fuer rv32):
#define NR_openat 56
#define NR_close  57
#define NR_read   63
#define NR_write  64
#define NR_mmap   222
#define NR_exit_group 94

#define AT_FDCWD  (-100)
#define O_RDWR    2
#define PROT_READ 1
#define PROT_WRITE 2
#define MAP_SHARED 1
#define MAP_FAILED ((void *)-1)

void MP_NORETURN lx_exit(int code) {
    lx_syscall(NR_exit_group, code, 0, 0, 0, 0, 0);
    for (;;) { }
}

// Liest die Datei 'path' (hoechstens 'max' Bytes) in 'buf'. Rueckgabe: Anzahl
// gelesener Bytes, oder -1 wenn die Datei nicht geoeffnet werden kann. Dient dem
// nicht-interaktiven Modus (NPU Studio laedt ein .py aufs Board und startet es mit
// `run /micropython /prog.py`). O_RDONLY = 0.
long lx_read_file(const char *path, char *buf, long max) {
    long fd = lx_syscall(NR_openat, AT_FDCWD, (long)path, 0 /*O_RDONLY*/, 0, 0, 0);
    if (fd < 0) {
        return -1;
    }
    long total = 0, r;
    while (total < max &&
           (r = lx_syscall(NR_read, fd, (long)(buf + total), max - total, 0, 0, 0)) > 0) {
        total += r;
    }
    lx_syscall(NR_close, fd, 0, 0, 0, 0, 0);
    return total;
}

// Oeffnet /dev/mem und mappt phys. 'phys' (seitenalignt) mit 'len' Bytes ein.
// Rueckgabe: virtuelle Basis oder NULL bei Fehler.
//
// ACHTUNG rv32: Syscall 222 ist auf diesem Kernel sys_mmap2 (__SC_3264 waehlt auf
// 32-Bit mmap2, nicht mmap). mmap2 erwartet das Offset-Argument in 4-KiB-SEITEN,
// NICHT in Bytes -> phys>>12 uebergeben (genau wie nsh.c map_phys). Mit dem
// Byte-Offset wuerde der Kernel phys als Seitennummer deuten und -EINVAL liefern.
void *lx_map_phys(uint32_t phys, uint32_t len) {
    static const char dev[] = "/dev/mem";
    long fd = lx_syscall(NR_openat, AT_FDCWD, (long)dev, O_RDWR, 0, 0, 0);
    if (fd < 0) {
        return NULL;
    }
    long p = lx_syscall(NR_mmap, 0, (long)len, PROT_READ | PROT_WRITE,
                        MAP_SHARED, fd, (long)(phys >> 12));   // mmap2: Seiten-Offset
    lx_syscall(NR_close, fd, 0, 0, 0, 0, 0);
    if ((unsigned long)p > (unsigned long)-4096L || p == 0) {  // -errno oder 0 = Fehler
        return NULL;
    }
    return (void *)p;
}

// --- MicroPython-HAL: stdin/stdout ueber fd 0/1 ------------------------------
int mp_hal_stdin_rx_chr(void) {
    unsigned char c;
    long r = lx_syscall(NR_read, 0, (long)&c, 1, 0, 0, 0);
    if (r == 1) {
        return (int)c;
    }
    // EOF (stdin geschlossen, z.B. Pipe fertig) oder Fehler -> sauber beenden.
    lx_exit(0);
    return -1;
}

mp_uint_t mp_hal_stdout_tx_strn(const char *str, mp_uint_t len) {
    mp_uint_t done = 0;
    while (done < len) {
        long r = lx_syscall(NR_write, 1, (long)(str + done), (long)(len - done),
                            0, 0, 0);
        if (r <= 0) {
            break;
        }
        done += (mp_uint_t)r;
    }
    return done;
}
