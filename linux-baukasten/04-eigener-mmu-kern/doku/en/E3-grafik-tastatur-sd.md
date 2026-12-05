# E3 – Graphics (HDMI/DVI), Keyboard, SD Card, Ethernet

What is still missing for a "real" computer? Screen, keyboard, mass storage,
network. This chapter honestly sorts out what **already exists** in the project, what
the custom RISC-V **uses** of it, and what a connection would **cost**.

## E3.1 Graphics: HDMI/DVI

**Available:** The project has ready-made video cores: `hdmi.v`/`tmds_encoder.v`/
`oser10x.v` (TMDS serialization), `text_gen.v` (text image) and `gfx_gen.v` (graphics).
The Tang Nano HDMI connector carries **TMDS** – electrically identical to **DVI-D**, an
HDMI→DVI adapter is enough (video, no audio).

**Used by:** the retro SoCs (C64/ZX80/CPC/Apple-II demos) on a PicoRV32 basis –
the CPU writes characters/pixels into a video RAM, the core generates the image.

**On the custom RISC-V:** ✅ **done.** The core
[`console_hdmi.v`](../console_hdmi.v) hangs `text_gen`+TMDS with its own pixel PLL in
the SoC (base `0x0200_8000`); the SBI firmware mirrors every console output to the
text RAM. This makes the complete Linux `hvc0` console appear on the HDMI monitor –
entirely without a Linux graphics driver, because the path goes through SBI. Pin
assignment and registers in chapter [PINS](PINS-pin-uebersicht.md).

Alternative paths (for comparison):
- **Simple framebuffer under Linux:** SDRAM region → scanned out to HDMI, in the device tree
  as `simple-framebuffer` → `fbcon`. Costs RAM (640×480×8bpp ≈ 300 KB) – noticeable on 8 MB;
  the SBI console path, by contrast, gets by with a 4800-byte text buffer.

## E3.2 Keyboard: PS/2

**Available:** `ps2_rx.v`/`ps2_host.v` read PS/2 scancodes; memory-mapped, they deliver
"key present" + scancode. In the HDMI retro demos, keyboards are already in
use.

**On the custom RISC-V:** ✅ **done.** `ps2_host` is in the core
[`console_hdmi.v`](../console_hdmi.v) (pins 73/74); the firmware reads scancodes from
the KEY register, translates them via a Set-2 table into ASCII, and passes them as
SBI `getchar` to Linux. Together with HDMI (E3.1), this is a complete terminal
with screen **and** keyboard on the custom core.

**The clever bit:** It needed **no** Linux input driver. Because Linux gets its console keys
via SBI `getchar` and SBI is our firmware, it is enough to return the PS/2 key
there – the same path over which UART characters otherwise come.

💡 A USB keyboard would be more comfortable, but would need a USB host stack – a large
project of its own. PS/2 is the pragmatic choice.

## E3.3 Mass Storage: microSD

**Available:** `sd_spi.v` (SD card over SPI) + `sd_model.v` (sim model).

**Roles for the custom RISC-V:**
1. **Fast boot source:** The M-Mode loader reads the kernel/MicroPython from the
   **SPI flash or the SD card** into SDRAM – instead of 8 min over UART. For this the bootloader
   only needs an SPI/SD reader (read sectors).
2. **MicroPython file system:** `sd_spi.v` to MicroPython's **VFS/FAT** → `import`
   from the card, `open()`/`write()` of files ([S6](S6-micropython.md)).
3. **Linux block device/rootfs:** would need a Linux SD/MMC driver (our core is
   not a standard controller) – a larger effort, but then real mass storage.

**The SD connection in detail.** The core `sd_spi.v` sits memory-mapped as `sd_mac`
from base `0x0200_4000` and addresses the card in **SPI mode**. Four registers
are enough for the firmware to read a 512-byte block:

| Offset | R/W | Name | Meaning |
|--------|-----|------|-----------|
| `0x00` | W/R | CTRL/STAT | write: Bit0=init, Bit1=read, Bit2=write · read: Bit0=busy, Bit1=ready, Bit2=error |
| `0x04` | W | BLK | block number (LBA, 512-byte blocks) |
| `0x08` | W | BUFPTR | set buffer pointer 0..511 |
| `0x0C` | R/W | BUFDATA | byte out of/into the buffer (pointer then auto ++) |

From this comes about as terse a read access as possible (from `boot_sd.c`/`fat32_demo.c`):

```c
#define SD 0x02004000u
#define SD_CTRL (*(volatile unsigned*)(SD+0x00u))
#define SD_BLK  (*(volatile unsigned*)(SD+0x04u))
#define SD_PTR  (*(volatile unsigned*)(SD+0x08u))
#define SD_BUF  (*(volatile unsigned*)(SD+0x0Cu))

static int sd_init(void){                 // Karte initialisieren (CMD0..ACMD41..CMD58)
    SD_CTRL=1u; unsigned t=0;
    while(SD_CTRL&1u){ if(++t>8000000u) return -1; }  // auf busy=0 warten, mit Timeout
    return (SD_CTRL&2u)?1:0;               // ready-Bit zurückgeben
}
static void sd_read(unsigned blk, unsigned char*buf){
    SD_BLK=blk; SD_CTRL=2u;                // Blocknummer setzen, Lesen starten
    while(SD_CTRL&1u){}                    // auf busy=0 warten
    SD_PTR=0; for(int i=0;i<512;i++) buf[i]=SD_BUF;   // 512 Byte, Zeiger läuft per HW mit
}
```

