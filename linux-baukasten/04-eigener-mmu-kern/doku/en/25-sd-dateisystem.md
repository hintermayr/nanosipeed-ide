# Chapter 25 – A Real Filesystem from the SD Card: the First Linux Driver of Our Own

[Chapter 24](24-tempo-tlb-takt.md) made the system fast: boot in about
30 seconds, a shell that can peek into memory. But one thing was still
missing – **persistence**. Everything the shell knew so far lived in RAM: the
`initramfs` that the kernel unpacks at boot is a pure memory copy.
If you write a file there, it is gone at the next power cycle. There was no
real filesystem on a real storage medium yet.

This chapter changes that. At the end, Linux mounts the **microSD card as a real
VFAT filesystem under `/mnt`**, reads and writes it – and a file written there
physically shows up again when you put the card into a PC. That sounds like a small step, but it was the most instructive so far:
it required the **first real MMIO device driver** on our core (console
and timer had so far only run via SBI), and on the way there stood **five**
independent traps, none of which was the actually suspected driver.

As always we work with the scheme **problem → analysis → solution → result**,
with the real logs from the board and the fixes step by step.

> **Common thread of this chapter:** The driver was written in an hour.
> The remaining days went into five side effects that had nothing to do with the
> driver: a kernel configuration avalanche, a memory bottleneck,
> an unmounted `/dev`, a defective SD card and an overfilled
> `devtmpfs`. That is systems programming: the code is rarely the problem.

---

## 25.1 The Goal and the Starting Point

What we want to achieve is shown by this chain: the path of a `cat /mnt/datei.txt`
from the shell down to the flash cells of the SD card.

```mermaid
flowchart LR
    SH["nsh (userland)"] --> VFS["VFS · Linux"]
    VFS --> FAT["VFAT driver"]
    FAT --> BLK["Block layer · blk-mq"]
    BLK --> DRV["nanosd_blk.c · our driver"]
    DRV --> MAC["sd_mac.v · MMIO 0x02004000"]
    MAC --> CARD["microSD · SPI"]
```

The two right-hand boxes – `sd_mac.v` and the card – already existed from
[Chapter 17](17-boot-chain.md): the **bootloader `boot_sd.c`** already reads the kernel
from exactly this card into the SDRAM. What was missing was everything to the left
of it: a **Linux driver** that talks to the same controller from the running kernel,
so that the block layer and the VFAT driver can build on it.

Important for the workflow: **the bitstream does not change.** The
controller `sd_mac` has long been in the FPGA. Each iteration therefore only means: copy the new
`IMAGE` (kernel) and, if needed, `BOARD.DTB` onto the card, put the card into the board,
power cycle. No lengthy synthesis run.

### The Controller's Register Map

`sd_mac.v` is mapped in starting at base address `0x02004000`. The driver has to operate
exactly these registers:

| Offset | Write (CTRL)              | Read (STAT)                        |
|-------:|-------------------------------|-------------------------------------|
| `0x00` | bit0 init · bit1 read · bit2 write | bit0 busy · bit1 ready · bit2 error |
| `0x04` | BLK – sector number (LBA)       |                                     |
| `0x08` | BUFPTR – buffer pointer (write sets it to 0) |                      |
| `0x0C` | BUFDATA – one byte into/out of the 512-byte buffer |                  |

A read or write command resets the buffer pointer automatically; afterwards
you shift the 512 bytes in or out one after another through `BUFDATA`. There is
**no interrupt** – the controller signals completion only via the `busy` bit.
This one property determines the whole driver design.

---

## 25.2 Problem 1 – The First MMIO Driver of Our Own

### Analysis: Why PIO and Why Blocking

Up to here our Linux knew only **one** device: the console, and that runs via
SBI calls, not through a driver. The SD controller is the first real
**memory-mapped** peripheral that a kernel driver touches directly.

Two design decisions follow necessarily from the hardware:

1. **PIO instead of DMA.** The controller has no bus-master access to the SDRAM; the
   512 bytes travel byte by byte through the `BUFDATA` register. That is
   *programmed I/O* – the CPU copies by itself.
2. **Blocking queue.** Since no interrupt arrives, the driver has to
   **poll** the `busy` bit. Polling in atomic context would block the only CPU.
   Solution: the block layer is configured with `BLK_MQ_F_BLOCKING`,
   so that processing may sleep (`usleep_range`) between two polls.

