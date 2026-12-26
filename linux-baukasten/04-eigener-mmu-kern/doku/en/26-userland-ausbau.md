# 26 – Expanding the userland: a shell you can actually use

With [Chapter 23](#chap-23-interaktive-shell) we had an interactive shell
(`nsh`) as `/init`; with [Chapter 25](#chap-25-sd-dateisystem) a real
writable file system on the microSD. What was missing was the tool in between:
commands with which you can actually **edit** the file system – create directories, copy
files, search, view. This chapter upgrades the `nsh` from a demo shell
into a **usable** shell.

## 26.1 The problem: a shell without hands

The `nsh` from Chapter 23 could show (`ls`, `cat`, `ps`, `free`) and redirect
a little (`echo text > file`). But it could not **create**, **delete**,
**move**, or **search** anything. If you wanted to tidy up the card or copy a
file, there was no command for it. It's like having a desk
with papers but no hands.

The normal route would be **BusyBox**: a single program that acts as `mkdir`, `cp`, `grep`,
etc. But BusyBox needs a C library, and for RISC-V 32-bit
Buildroot only offers glibc (several MB) – that blows past the 8 MB (see the honest assessment
in [Chapter 19](#chap-19-kernel-bauen)). Our route stays the same as for the whole
`nsh`: **freestanding, without libc, raw Linux syscalls via `ecall`**. Each new command
is a small C function that calls exactly the syscalls it needs.

## 26.2 How a builtin comes about

For us a shell command is not a separate program but a **builtin**: a
branch in the `nsh` command evaluation. The pattern is always the same – call a syscall,
report errors. Example `mkdir`:

```c
#define SYS_mkdirat   34
#define AT_FDCWD      (-100)

static void cmd_mkdir(const char *p){
    long r = SC3(SYS_mkdirat, AT_FDCWD, p, 0x1FFu);   /* Rechte 0777 */
    if(r < 0) perr("mkdir", p, r);                    /* z.B. -EEXIST */
}
```

`SC3` is our macro for "syscall with three arguments" (it puts the number in `a7`,
the arguments in `a0..a2`, and executes `ecall`). `AT_FDCWD` says "path relative to
the current directory". The return value is negative on error – then `perr` prints
a readable message with the error number.

The new commands group into three families.

### File management

| Command | Syscall | Note |
|--------|---------|-----------|
| `mkdir DIR` | `mkdirat(34)` | create directory |
| `rmdir DIR` | `unlinkat(35)` + `AT_REMOVEDIR` | delete empty directory |
| `rm FILE` | `unlinkat(35)` | delete file |
| `mv OLD NEW` | `renameat(38)` | rename/move |
| `cp SRC DST` | `openat`+`read`/`write` | copy byte by byte |
| `touch FILE` | `openat(..O_CREAT)` | create/touch |

`rmdir` and `rm` are the same syscall `unlinkat` – the difference is just the flag
`AT_REMOVEDIR` (0x200), which says "it's a directory". This is typical of the
modern, `*at`-based Linux interface: few syscalls with flags instead of many
special syscalls. `cp` is the only one with no dedicated syscall – copying
*is* a loop of `read` and `write`:

```c
while((r = SC3(SYS_read, in, buf, sizeof buf)) > 0){
    long off = 0;
    while(off < r){ long w2 = SC3(SYS_write, out, buf+off, r-off);
                    if(w2 <= 0) break; off += w2; }
}
```

The inner loop isn't decoration: `write` may write **less** than requested
(a "short write"), which is why you keep writing in a loop until the buffer is empty.
Forget this and you silently lose bytes on large files.

### File inspection

| Command | does | trick |
|--------|-------|-------|
| `head [-n N] FILE` | first N lines (default 10) | counts `\n`, stops at N |
| `wc FILE` | lines/words/bytes | one pass, remember word state |
| `grep PATTERN FILE` | lines containing PATTERN | line buffer + substring search |
| `hexdump FILE` | hex + ASCII, 16 per line | classic debugging view |

`wc` nicely shows how to count without a library: a flag `inword` remembers whether you're
currently inside a word; every transition from "whitespace" to "character" increments the
word counter. `grep` reads block by block, assembles the bytes into lines, and searches
each line for the pattern as a substring – a search spelled out by hand, no
regular expression, but exactly right for "find the line with …".

`hexdump` is the tool with which you get to the bottom of a file:

```
nsh> hexdump /mnt/beweis.txt
0x00000000: 50 45 52 53 49 53 54 45 4e 5a 2d 54 45 53 54 0a  |PERSISTENZ-TEST.|
```

### System

| Command | Syscall | shows |
|--------|---------|-------|
| `df [PATH]` | `statfs(43)` | used/free on the card |
| `date [EPOCH]` | `gettimeofday(169)` / `settimeofday(170)` | date, or set the clock |
| `hostname` | `uname(160)` | machine name |

`df` reads the `struct statfs`. On a 32-bit system its fields are
`__kernel_long_t` = 32 bits wide, so we read them as an array of `unsigned` and
access by word index (`f_bsize` at index 1, `f_blocks` at index 2, `f_bavail` at
index 4). Important against overflow: an 8 GB card has so many blocks that
`blocks × bsize` is no longer 32 bits – which is why we compute in KiB right away:
`blocks × (bsize/1024)`.

`date` is a pretty little problem: `gettimeofday` returns **seconds since
January 1, 1970**. To turn that into a `YYYY-MM-DD`, you need the Gregorian
calendar with leap years. We use the well-known *civil-from-days* algorithm
(Howard Hinnant), which computes year, month, and day from the day count entirely
without tables:

```c
static void civil(long days, int *Y, int *M, int *D){
    days += 719468;                                  /* 1970-01-01 -> interne Epoche */
    long era = (days >= 0 ? days : days-146096) / 146097;
    long doe = days - era*146097;                    /* Tag in der 400-Jahre-Ära */
    long yoe = (doe - doe/1460 + doe/36524 - doe/146096) / 365;
    long y = yoe + era*400;
    long doy = doe - (365*yoe + yoe/4 - yoe/100);
    long mp  = (5*doy + 2)/153;
    long d   = doy - (153*mp+2)/5 + 1;
    long m   = mp < 10 ? mp+3 : mp-9;
    *Y = (int)(y + (m <= 2)); *M = (int)m; *D = (int)d;
}
```

> **Honestly:** the board has no battery-backed real-time clock. After power-on
> the clock sits at 1970 until someone sets it with `date <seconds>` (which calls
> `settimeofday`). The algorithm is still correct – you see it immediately when you
> enter e.g. `date 1765843200`.

## 26.3 The deployment: where the userland really lives

A fine point that easily surprises: the new commands land **not** on the
SD card but **in the kernel image**. Because `nsh` is our `/init`, and `/init` sits
firmly in the `Image` as an **initramfs** (see [Chapter 17](#chap-17-boot-chain)). The
build path is therefore:

```mermaid
flowchart LR
  A[edit nsh.c] --> B[riscv-none-elf-gcc -nostdlib -static]
  B --> C[init approx. 21 KB]
  C --> D[gen_init_cpio embed initramfs]
  D --> E[make Image 5167 KiB]
  E --> F[copy IMAGE to the SD]
```

So after every change to `nsh.c`, the whole `Image` is rebuilt and placed as `IMAGE`
on the card – the boot firmware ([`boot_sd.c`](../boot_sd.c)) loads it from there
into SDRAM. The `/init` is tiny at ~21 KB; the 5167 KiB are almost entirely the
kernel itself.

## 26.4 Result

A demo shell has become a working shell. A typical session on the
real card now looks like this:

```
nsh> mkdir /mnt/projekt
nsh> echo "Hallo RISC-V" > /mnt/projekt/notiz.txt
nsh> cp /mnt/projekt/notiz.txt /mnt/projekt/kopie.txt
nsh> ls /mnt/projekt
notiz.txt  kopie.txt
nsh> wc /mnt/projekt/notiz.txt
  1  2  13  /mnt/projekt/notiz.txt
nsh> grep RISC /mnt/projekt/notiz.txt
Hallo RISC-V
nsh> df
Dateisystem  /mnt
  gesamt: 7638016 KiB   frei: 7637984 KiB
```

All of this really writes to the microSD and survives a reboot – the same
persistence we proved in Chapter 25, now with tools that use it.
And each of these commands is a few lines of C over a raw `ecall` – no
third-party code, traceable down to the syscall number.
