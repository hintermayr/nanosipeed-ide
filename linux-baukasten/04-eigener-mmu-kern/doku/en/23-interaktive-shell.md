# Chapter 23 – A Shell of Our Own: Talking to the Self-Built Core

[Chapter 22](22-linux-boot-geschafft.md) ended with `Run /init as init process` –
the kernel handed over to our `/init` in user mode. But this first `/init` was
only a **sign of life**: a loop that printed a dot every few seconds ("the
userland heartbeat is beating"). That proves user mode runs –
but you can't *talk* with it.

This chapter closes the gap: we replace the heartbeat `/init` with a
**real, interactive shell** that responds to typed commands. In the end there is
a prompt on the serial console at which you type `cat /proc/cpuinfo` –
and the **self-built RV32IMA core describes itself, right through Linux**.

```
nanosipeed:/# cat /proc/cpuinfo
isa  : rv32ima_zicntr_zicsr_zifencei_zihpm
mmu  : sv32
```

---

## 23.1 Why a Shell of Our Own – and Not BusyBox?

The obvious path would be BusyBox. But the project has a rule that runs through
all volumes: **every line that counts is self-written and understood**
– from the logic cell to the operating system. A foreign, several-hundred-KB
binary as the crowning touch would break this thread. Besides:

* **8 MB RAM.** After boot, ~2.7 MB are free (see `free` below). A
  shrunk but complete BusyBox plus its libraries is tight here.
* **Understanding.** A shell *is* just a loop of "read line → split
  → syscall". Building that yourself in ~180 lines shows exactly **what a shell
  really does** – without magic.

Result: `nsh.c` – the **NanoSipeed shell**. Freestanding (`-ffreestanding
-nostdlib -static`), **without libc**, only raw RISC-V Linux syscalls via `ecall`.
The finished `/init` is **under 4 KB**.

---

## 23.2 The Syscall Mechanism: a Shell without libc

Without libc there is no `read()`, `write()`, `open()`. There is only the
**`ecall` instruction**: syscall number into `a7`, arguments into `a0`–`a5`, result
back into `a0`. A single function encapsulates exactly this:

```c
static long sc(long n, long a, long b, long c, long d, long e){
    register long r7 __asm__("a7")=n;          /* Syscall-Nummer   */
    register long r0 __asm__("a0")=a;           /* a0..a4 = Args    */
    register long r1 __asm__("a1")=b;
    register long r2 __asm__("a2")=c;
    register long r3 __asm__("a3")=d;
    register long r4 __asm__("a4")=e;
    __asm__ volatile("ecall":"+r"(r0)
        :"r"(r1),"r"(r2),"r"(r3),"r"(r4),"r"(r7):"memory");
    return r0;                                   /* Rückgabe in a0   */
}
```

On top of this sits a **mini libc** of a few lines: `slen` (strlen), `w`
(write wrapper), `put` (puts), `streq` (strcmp), `putu` (decimal output without
`printf`), `atou`. A shell needs no more.

The syscall numbers are those of the **asm-generic ABI** (RISC-V inherits them):

| Syscall | No. | For what in the shell |
|---------|-----|--------------------|
| `read`  | 63  | read input line |
| `write` | 64  | output            |
| `openat`| 56  | `cat` opens files |
| `getdents64` | 61 | `ls` reads directories |
| `mount` | 40  | mount `/proc`  |
| `uname` | 160 | `uname`            |
| `sysinfo` | 179 | `free`, `uptime`  |
| `clock_nanosleep` | 115 | `sleep` |
| `reboot` | 142 | `reboot`/`poweroff` |

---

## 23.3 The Main Loop – the Heart of Every Shell

`_start` (the entry point without `main`/crt0) first mounts `/proc`, prints the
banner, and then runs forever in the classic **REPL**:

```c
void _start(void){
    SC5(SYS_mount,"proc","/proc","proc",0,0);   /* /proc fuer cpuinfo & Co. */
    /* ... Banner ... */
    char line[256]; char *argv[16];
    for(;;){
        put("nanosipeed:/# ");                  /* Prompt               */
        long r = SC3(SYS_read,0,line,sizeof(line)-1);  /* Zeile lesen   */
        if(r<=0){ sleep_s(1); continue; }        /* EOF: NICHT enden!    */
        line[r]=0;
        while(r>0 && (line[r-1]=='\n'||line[r-1]=='\r')) line[--r]=0;
        int ac = split(line,argv,16);            /* in Tokens zerlegen   */
        if(ac==0) continue;
        /* ... Builtins per streq(argv[0], ...) dispatchen ... */
    }
}
```

Two details here are **vital to survival**, because the shell is **PID 1**:

> **PID 1 must never end.** If the process with PID 1 dies, the kernel panics
> immediately (`Attempted to kill init!`). That is why the loop catches
> `read` errors/EOF (`continue` instead of aborting), and `exit` only reports "can't do that"
> instead of really ending.

> **The console is in canonical mode.** The kernel (driver `hvc0`)
> line-buffers the input and **echoes it itself** – so the shell does not need to
> write typed characters back, and `read` conveniently delivers
> always a **whole line**.

---

## 23.4 A Subtle Pitfall: `sleep` on a 32-bit System with 64-bit Time

The first `sleep` attempt used `nanosleep` (syscall 101) with a
`timespec` structure of two `long` (32 bit each). Result on the board: `sleep 5`
returned **immediately or never** – unusable.

**Finding.** Linux 6.6 on rv32 is a **time64** system: timestamps are
**64-bit**, even on 32-bit hardware (otherwise the year-2038 problem). The old
`nanosleep(101)` expects the *old* 32-bit `timespec` and is not cleanly wired up
on rv32/time64 at all. The structure didn't fit – the kernel read garbage as
the second count.

**Fix.** `clock_nanosleep` (syscall **115**) with a **64-bit** `timespec`:

```c
static void sleep_s(int s){
    long long ts[2] = { s, 0 };          /* {tv_sec, tv_nsec} jeweils 64-bit */
    SC4(SYS_clock_nanosleep, 0, 0, ts, 0);  /* CLOCK_REALTIME, kein Flag      */
}
```

After that, `sleep 5` waits exactly five seconds. **Lesson:** On newer 32-bit
Linux, always take the **`*time64`-capable** syscalls – `long long` instead of
`long` for times.

---

## 23.5 `ls` by Hand: Parsing `getdents64` on Foot

`ls` does not exist as a ready-made syscall – you read **raw directory entries**
with `getdents64` and split the byte buffer yourself. Each entry is a
`struct linux_dirent64` of **variable length**:

```
Offset 0 : d_ino    (8 Byte)   Inode
Offset 8 : d_off    (8 Byte)   Cursor
Offset 16: d_reclen (2 Byte)   LÄNGE dieses Eintrags  <- zum nächsten springen
Offset 18: d_type   (1 Byte)   Dateityp
Offset 19: d_name   (...)      Name, NUL-terminiert
```

You hop from entry to entry using `d_reclen`:

```c
while((r = SC3(SYS_getdents64, fd, buf, sizeof buf)) > 0){
    long off = 0;
    while(off < r){
        unsigned short reclen = *(unsigned short*)(buf+off+16);
        const char *name = buf+off+19;
        if(!streq(name,".") && !streq(name,"..")){ put(name); put("  "); }
        off += reclen;                 /* nächster Eintrag           */
    }
}
```

This is exactly what the real `ls` binary does – just without flags and columns.

---

## 23.6 Verified on the Board

Since only the `/init` is in the kernel image (bitstream and SBI firmware remain
unchanged – the input runs over the already existing SBI `console_getchar`),
it was enough to copy **only the new `Image`** onto the SD card. After the
power cycle, ~137 s of boot, there appeared:

```
[  137.360077] Run /init as init process
========================================
  NanoSipeed-Shell  (eigener RV32IMA-Kern)
  Linux laeuft im User-Mode. 'help' fuer Befehle.
========================================
nanosipeed:/#
```

And the commands respond – here the real session from the serial console:

```
nanosipeed:/# uname
Linux (none) 6.6.52 riscv32
nanosipeed:/# uptime
Laufzeit: 347 s
nanosipeed:/# free
RAM gesamt: 2788 KiB   frei: 508 KiB
nanosipeed:/# ls /
dev  proc  sys  init
nanosipeed:/# cat /proc/cpuinfo
processor	: 0
hart		: 0
isa		: rv32ima_zicntr_zicsr_zifencei_zihpm
mmu		: sv32
mvendorid	: 0x0
marchid		: 0x0
mimpid		: 0x0
nanosipeed:/# echo Hallo vom eigenen Kern
Hallo vom eigenen Kern
nanosipeed:/# quatsch
nsh: quatsch: nicht gefunden (try 'help')
```

Each line is a small proof:

* `uname` → the **own** kernel reports the **self-built** architecture
  (`riscv32`).
* `free` → the 8 MB limit from [Chapter 18](18-linux-anforderungen.md) is real:
  **2788 KiB total**, the rest is kernel.
* `cat /proc/cpuinfo` → the core reads, through the **own Sv32 MMU**, a
  `seq_file` from the kernel and describes **itself**: `rv32ima`, `mmu sv32`.
* Error cases are caught cleanly, the prompt always returns.

---

## 23.7 The One Honest Finding: the UART RX Bottleneck

During testing, a behavior stood out that belongs to the honesty of this project.
If you send a **long line in one go** (copy-paste), it arrives garbled
– characters and even line breaks are missing:

```
nanosipeed:/# cat /proc/cpuinfecho Hallo vom e      <- 'o' + Newline verschluckt,
nsh: /proc/cpuinfecho: kann nicht geoeffnet werden     zwei Zeilen verschmolzen
```

**Finding.** This is **not a shell bug** – the error sits one level deeper. The
kernel reads the input via **SBI `console_getchar`**: *one `ecall`/M-trap per
byte*. On the slow, TLB-less core (every access = a full Sv32 walk),
fetching one byte takes longer than the next one arrives at 115200 baud. If
many bytes come **at once**, the **RX FIFO overflows**, and bytes are lost.
Short lines fit into the FIFO; long ones do not.

**Why it still works when typing.** A human types **one character per
~100 ms** – slower than the core fetches. That is why the whole session above ran
cleanly: character-by-character input never overflows. Only machine insertion is too
fast. (In script-controlled testing, one therefore sends ~50 ms of pause
per character.)

**The clean fix** would be in the hardware: a **larger RX FIFO** (or
RTS/CTS flow control) in the UART core, so that bursts too are buffered until the
core fetches them. That is the natural next hardware step – just like the
**TLB**, which would defuse the actual root cause (slow core) at its root
(see [Chapter 22.7](22-linux-boot-geschafft.md) and
[Chapter 21.7](21-debugging-ausblick.md)).

---

## 23.8 What You Take Away

* **A shell is demystified.** Prompt → `read` → `split` → syscall → repeat.
  In ~180 lines without libc stands a usable userland – afterward you understand
  *exactly* what `bash` does at its core.
* **PID 1 is special.** It must never end, otherwise the kernel panics. That shapes
  the error handling of the main loop.
* **Modern 32-bit systems are time64.** Time syscalls need 64-bit structures
  – a pitfall that only shows up on real hardware.
* **Know the path of your input.** The RX bottleneck was invisible until a
  long line triggered it – and it did not sit in the shell, but in the
  byte-by-byte SBI console path on a core without cache/TLB.

With this, the circle is closed: from the logic cell via CPU, MMU, and SBI to
a **Linux prompt at which you really talk to the self-built computer**.

---

*Back to the [Table of Contents](00-index.md) · back to
[Chapter 22](22-linux-boot-geschafft.md).*