### Solution: `nanosd_blk.c` as a blk-mq Driver

The core of the driver is a function that reads or writes exactly one 512-byte block –
exactly the register sequence from the table above:

```c
/* Read (write=false) or write (write=true) one 512-byte block. */
static int nsd_rw_block(struct nsd_dev *d, sector_t lba, void *buf, bool write)
{
    u8 *p = buf;
    int i, ret;

    writel((u32)lba, d->base + R_BLK);
    if (write) {
        writel(0, d->base + R_BUFPTR);
        for (i = 0; i < NSD_SECTOR; i++)
            writel(p[i], d->base + R_BUFDATA);
        writel(CTRL_WRITE, d->base + R_CTRL);
    } else {
        writel(CTRL_READ, d->base + R_CTRL);
    }

    ret = nsd_wait_idle(d, 1500);   /* poll busy bit, may sleep */
    if (ret)
        return ret;

    if (!write) {
        for (i = 0; i < NSD_SECTOR; i++)
            p[i] = readl(d->base + R_BUFDATA) & 0xff;
    }
    return 0;
}
```

On top sits the blk-mq glue. The modern Linux block layer is
**multi-queue** (`blk-mq`); a driver supplies a `queue_rq` function that
splits a `request` into its segments and processes it sector by sector:

```c
rq_for_each_segment(bv, req, iter) {
    void *kaddr = bvec_kmap_local(&bv);
    for (off = 0; off < bv.bv_len; off += NSD_SECTOR) {
        if (nsd_rw_block(d, pos, kaddr + off, write)) {
            status = BLK_STS_IOERR;
            break;
        }
        pos++;
    }
}
```

Registration with the kernel – a **version trap** lurks here: in Linux 6.6
`blk_mq_alloc_disk()` takes **two** arguments (tag set and queue data), in newer
kernels three. For 6.6.52:

```c
d->tag_set.flags = BLK_MQ_F_BLOCKING;
d->disk = blk_mq_alloc_disk(&d->tag_set, d);   /* 6.6: EXACTLY two arguments */
...
ret = add_disk(d->disk);
```

The capacity is not provided by a CSD register; instead, the driver derives it from
the **MBR partition table** (largest partition end) by reading sector 0 and,
on `0x55AA`, evaluating the four entries starting at offset 446.

For the kernel to marry the driver to the controller at all, a
**device-tree node** is needed. In `eigenkern.dts` a `soc` bus with the
mmc node was added:

```dts
soc {
    compatible = "simple-bus";
    #address-cells = <1>;
    #size-cells = <1>;
    ranges;
    sdc: mmc@2004000 {
        compatible = "nanosipeed,sdspi";
        reg = <0x02004000 0x100>;
    };
};
```

The driver binds via `of_device_id` to `"nanosipeed,sdspi"`. To build the module
permanently into the kernel, `build-kernel.sh` copies the source to
`drivers/block/` and idempotently appends `obj-y += nanosd_blk.o`.

### Result 1

At boot the driver reports in, and the kernel scans the partition table:

```
[    6.411587]  nsd: nsd1
[    6.486809] nanosd 2004000.mmc: NanoSipeed-SD bereit: /dev/nsd, 15278080 Sektoren (7460 MiB)
```

`nsd` is the whole disk, `nsd1` the first partition. The driver works.
But the tricky problems were yet to come.

---

## 25.3 Problem 2 – The Configuration Avalanche: `CONFIG_BLOCK=y`

### Symptom: The Image Grows from 5.2 MB to 7.6 MB

To get a block driver and VFAT, a number of switches had to be turned on in
`kernel-fragment.config`:

```
CONFIG_BLOCK=y
CONFIG_BLK_DEV=y
CONFIG_PARTITION_ADVANCED=y
CONFIG_MSDOS_PARTITION=y
CONFIG_FAT_FS=y
CONFIG_VFAT_FS=y
CONFIG_NLS_CODEPAGE_437=y
CONFIG_NLS_ISO8859_1=y
```

After the next build the `Image` was suddenly **7836 KiB** – 2.5 MB more,
and that with only 8 MB of RAM.

### Analysis: `olddefconfig` Brings Back Half of `rv32_defconfig`

Our configuration is created from `rv32_defconfig` plus our fragment. As long as
`CONFIG_BLOCK` was **off**, dozens of filesystems and block drivers were *silently*
disabled with it – they all depend on `BLOCK`. The moment
`BLOCK=y` is set, `olddefconfig` pulls its whole default inheritance back in:

```mermaid
flowchart TD
    B["CONFIG_BLOCK=y"] --> BTRFS["BTRFS · over 1.5 MB"]
    B --> SCSI["SCSI · BLK_DEV_SD"]
    B --> ATA["ATA · libata"]
    B --> MD["MD · RAID"]
    B --> LOOP["Loop · RAM disk"]
    B --> ISO["ISO9660 · EXT family"]
```

Our SoC needs none of this. There is no SCSI disk, no SATA, no RAID,
no CD. But `rv32_defconfig` does not know our tiny FPGA and generously switches on everything
that "a normal computer" would have.

### Solution: Switch Off the Heirs Hard

Each of these items is explicitly forced to "not set":

```
# CONFIG_BTRFS_FS is not set
# CONFIG_ISO9660_FS is not set
# CONFIG_EXT2_FS is not set
# CONFIG_EXT4_FS is not set
# CONFIG_SCSI is not set
# CONFIG_BLK_DEV_SD is not set
# CONFIG_ATA is not set
# CONFIG_MD is not set
# CONFIG_BLK_DEV_LOOP is not set
# CONFIG_BLK_DEV_RAM is not set
# CONFIG_VIRTIO_BLK is not set
# CONFIG_IOSCHED_BFQ is not set
```

What remains is exactly what is needed: our `nanosd_blk`, the blk-mq core with the
lean `mq-deadline` scheduler, the MSDOS partition table and VFAT.

### Result 2

```
Image-Groesse: 5159 KiB
```

Even **smaller** than before, although the block layer and filesystem are now included.

---

## 25.4 Problem 3 – OOM at Boot: Where Did the Memory Hog Come From?

### Symptom: Kernel Panic in the Middle of Boot

With the block layer, but before the big diet, only **2204 KiB** remained free.
In the middle of boot the kernel aborted – an *out-of-memory* panic, of all places
at `pty_init`. Not because `pty_init` was to blame, but because the
last allocation just used up the rest there.

### Analysis: Ballast That Nobody Needs on This SoC

Where did 2.5 MB of kernel code come from that has nothing to do with our hardware?
`rv32_defconfig` brings it along as a default. The biggest chunks:

- **`CONFIG_KVM` / `CONFIG_VIRTUALIZATION`** – the hypervisor. The object code alone
  is around **1.8 MB**. Our core has no H extension at all; it *cannot*
  virtualize.
- **`CONFIG_IOMMU_SUPPORT`** – a memory management unit for DMA devices. Our
  only device driver is PIO; there is no DMA, so nothing to protect.
- **`CONFIG_CGROUPS`, `CONFIG_NAMESPACES`** – container infrastructure. We have
  a single process in userland.
- **`CONFIG_PROFILING`** – measurement infrastructure that we do not use.

> **Why had this never been noticed before?** Until this chapter everything fit
> narrowly because the kernel without a block layer was small enough. Only the additional
> space requirement of the filesystem pushed us over the edge – and made the
> ballast, which had always been there, fatal. That is typical for tight systems:
> a symptom only appears when a *second* thing is added.

### Solution: Throw the Ballast Overboard

```
# CONFIG_VIRTUALIZATION is not set
# CONFIG_KVM is not set
# CONFIG_IOMMU_SUPPORT is not set
# CONFIG_CGROUPS is not set
# CONFIG_NAMESPACES is not set
# CONFIG_PROFILING is not set
```

### Result 3

```
[    0.000000] Memory: 2708K/8192K available (3558K kernel code, 593K rwdata, 798K rodata, 205K init, 198K bss, 5484K reserved, 0K cma-reserved)
```

**2708 KiB free** instead of 2204 – over 500 KiB more breathing room, and no more OOM. The
boot runs through again.

---

## 25.5 Problem 4 – `/dev/nsd1` Is Missing: `devtmpfs` with an initramfs Boot

### Symptom: The Mount Fails, Writes Land in RAM

The kernel booted, the driver reported `nsd1`, and yet the
automatic mount failed. `ls /dev` showed only the static nodes from the
initramfs (`console`, `mem`). No `/dev/nsd1`. Worse: `echo test > /mnt/x`
"worked", but the file was gone again on remount – it landed in the
RAM filesystem under `/mnt`, not on the card.

### Analysis: `DEVTMPFS_MOUNT` Has No Effect with an initramfs Boot