**FAT connection.** On top of this `sd_read` sits a small **FAT32 reader**: it
reads sector 0 (MBR), follows the partition to the BPB, computes from it the location of the FAT
and the data region, and then follows the **cluster chains**. This is exactly how the boot firmware
`boot_sd.c` loads the kernel and the device tree from the card (verified):

```c
if(!fat_mount()){ ps("FAT32-Mount fehlgeschlagen\r\n"); for(;;){} }          // BPB parsen
unsigned ksz = load_file("IMAGE      ", (unsigned char*)0x80000000u);        // Kernel -> SDRAM
unsigned dsz = load_file("BOARD   DTB", (unsigned char*)0x807F0000u);        // Device-Tree
```

**Reading example: list the root directory.** `fat32_demo.c` shows the complete path
down to the file name – here the core loop, which goes through a directory sector in
32-byte entries:

```c
sd_read(data_start + (cluster-2u)*spc + s, sec);   // einen Root-Sektor lesen
for(int e=0; e<512; e+=32){                         // 16 Einträge je Sektor
    unsigned char *d = sec+e;
    if(d[0]==0x00u) break;                           // 0x00 = Verzeichnisende
    if(d[0]==0xE5u) continue;                        // 0xE5 = gelöscht
    if((d[11]&0x0Fu)==0x0Fu) continue;               // Attribut 0x0F = Long-Name-Teil
    print_name(d);                                   // 8.3-Name ausgeben
    if(d[11]&0x10u) ps(" <DIR>");                     // 0x10 = Verzeichnis
    else { unsigned sz=u32(d+28); pd(sz); ps(" B"); } // sonst Dateigröße (Offset 0x1C)
}
```

💡 The full code walkthrough – SPI init, CMD17, BPB, cluster chains, MBR,
8.3/long names – is in [K8 – SD Card & FAT Mount in Code](K8-code-sd-fat.md);
the SPI timing clock by clock in [V11](V11-sd-blockread-detail.md).

**Troubleshooting (quick overview):**

| Symptom | Cause | Remedy |
|---------|---------|---------|
| `SD not ready` | no card, `MISO` floating, init clock too fast | pull-up on `MISO`; init ≤ 400 kHz; try `sd_init()` several times |
| `no file system` / `VBR without 55AA` | sector 0 neither MBR nor VBR; wrong partition | format with FAT32; check partition type `0x0C` (FAT32 LBA) |
| file not found | present only as a long name, 8.3 padded incorrectly | use short names (`IMAGE`, `BOARD.DTB`), 11 bytes with spaces |
| file breaks off after 1 cluster | cluster chain not followed | `next_cluster()` + EOC check `< 0x0FFFFFF8` (see K8.18/K8.19) |

## E3.4 Network: Ethernet

**Status:** The board has **no Ethernet PHY**, and in the project there is **no
MAC core**. Ethernet is thus the biggest gap.

**What it would need:**
- an external **RMII/MII PHY** (e.g. LAN8720 module) on free GPIOs,
- a self-built **Ethernet MAC** in the FPGA (send/receive frames, CRC),
- a **TCP/IP stack** in software (e.g. a lean lwIP, bare-metal) or –
  under Linux – a suitable driver.

This is a **large sub-project of its own** (considerably more extensive than CAN, where the
cores already existed). As an intermediate step, **SLIP/PPP over the
UART** (IP over the serial line) is often suitable – slow, but without new hardware.

## E3.5 Overview: Status of the Interfaces

| Interface | Core in the repo? | On the custom RISC-V? | Effort until "it works" |
|---------------|---------------|--------------------|---------------------|
| UART (console) | ✅ | ✅ | done |
| HDMI/DVI graphics | ✅ | ⚙️ (close to bare-metal) | medium |
| PS/2 keyboard | ✅ | ⚙️ | small–medium |
| microSD | ✅ | ⚙️ | medium |
| CAN/CANopen | ✅ | ✅ ([E1](E1-can-canopen.md)) | done (transceiver external) |
| PWM/SPI/I2C/I2S | ✅ | ✅ ([E2](E2-pwm-spi-i2c-i2s.md)) | done (ext. components) |
| **Ethernet** | ❌ | ❌ | **large** (PHY + MAC + stack) |

## E3.6 The Path to a "Full Computer"

Combining **HDMI text + PS/2 keyboard + SD card** on the custom RISC-V produces
– already bare-metal – a self-contained small computer with screen, keyboard,
and storage (in the style of the retro demos, but on the *custom* core). That is the
most obvious next expansion; Ethernet remains the big long-term goal.

## E3.7 Summary

- **Graphics (HDMI/DVI), keyboard (PS/2), SD** have **ready-made cores** – on the custom
  RISC-V they are easy to attach bare-metal (Linux drivers would be more effort).
- **CAN** and **PWM/SPI/I2C/I2S** are already integrated and verified.
- **Ethernet** is completely missing (no PHY, no MAC) – a large project of its own;
  intermediate step: SLIP/PPP over UART.
- Next sensible expansion: **HDMI + keyboard + SD** = a self-contained small
  computer on the self-built processor.

---

*Back to the [Table of Contents](00-index.md).*