Normally the kernel automatically creates a node under `/dev` for every device via **`devtmpfs`**. But for that, `devtmpfs` has to be *mounted*. And
this is where a trap lurks that is easily overlooked in the documentation:

> `CONFIG_DEVTMPFS_MOUNT` makes the kernel mount `devtmpfs` automatically **only**
> when it boots from a real root filesystem – **not with an initramfs boot.**

But we boot via an initramfs (`rdinit=/init`). So nobody mounts
`devtmpfs`, `/dev` stays the meager initramfs version, and `/dev/nsd1` is
never created.

### Solution: `/init` Mounts `devtmpfs` Itself

Our mini shell `nsh` is also `/init`. It now mounts the pseudo filesystems
by hand before it tries the SD mount:

```c
SC5(SYS_mount, "proc",     "/proc", "proc",     0, 0);
SC5(SYS_mount, "devtmpfs", "/dev",  "devtmpfs", 0, 0);   /* <- new */
mount_sd();
```

Already open standard file descriptors (0/1/2, pointing to the console)
remain valid – `devtmpfs` is laid *over* the existing `/dev` without
disturbing the open files.

### Result 4 (Partial Success – and a New Puzzle)

After the fix, `ls /dev` showed the character devices (`null`, `zero`, `tty` …). But
the **block devices** `nsd`/`nsd1` still did not appear. A diagnosis was
needed – and it led to two more, completely different causes.

---

## 25.6 Problem 5a – A Defective SD Card, Disguised as a Kernel Bug

### Symptom: Illegal-Instruction Trap at Kernel Start

On some boot attempts the kernel died very early with a clean
M-mode trap from the bootloader:

```
[M-TRAP] illegal instruction  mepc=0x8037FEF8  mtval=0xCCCCCCCC
```

`mtval` is the instruction the CPU stumbled over. `0xCCCCCCCC` is not a
valid RISC-V instruction – it is a **fill pattern**. So the kernel had no real code
at that address; there was garbage.

### Analysis: First Suspicion Falls on the Loader …

The first suspicion fell on the **bootloader** `boot_sd.c`, which shovels the kernel from the
card into the SDRAM (see the next section). To check that,
the loader was given a **checksum** over the loaded image. It stubbornly stayed wrong,
though, and the progress bar (one dot per 512 KB) stopped at
about 1.5 MB – loading aborted prematurely.

### … Then the Proof on the PC

The decisive measurement was not on the board but on the PC. A direct
read of the suspicious spot in the card file:

```
$ dd if=IMAGE bs=1 skip=$((0x380000)) count=16 | xxd
dd: error reading 'IMAGE': Input/output error
```

**Input/output error.** The card itself could not physically read the region.
An earlier `md5sum` "hit" had been an illusion: Linux still had the file
in the **page cache** and returned the cached version, not the
real flash contents.

### Solution 5a: A Different Card

With a different microSD (the 7.3 GB card labeled `NANOSD`) the
checksum matched right away and there was no trap any more. Lesson for verification:

> **Never trust the page cache.** Before an `md5sum`/`xxd` of the card, always
> `umount` + `mount` again first, so that the data comes from the physical flash. And
> `iflag=direct` does not help here – with VFAT, direct I/O returns 0 bytes.

---

## 25.7 Problem 5b – The DQM Byte-Write Bug in the Loader

This bug was real, even though problem 5a overshadowed it in between. It is
important because it shows how tightly hardware and software are interlocked here.

### Analysis: Byte-Wise Writes to the SDRAM Are Marginal

The loader originally wrote the kernel **byte by byte** into the SDRAM. A
single byte write goes through the **DQM-masked**
path on SDR SDRAM: a full word is transferred, and the DQM lines mask out the three
bytes that are not meant. On the GW2AR die at 40.5 MHz this path is **marginal**
– occasionally a byte flips. A flipped byte in the kernel image is exactly the
`0xCC`-style garbage the CPU then traps on.

### Solution 5b: Write Word-Wise, Aligned

Instead of four individual byte writes, the loader now assembles four bytes into
a 32-bit word and writes it **word-aligned** (all four
byte enables active, DQM = 0 – the safe full-word path):

```c
static void sd_read_word(unsigned blk, volatile unsigned *dst){
    SD_BLK=blk; SD_CTRL=2u; while(SD_CTRL&1u){}
    SD_PTR=0;
    for(int i=0;i<128;i++){
        unsigned b0=SD_BUF, b1=SD_BUF, b2=SD_BUF, b3=SD_BUF;
        dst[i] = b0 | (b1<<8) | (b2<<16) | (b3<<24);   /* one full word */
    }
}
```

In addition, the loader now prints a checksum at boot as a
transfer check:

```
Pruefsumme sum=0xDE2CA3F8 xor=0x8C63C072 @380000=0x00892703
```

The same sum can be recomputed on the PC over the same `IMAGE` file; if
the values match, the transfer from the card into the SDRAM was byte-exact.

---

## 25.8 Problem 5c – `devtmpfs` Is Full: the Actual Cause

Now to the core of the mount puzzle from section 25.5. The decisive information
came from a diagnostic output that I temporarily built into the shell's `mount` command: the
**raw return values** of the two syscalls `mknod` and
`mount`.

### Symptom: The Two Error Numbers

```
[diag] mknod=-28 mount=-2
mount: SD nicht verfuegbar (keine Karte / kein /dev/nsd1?)
```

- `mknod = -28` → **`-ENOSPC`**, "no space left".
- `mount = -2` → **`-ENOENT`**, "does not exist" (because `/dev/nsd1` is missing).

Why "no space"? A look at `/proc/mounts`:

```
devtmpfs /dev devtmpfs rw,relatime,size=1348k,nr_inodes=337,mode=755 0 0
```

### Analysis: 256 + 256 Legacy PTY Nodes Eat All the Inodes

`devtmpfs` sizes itself according to RAM. With 8 MB it gets only **337
inodes**. That sounds like little, but is enough for a handful of device nodes. However,
`rv32_defconfig` has `CONFIG_LEGACY_PTYS=y`, and that **statically creates
256 `/dev/ptyXX` and 256 `/dev/ttyXX` nodes** at boot. These more than 500 nodes
blow past the 337 inodes immediately.

```mermaid
flowchart TD
    PTY["CONFIG_LEGACY_PTYS=y"] --> N["256 ptyXX + 256 ttyXX nodes"]
    N --> FULL["devtmpfs full · nr_inodes=337 exhausted"]
    FULL --> K["Kernel cannot create /dev/nsd1"]
    FULL --> M["mknod from nsh fails · -ENOSPC"]
    K --> FAIL["mount fails · -ENOENT"]
    M --> FAIL
```

That explains **everything** at once: because `devtmpfs` is already full from the PTY flood,
neither the kernel automatically nor our userland `mknod` can create the block node
`/dev/nsd1`. That is why it was missing all along – and the mount never
had a chance.

### Solution 5c: Switch Off Legacy PTYs

We do not need PTYs: our console is `hvc0` via SBI, not a terminal pair.
A single switch in `kernel-fragment.config`:

```
# Legacy PTYs OFF: they create 256+256 static /dev/pty* and /dev/tty* nodes
# and thereby use up ALL inodes of the tiny devtmpfs (nr_inodes=337) -> the
# SD block node /dev/nsd1 can then NOT be created any more (mknod -ENOSPC).
# CONFIG_LEGACY_PTYS is not set
```

(`CONFIG_UNIX98_PTYS` may stay – modern PTYs are created dynamically via `/dev/ptmx`
and do not create static nodes.)

Incidentally, this makes the `mknod` crutch in `nsh` unnecessary: as soon as `devtmpfs`
has room again, the kernel creates `/dev/nsd1` itself at boot. The function
`make_nsd_node()` stays anyway as belt and suspenders – it then simply returns
`-EEXIST`, which we ignore.

### Result 5c

After the rebuild, the same diagnostic print shows a very different picture:

```
[diag] mknod=-17 mount=-16
SD-Karte ist bereits unter /mnt gemountet.
```

- `mknod = -17` → **`-EEXIST`**: the node already exists – `devtmpfs` created it
  at boot. Exactly as it should be.
- `mount = -16` → **`-EBUSY`**: already mounted – namely automatically at boot.

And `/proc/mounts` confirms it:

```
/dev/nsd1 /mnt vfat rw,relatime,fmask=0022,dmask=0022,codepage=437,iocharset=iso8859-1,shortname=mixed,errors=remount-ro 0 0
```

The microSD is mounted as **VFAT** under `/mnt`.

---

## 25.9 Result: Real Persistence, Read Back on the PC

First a look at the card from within Linux – the files that the
bootloader itself reads are there:

```
nanosipeed:/# ls /mnt
IMAGE  BOARD.DTB
```

Now the actual proof. Write a file, sync, read it back:

```
nanosipeed:/# echo PERSISTENZ-TEST-0xCAFE > /mnt/beweis.txt
nanosipeed:/# sync
nanosipeed:/# cat /mnt/beweis.txt
PERSISTENZ-TEST-0xCAFE
nanosipeed:/# ls /mnt
IMAGE  BOARD.DTB  beweis.txt
```

That alone could still be the page cache (we learned that in 25.6!). So unmount cleanly
on the board – that forces write-back to the flash –, put the
card into the PC and look there:

```
nanosipeed:/# sync
nanosipeed:/# umount
/mnt ausgehaengt.
```

On the PC:

```
$ cat /run/media/$USER/NANOSD/beweis.txt
PERSISTENZ-TEST-0xCAFE
```

A file that **Linux on our self-built RISC-V core** wrote via **our
own block driver** and the VFAT driver lies physically on
the microSD and is readable on an ordinary PC. Goal 1 is achieved.

The line `FAT-fs (nsd1): Volume was not properly unmounted` on remount is,
by the way, harmless – it stems from the automatic rw mount at boot, which was not unmounted cleanly
before a power cycle. A `umount` before pulling the card
eliminates it.

---

## 25.10 Rebuilding It Step by Step

Everything this chapter needs is in the kernel image and on the card – the
bitstream stays unchanged. Here is how to reproduce it:

1. **Build the kernel** (produces `Image` + `eigenkern.dtb` with the mmc node):
   ```bash
   cd linux
   ./build-kernel.sh
   ```
2. **Image and device tree onto the microSD** (card reader on the PC, file names
   **exactly** `IMAGE` and `BOARD.DTB`):
   ```bash
   cp linux-6.6.52/arch/riscv/boot/Image  /run/media/$USER/NANOSD/IMAGE
   cp eigenkern.dtb                       /run/media/$USER/NANOSD/BOARD.DTB
   ```
3. **Verify physically** (do not trust the cache!):
   ```bash
   sync && udisksctl unmount -b /dev/sda1
   udisksctl mount   -b /dev/sda1
   md5sum linux-6.6.52/arch/riscv/boot/Image /run/media/$USER/NANOSD/IMAGE
   ```
   Both sums must be equal. Then unmount cleanly and put the card into the
   board.
4. **Power cycle**, then capture the console and remote-control the shell:
   ```bash
   cd tools
   ./serial_cap.py 60 boot.log           # capture the boot
   ./serial_shell.py "mount" "ls /mnt"   # check the mount
   ```
5. **Demonstrate persistence:**
   ```bash
   ./serial_shell.py "echo hallo-welt > /mnt/notiz.txt" "sync" "umount"
   # card into the PC, then:  cat /run/media/$USER/NANOSD/notiz.txt
   ```

---

## 25.11 What This Chapter Taught

| # | Trap | Why it deceived | Fix |
|---|-------|--------------------|-----|
| 1 | Driver design | — (clean) | PIO + `BLK_MQ_F_BLOCKING`, DT node |
| 2 | `BLOCK=y` avalanche | silently disabled heirs came back | force heirs to `is not set` |
| 3 | OOM at `pty_init` | old ballast, only fatal with the FS | drop KVM/IOMMU/CGROUPS |
| 4 | no `/dev` | `DEVTMPFS_MOUNT` has no effect with initramfs | `/init` mounts `devtmpfs` |
| 5a | kernel trap `0xCC` | page cache hid the defective card | different card, bypass cache |
| 5b | flipped bytes | byte-wise DQM path marginal | load word-wise, aligned |
| 5c | `mount` fails | PTY flood filled `devtmpfs` | `LEGACY_PTYS` off |

The most important lesson is in the column "Why it deceived": five out of six
traps posed as something other than what they were. A kernel trap that looked like
a CPU bug was a defective card. A failed mount that looked like
a driver problem was a kernel option 500 nodes away. The
method that led to the goal every time was always the same: **make the raw
error number visible** (`[diag] mknod=-28 mount=-2`) and **never trust the
cache** (read back physically on the PC). No assumption without a measurement.

The [next chapter](24-tempo-tlb-takt.md) was about speed; from here
the path continues to the expansion of userland and – as a big project of its own – to
networking.
