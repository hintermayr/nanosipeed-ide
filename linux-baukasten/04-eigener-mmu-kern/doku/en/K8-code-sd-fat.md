# K8 – SD Card & FAT Mount in Code

In [E3](E3-grafik-tastatur-sd.md) we classified the SD card as a *possible*
mass storage device. Now we make it concrete: we walk through the **real
code** with which our own RISC-V initializes a microSD card, reads a
512-byte block – and **mounts a FAT12 filesystem** on it in order to read a file
`HELLO.TXT`. Three levels, from bottom to top:

| Level | File | Task |
|-------|-------|---------|
| Hardware (core) | `src/cores/sd_spi.v` | SPI bit transfer, SD init, block read/write |
| Memory-mapped | `sd_mac.v` | put the core behind registers (base `0x0200_4000`) |
| Firmware | `fat_demo.c` | parse the BPB, search the root dir, read a file |

## K8.1 Why SPI Mode?

An SD card can talk over its native **4-bit SD bus** or over the much
simpler **SPI mode** (one clock, one data line in, one out, one
chip select). Every card supports SPI – that is why it is the pragmatic choice for
a self-built FPGA design: four pins instead of a complex protocol.

The module header of `sd_spi.v` shows exactly these four lines plus the host port
to the internal buffer:

```verilog
module sd_spi #(parameter DIV = 34) (
    input  wire        clk,
    input  wire        rst,
    input  wire        init_start,
    input  wire        read_start,
    input  wire        write_start,
    input  wire [31:0] blk,            // block number (LBA)
    // Host access to the 512-byte buffer (separate read/write address)
    input  wire        host_we,
    input  wire [8:0]  host_waddr,
    input  wire [7:0]  host_wdata,
    input  wire [8:0]  host_raddr,
    output wire [7:0]  host_rdata,
    // Status
    output reg         busy,
    output reg         ready,          // card initialized
    output reg         error,
    // SD-SPI lines
    output reg         sck,
    output reg         mosi,
    input  wire        miso,
    output reg         cs
);
```

📐 **CS (chip select)** in SPI mode is more than a "device active" signal: the
SD card recognizes from `CS=low` *during* init that it is supposed to switch into SPI mode.
Before the first command byte sequence, the card therefore has to be "woken up" with `CS=high` and
at least 74 clocks (≥ 10 bytes of `0xFF`).

💡 **The clock divider `DIV`.** The FPGA runs at e.g. 27 MHz, but a fresh card
tolerates only ≤ 400 kHz during init. `DIV` is the number of system clocks per
SPI half-bit – `DIV=34` produces a suitably slow SPI clock from 27 MHz, roughly speaking.
Each SPI bit thus costs two phases of `DIV` clocks each (falling and rising
edge).

## K8.2 The Byte Transfer Engine

At the very bottom sits a tiny state machine that sends **one byte** and simultaneously
receives one (SPI is full duplex). It is triggered with `bstart`, the byte to be
sent is in `bstart_tx`, the received one lands in `rxb`, `bdone`
acknowledges for one clock:

```verilog
always @(posedge clk) begin
    bdone <= 1'b0;
    if (bstart) begin
        shreg <= bstart_tx; mosi <= bstart_tx[7];
        bbit <= 4'd8; bdiv <= DIV[15:0]-16'd1; sck <= 1'b0; brun <= 1'b1;
    end else if (brun) begin
        if (bdiv != 16'd0) bdiv <= bdiv - 16'd1;
        else begin
            bdiv <= DIV[15:0]-16'd1;
            if (!sck) begin
                sck <= 1'b1; shreg <= {shreg[6:0], miso};   // rising edge: sample
            end else begin
                sck <= 1'b0;
                if (bbit == 4'd1) begin
                    brun <= 1'b0; bdone <= 1'b1; rxb <= shreg; mosi <= 1'b1;
                end else begin
                    bbit <= bbit - 4'd1; mosi <= shreg[7];
                end
            end
        end
    end
end
```

🔧 This is **SPI mode 0, MSB first**: on the *rising* clock edge `miso`
is shifted into the shift register `shreg` (sampling), on the *falling* edge the next
transmit bit is output on `mosi`. After 8 bits (`bbit` counter) the byte is complete,
`rxb` holds what was received, `mosi` goes to `1` (idle). This building block knows *no*
SD commands – it only shifts bytes.

## K8.3 The Init Sequence as a State Machine

On top of it lies the **sequencer**: it turns `bstart`/`bdone` byte transfers into
real SD commands. An SD command is always **6 bytes long**: start bit `0`,
transmit bit `1`, 6-bit command index, 32-bit argument, 7-bit CRC + stop bit `1`.
This is exactly how the task `start_cmd` assembles it:

```verilog
task start_cmd(input [7:0] c, input [31:0] arg, input [7:0] crc, input [5:0] nxt);
    begin
        cmd <= {2'b01, c[5:0], arg, crc};   // start bit 0, transmit 1, 6-bit index
        ci <= 3'd0; retst <= nxt; st <= S_CMD; cs <= 1'b0;
    end
endtask
```

The card is brought into the operating state with a fixed command sequence. The
real states from `sd_spi.v` (the `localparam` list `S_I0 … S_IDONE`) yield
this sequence:

```mermaid
stateDiagram-v2
    [*] --> S_PWR
    S_PWR --> S_I0: 10x 0xFF with CS=high
    S_I0 --> S_I8: CMD0 (R1==0x01 idle)
    S_I0 --> S_ERR: R1 != 0x01
    S_I8 --> S_I55: CMD8 (arg 0x1AA), skip R7
    S_I55 --> S_I41: CMD55 (app prefix)
    S_I41 --> S_IDONE: ACMD41 (HCS=1, arg 0x4000_0000)
    S_IDONE --> S_I55: R1 != 0x00 (still busy, again)
    S_IDONE --> S_I58: R1 == 0x00 (done), CMD58
    S_I58 --> S_RDY2: skip OCR
    S_RDY2 --> [*]: ready = 1
```

The individual steps in the code, verbatim:

```verilog
S_I0: if (r1 == 8'h01) start_cmd(8'd8, 32'h000001AA, 8'h87, S_I8);
      else st <= S_ERR;
S_I8: begin skipn <= 4'd4; st <= S_SKIP; retst <= S_I55; end  // skip 4 bytes of R7
S_I55: start_cmd(8'd55, 32'd0, 8'hFF, S_I41);
S_I41: start_cmd(8'd41, 32'h40000000, 8'hFF, S_IDONE); // ACMD41, HCS=1
S_IDONE: if (r1 == 8'h00) begin
             start_cmd(8'd58, 32'd0, 8'hFF, S_I58);   // read OCR
         end else if (a41to == 24'hFFFFFF) begin st <= S_ERR; end
         else begin a41to <= a41to + 24'd1; start_cmd(8'd55, 32'd0, 8'hFF, S_I41); end
```

What happens here:

| Command | Code argument | Meaning |
|----------|---------------|-----------|
| **CMD0** | `arg=0`, `crc=0x95` | reset → idle state, response `R1=0x01` |
| **CMD8** | `arg=0x000001AA`, `crc=0x87` | voltage check (SDv2); the 4-byte R7 is skipped |
| **CMD55** | `arg=0` | prefix: "the next command is an app command" |
| **ACMD41** | `arg=0x40000000` (HCS=1) | start init; bit 30 = "host understands block addressing" |
| **CMD58** | `arg=0` | read OCR (card type); the 4-byte response is skipped |

💡 The hard-coded CRCs `0x95` (CMD0) and `0x87` (CMD8) are **real**
CRC7 values – only these two commands need a valid CRC in SPI mode;
after that CRC checking is off and `0xFF` suffices as a dummy.

⚠️ **ACMD41 is a wait loop.** The card needs several milliseconds to
complete its internal initialization. Until then it answers ACMD41 with
`R1=0x01` (still busy). That is why `S_IDONE` counts up the timeout `a41to` when `r1 != 0x00`
and sends **CMD55+ACMD41 again** – until `R1=0x00` arrives or `a41to`
overflows (`S_ERR`).

Before each command the response `R1` is read in. After the command the card first sends
filler bytes (`0xFF`) until a byte with `MSB=0` arrives – that is `R1`:

```verilog
// --- read R1 (until MSB=0, otherwise filler byte) ---
S_R1: if (bdone) begin
    if (!rxb[7]) begin r1 <= rxb; st <= retst; end
    else if (rtry == 4'd9) begin st <= S_ERR; end
    else begin rtry <= rtry + 4'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; end
end else if (!brun && !bstart && rtry == 4'd0) begin
    bstart <= 1'b1; bstart_tx <= 8'hFF;          // kick off the first read byte
end
```

## K8.4 Reading a Block: CMD17

Once `ready` is set, a `read_start` reads a 512-byte block. The entry in
`S_IDLE` kicks off CMD17 with the block number `blk`:

```verilog
end else if (read_start && ready) begin
    busy <= 1'b1; error <= 1'b0; pending_rd <= 1'b1;
    start_cmd(8'd17, blk, 8'hFF, S_RD);
end
```

The actual read operation has three states. First `S_RD`: if `R1=0x00`
(command accepted), the search for the **data token** begins:

```verilog
// --- read block ---
S_RD: if (r1 == 8'h00) begin st <= S_RDTOKEN; tokto <= 16'd0; bstart <= 1'b1; bstart_tx <= 8'hFF; end
      else st <= S_ERR;
S_RDTOKEN: if (bdone) begin
    if (rxb == 8'hFE) begin st <= S_RDDATA; dcount <= 10'd0; bstart <= 1'b1; bstart_tx <= 8'hFF; cbuf_we <= 1'b0; end
    else if (tokto == 16'hFFFF) st <= S_ERR;
    else begin tokto <= tokto + 16'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; end
end
```

📐 The magic byte **`0xFE`** is the *start-of-block* token. After the command
and the `R1`, the card keeps sending `0xFF` for a while (internal access time) until the
`0xFE` arrives – from then on exactly 512 data bytes follow. `S_RDTOKEN` polls with timeout
`tokto`, so that a silent card does not block forever.

Then in `S_RDDATA` the 512 bytes are read in one after another and written into the internal buffer
via `cbuf_we`/`cbuf_addr`/`cbuf_din`:

```verilog
S_RDDATA: if (bdone) begin
    if (dcount < 10'd512) begin
        cbuf_addr <= dcount[8:0]; cbuf_din <= rxb; cbuf_we <= 1'b1;
        dcount <= dcount + 10'd1; bstart <= 1'b1; bstart_tx <= 8'hFF;
    end else if (dcount == 10'd512) begin
        cbuf_we <= 1'b0; dcount <= dcount + 10'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; // CRC1
    end else begin
        cbuf_we <= 1'b0; cs <= 1'b1; pending_rd <= 1'b0; st <= S_DONE;              // CRC2 discarded
    end
end
```

🔧 Each byte lands at `cbuf_addr = dcount` in the buffer. After 512 bytes come
**2 CRC bytes** – these are read (`dcount == 512`), but not stored and
**discarded** (we do not check block integrity in SPI mode). Then `cs=high`,
`S_DONE`, `busy` falls. The complete block now sits ready in the 512-byte buffer.

This buffer is a plain block RAM with a multiplexed write port – during
block read the controller writes, otherwise the host:

```verilog
reg  [7:0] buffer [0:511];
wire [8:0] w_addr = busy ? cbuf_addr : host_waddr;
wire       w_we   = busy ? cbuf_we   : host_we;
wire [7:0] w_din  = busy ? cbuf_din  : host_wdata;
always @(posedge clk) begin
    if (w_we) buffer[w_addr] <= w_din;
    b_dout <= buffer[cbuf_addr];
end
assign host_rdata = buffer[host_raddr];
```

## K8.5 Writing a Block: CMD24 (Brief)

Writing mirrors reading. `write_start` triggers CMD24; after `R1=0x00`
the controller itself sends the token `0xFE`, then 512 buffer bytes, then a
dummy CRC, and finally reads the **data response** as well as the busy signal:

```verilog
S_WRTOKEN: if (bdone) begin
    bstart <= 1'b1; bstart_tx <= 8'hFE;                     // data token
    cbuf_addr <= 9'd0; dcount <= 10'd0; st <= S_WRDATA;
end
...
S_WRRESP: if (bdone) begin
    if ((rxb & 8'h1F) == 8'h05) begin st <= S_WRBUSY; ... end  // 0bxxx00101 = accepted
    else if (wrtry == 4'd9) st <= S_ERR;                       // not accepted
...
S_WRBUSY: if (bdone) begin
    if (rxb == 8'hFF) begin cs <= 1'b1; pending_wr <= 1'b0; st <= S_DONE; end // card done
    else begin bstart <= 1'b1; bstart_tx <= 8'hFF; end         // still busy (MISO=0)
end
```

💡 After the data, the card pulls `MISO` to `0` as long as it is writing into the flash
internally (programming time). `S_WRBUSY` waits until `0xFF` comes again – only then
is the block safely written. The response nibble `0x05` (`(rxb & 0x1F)==0x05`)
means "data accepted".

## K8.6 Memory-Mapped: `sd_mac.v`

The CPU does not talk directly to the state machine, but via **four
registers** from base `0x0200_4000`. The wrapper `sd_mac.v` translates bus address ↔
core signals:

| Offset | R/W | Name | Meaning |
|--------|-----|------|-----------|
| `0x00` | W | CTRL | bit0=init, bit1=read, bit2=write (starts the action) |
| `0x00` | R | STAT | bit0=busy, bit1=ready (card init), bit2=error |
| `0x04` | W | BLK | block number (LBA, 512-byte blocks) |
| `0x08` | W | BUFPTR | set buffer pointer (0..511) |
| `0x0C` | R | BUFDATA | byte from the read buffer (pointer ++ afterwards) |
| `0x0C` | W | BUFDATA | byte into the write buffer (pointer ++ afterwards) |

The write path decodes the offset and generates the single-clock pulses
`init_s`/`read_s`/`write_s`. Clever is the **auto-increment logic** on the
buffer pointer `bufptr` – the CPU does not need to set a new address for every byte:

```verilog
if (wen) case (off)
    8'h00: begin init_s<=wdata[0]; read_s<=wdata[1]; write_s<=wdata[2];
                 if (wdata[1]||wdata[2]) bufptr<=9'd0; end   // pointer to 0 before transfer
    8'h04: blk    <= wdata;
    8'h08: bufptr <= wdata[8:0];
    8'h0C: begin host_we<=1'b1; host_waddr<=bufptr; host_wdata<=wdata[7:0];
                 bufptr<=bufptr+9'd1; end                    // write buffer + ++
    default: ;
endcase
if (rd_bufdata) bufptr <= bufptr + 9'd1;                     // read buffer ++ after reading
```

The read path is purely combinational – STAT bundles the three status bits, BUFDATA
passes through the current buffer byte:

```verilog
always @* begin
    case (off)
        8'h00: rdata = {29'b0, error, ready, busy};
        8'h0C: rdata = {24'b0, host_rdata};
        default: rdata = 32'd0;
    endcase
end
```

🔧 This is how the CPU triggers a read: write **BLK** → **CTRL=2** (read) →
wait for `STAT.busy=0` → read **BUFDATA** 512 times. The auto-increment turns the
firmware loop into a plain `for` loop without address arithmetic.

## K8.7 The Firmware View: `fat_demo.c`

We find exactly this register sequence again in `fat_demo.c`. The registers are defined as
`volatile` pointers, init and block read are two short functions:

```c
#define SD 0x02004000u
#define SD_CTRL (*(volatile unsigned*)(SD+0x00u))
#define SD_BLK  (*(volatile unsigned*)(SD+0x04u))
#define SD_PTR  (*(volatile unsigned*)(SD+0x08u))
#define SD_BUF  (*(volatile unsigned*)(SD+0x0Cu))

static int sd_init(void){ SD_CTRL=1u; while(SD_CTRL&1u){} return (SD_CTRL&2u)!=0; }
static void sd_read(unsigned blk, unsigned char*buf){
    SD_BLK=blk; SD_CTRL=2u; while(SD_CTRL&1u){}
    SD_PTR=0; for(int i=0;i<512;i++) buf[i]=SD_BUF;
}
```

💡 `sd_init()` writes `CTRL=1` (init), waits for `busy=0` (`CTRL&1`) and returns the
`ready` bit (`CTRL&2`). `sd_read()` sets `BLK`, starts with `CTRL=2`, waits,
sets the buffer pointer to 0 and reads 512 bytes – byte by byte, the pointer advances
by itself thanks to the hardware auto-increment.

## K8.8 Understanding FAT12: the Boot Sector (BPB)

A FAT filesystem begins in the **first sector** (block 0) with the *BIOS Parameter
Block* (BPB). All geometry data sits there at fixed byte offsets. `fat_demo.c`
reads block 0 and first checks the **boot signature** `0x55 0xAA`:

```c
sd_read(0, sec);
if (sec[510]!=0x55 || sec[511]!=0xAA){ ps("Kein Boot-Signatur -> nicht mountbar\n"); ... }
unsigned bps   = u16(sec+11);   // bytes per sector
unsigned spc   = sec[13];       // sectors per cluster
unsigned resv  = u16(sec+14);   // reserved sectors (before the FAT)
unsigned nfat  = sec[16];       // number of FAT copies
unsigned rent  = u16(sec+17);   // root dir entries
unsigned spf   = u16(sec+22);   // sectors per FAT
```

| Field | Offset | Code | Meaning |
|------|--------|------|-----------|
| bps | 11 | `u16(sec+11)` | bytes per sector (usually 512) |
| spc | 13 | `sec[13]` | sectors per cluster |
| resv | 14 | `u16(sec+14)` | reserved sectors before the 1st FAT |
| nfat | 16 | `sec[16]` | number of FAT copies |
| rootEnt | 17 | `u16(sec+17)` | max. entries in the root directory |
| spf | 22 | `u16(sec+22)` | sectors per FAT |

📐 From these fields you compute the **location of the three areas** on the card:
first the reserved sectors, then the FAT copies, then the root directory,
then the data area. Exactly this arithmetic is in the code:

```c
unsigned root_sec  = resv + nfat*spf;              // first root dir sector
unsigned root_secs = (rent*32 + bps-1)/bps;        // length of the root dir (rounded up)
unsigned data_sec  = root_sec + root_secs;         // first data sector
```

A directory entry is **32 bytes** in size (hence `rent*32`), the division with
`+ bps-1` rounds up to whole sectors.

## K8.9 The Mount Flow

This is how everything fits together – from the raw card to the file content:

```mermaid
flowchart TD
    A[sd_init: CTRL=1, wait] --> B{ready?}
    B -- no --> X[SD init ERROR]
    B -- yes --> C[sd_read block 0 -> sec]
    C --> D{sec 510/511 == 55 AA?}
    D -- no --> Y[not mountable]
    D -- yes --> E[parse BPB: bps,spc,resv,nfat,rent,spf]
    E --> F[root_sec = resv + nfat*spf]
    F --> G[data_sec = root_sec + root_secs]
    G --> H[sd_read root_sec -> dir]
    H --> I[scan root dir: HELLO.TXT?]
    I -- not found --> Z[file missing]
    I -- found --> J[cluster + size from entry]
    J --> K[file_sec = data_sec + clus-2 * spc]
    K --> L[sd_read file_sec -> fbuf]
    L --> M[output contents via UART]
```

## K8.10 Searching the Root Directory

The root sector is read and traversed in 32-byte steps. Each entry
begins with the **8.3 name** (8 bytes name + 3 bytes extension, padded with
spaces – hence `"HELLO   TXT"`):

```c
sd_read(root_sec, dir);
int found=-1;
for (unsigned e=0; e<rent; e++){
    unsigned char*d = dir + e*32;
    if (d[0]==0x00) break;                 // end of the directory
    if (d[0]==0xE5) continue;              // deleted
    if (nmcmp(d, "HELLO   TXT")){ found=e; break; }
}
```

🔧 Two special values in the first name byte: `0x00` marks the **end** of the
entry list (nothing comes after it), `0xE5` a **deleted** entry (which is
skipped). The name comparison `nmcmp` blindly checks 11 bytes.

From the found entry the code fetches the **start cluster** (offset 26) and the
**file size** (offset 28) and computes the first data sector:

```c
unsigned char*d = dir + found*32;
unsigned clus = u16(d+26);                      // start cluster
unsigned size = u32(d+28);                      // file size in bytes
...
unsigned file_sec = data_sec + (clus-2)*spc;    // cluster -> sector
sd_read(file_sec, fbuf);
for (unsigned i=0;i<size && i<512;i++) pc(fbuf[i]);   // output contents
```

📐 Why **`clus-2`**? Cluster numbers 0 and 1 are reserved – the first
*usable* data cluster bears the number 2 and lies at the beginning of the data area.
Hence `(clus-2)*spc`. This demo deliberately reads only the first sector (`HELLO.TXT`
is small); a full implementation would follow the
FAT chain for larger files.

## K8.11 ⚠️ A Cautionary Tale: the `cmd_arg` Bug

On the first attempt, `fat_demo` did **not** mount – although core and firmware
looked correct. The error was in the **simulation model** `sd_model_multi.v`, which
evaluates the command bytes from the CPU. An SD command is 6 bytes long:

```
   Byte 0   Byte 1   Byte 2   Byte 3   Byte 4   Byte 5
  [0x40|idx][--------- 32-Bit-Argument (MSB..LSB) ---------][CRC+Stop]
```

The **argument** (the block number for CMD17) is thus bytes **1..4**. The
model assembled it wrongly, though – from bytes 1..3 plus the **CRC byte**:

```verilog
// BEFORE (wrong):
cmd_arg = {cmdb[1], cmdb[2], cmdb[3], last};       // 'last' = 6th byte = CRC!
// AFTER (correct):
cmd_arg = {cmdb[1], cmdb[2], cmdb[3], cmdb[4]};    // arg = command bytes 1..4 (not the CRC!)
```

The consequence was insidious: with `blk=0` the argument bytes are all `0x00`, but the
CRC dummy byte is `0xFF`. The model thus read `cmd_arg = 0x000000FF = 255` – i.e.
**block 255**, which lay outside the loaded card image → an empty sector →
no boot signature → "not mountable". The code was apparently right, just *one
byte shifted*.

💡 **The lesson:** an off-by-one across the command structure only shows up when
all levels interact. That is why the end-to-end simulation test
(`sim_fat.sh`) is worthwhile, which plays through exactly this path – init, read block 0, check BPB, find
file – up to the `$` end marker.

## K8.12 Verification & Hardware Notes

In simulation the FAT mount is **verified**: `sim_fat.sh` loads a
FAT12 image into the model `sd_model_multi.v`, and the firmware cleanly reports
boot signature `55AA`, parsed BPB, found `HELLO.TXT` and the file content.

```bash
./sim_fat.sh      # expected: MOUNT OK ... GEMOUNTET + DATEI GELESEN.
```

⚠️ **On real hardware**, additionally:
- A **card must be inserted** – without a card `MISO` stays open; the
  recommended **pull-up on MISO** (see the module header comment) keeps the line cleanly
  at `1`.
- The card must carry a **FAT12** filesystem with a file `HELLO.TXT` in the root
  (FAT16/FAT32 would need a different BPB evaluation).
- On the first clock `CS=high` must hold and the card must be woken with ≥ 10 bytes of `0xFF`
  – `S_PWR` takes care of that automatically.

## K8.13 Summary

- **`sd_spi.v`** talks to the card in SPI mode: a byte engine (mode 0, MSB
  first), on top of it a sequencer with the init sequence **CMD0 → CMD8 → ACMD41 →
  CMD58** and the block operations **CMD17** (read, token `0xFE`, 512 bytes, CRC
  discarded) and **CMD24** (write).
- **`sd_mac.v`** puts the core behind four registers from `0x0200_4000` (CTRL/STAT,
  BLK, BUFPTR, BUFDATA) with auto-increment on the buffer pointer.
- **`fat_demo.c`** mounts FAT12: parse the BPB, compute `root_sec`/`data_sec`,
  search the root dir for the 8.3 name, go via `(clus-2)*spc` to the data sector and
  read the file.
- The fixed **`cmd_arg` bug** (argument = command bytes 1..4, not the CRC byte)
  is a textbook example of why you simulate the chain end-to-end.

## K8.14 Going Deeper: FAT32 – the Real Boot Filesystem

The demo so far, `fat_demo.c`, mounts **FAT12** on a small card. The actual
Linux boot firmware **`boot_sd.c`** and the listing tool
**`fat32_demo.c`**, in contrast, work with **FAT32** – the filesystem that every
commercially available microSD card (from ~4 GB) carries from the factory. `boot_sd.c` uses it to read the
kernel image (`IMAGE`) to `0x8000_0000` and the device tree (`BOARD.DTB`) to
`0x807F_0000`, in each case **via the FAT32 cluster chains** – this is
**verified** in the project.

At its core FAT32 is the same idea as FAT12, but differs in three points:

| Topic | FAT12 (`fat_demo.c`) | FAT32 (`boot_sd.c`, `fat32_demo.c`) |
|-------|----------------------|-------------------------------------|
| FAT entry | 12 bits (packed, awkward) | **32 bits** (smooth, 4 bytes per cluster) |
| Root directory | **fixed area** after the FAT (`rent` entries) | an ordinary **cluster** (`rootclus`, usually 2) |
| Start of the card | often equal to the BPB | usually an **MBR partition table** in front |
| End-of-chain marker | `0xFFF` | `0x0FFFFFFF` (only the lower 28 bits count) |

💡 FAT32 cluster entries are 4 bytes in size, but **only the lower 28 bits**
are the cluster number – the upper 4 bits are reserved. That is why the code masks
every entry read with `& 0x0FFFFFFF`.

## K8.15 The Overall Layout of a FAT32 Card

From the very front (LBA 0) to the file content, the areas lie in this order
on the card. The "first sector" column shows how `boot_sd.c` computes the location:

| # | Area | Length | first sector (LBA) |
|---|---------|-------|---------------------|
| 0 | **MBR** (Master Boot Record) | 1 sector | `0` |
| 1 | (gap up to the partition) | up to `part_start` | — |
| 2 | **Reserved sectors** (incl. VBR/BPB + FSInfo) | `rsvd` | `part_start` |
| 3 | **FAT #1** | `fatsz` sectors | `part_start + rsvd` = `fat_start` |
| 4 | **FAT #2** (copy) | `fatsz` sectors | `fat_start + fatsz` |
| 5 | **Data area** (clusters from no. 2) | rest | `part_start + rsvd + nfat*fatsz` = `data_start` |

```
   LBA 0        part_start                    fat_start           data_start
   │            │                             │                   │
   ▼            ▼                             ▼                   ▼
   ┌────┬──────┬──────────────┬──────────────┬──────────────┬─────────────────┐
   │MBR │ Lücke│ reserviert   │   FAT #1     │   FAT #2     │  Datenbereich   │
   │    │      │ (VBR/BPB,    │ (Clusterkar- │ (Spiegel)    │  Cluster 2,3,4…  │
   │    │      │  FSInfo)     │  te, 4B/Clus)│              │  = Root + Dateien│
   └────┴──────┴──────────────┴──────────────┴──────────────┴─────────────────┘
```

These two lines of arithmetic are exactly what is in `fat_mount()`:

```c
fat_start  = part_start + rsvd;              // first FAT: after the reserved sectors
data_start = part_start + rsvd + nfat*fatsz; // data area: after ALL FAT copies
```

📐 All subsequent computations (cluster → sector, FAT entry → sector) rely
only on these two start addresses plus `spc` (sectors per cluster) and `bps` (bytes
per sector, always 512). A FAT32 reader needs nothing more.

## K8.16 The MBR and the Partition Table

A formatted SD card almost always begins with a **Master Boot Record** in
sector 0. Only two things are of interest there: the **boot signature** `0x55 0xAA`
at offset 510/511 and the **partition table** starting at offset **446 (`0x1BE`)**. There
are **four entries of 16 bytes each**:

| Offset in entry | Length | Field | Meaning |
|-------------------|-------|------|-----------|
| `+0x00` | 1 | boot flag | `0x80` = active/bootable, otherwise `0x00` |
| `+0x01` | 3 | CHS start | obsolete cylinder/head/sector address (ignored) |
| `+0x04` | 1 | **partition type** | `0x0B`/**`0x0C` = FAT32** (`0x0C` = FAT32 with LBA), `0x0E` = FAT16 LBA |
| `+0x05` | 3 | CHS end | (ignored) |
| `+0x08` | 4 | **start LBA** | first sector of the partition (here `part_start`) |
| `+0x0C` | 4 | sector count | size of the partition in sectors |

The code first distinguishes: is sector 0 already a **volume boot record** (then it
starts with the jump instruction `0xEB` or `0xE9`), or an **MBR** (then we fetch
the start LBA from partition entry 0 and read the VBR *there*)? This is how it appears in
`fat_mount()`:

```c
sd_read(0, sec);
unsigned part_start;
if(sec[0]==0xEBu || sec[0]==0xE9u)                 // sector 0 itself is already the VBR
    part_start = 0;
else if(sec[510]==0x55u && sec[511]==0xAAu){       // MBR with valid signature
    part_start = u32(sec + 446 + 8);               // start LBA from partition 0 (446 + offset 8)
    sd_read(part_start, sec);                      // load the partition's real VBR
}
else { ps("kein Dateisystem\n"); return 0; }
if(!(sec[510]==0x55u && sec[511]==0xAAu)){ ps("VBR ohne 55AA\n"); return 0; }  // the VBR also carries 55AA
```

🔧 `sec + 446 + 8` is exactly "partition entry 0, field start LBA". `fat32_demo.c`
writes the same address more verbosely as `sec+0x1BE` and additionally reads the
partition type `p0[4]` – handy for confirming `0x0C` (FAT32 LBA):

```c
unsigned char *p0 = sec + 0x1BE;      // 0x1BE == 446: partition table entry 0
ps("Part0 Typ="); ph(p0[4]);          // 0x0C = FAT32 LBA
part_start = u32(p0 + 8);             // start LBA (field +0x08)
sd_read(part_start, sec);             // load the VBR from there
```

## K8.17 The FAT32 BPB in Detail

The **volume boot record** (VBR, first sector of the partition) carries the *BIOS
Parameter Block*. FAT32 uses the same first fields as FAT12/16 and appends its own
32-bit fields at the end. The fields read by the project code:

| Field | Offset | Code | Length | Meaning |
|------|--------|------|-------|-----------|
| `BS_jmpBoot` | `0x00` | `sec[0]` | 3 | jump (`0xEB…`/`0xE9…`) – identifies the VBR |
| `BPB_BytsPerSec` | `0x0B` (11) | `u16(sec+11)` → `bps` | 2 | bytes per sector (always 512 in the project) |
| `BPB_SecPerClus` | `0x0D` (13) | `sec[13]` → `spc` | 1 | sectors per cluster (power of 2) |
| `BPB_RsvdSecCnt` | `0x0E` (14) | `u16(sec+14)` → `rsvd` | 2 | reserved sectors before the 1st FAT (often 32 for FAT32) |
| `BPB_NumFATs` | `0x10` (16) | `sec[16]` → `nfat` | 1 | number of FAT copies (usually 2) |
| `BPB_FATSz32` | `0x24` (36) | `u32(sec+36)` → `fatsz` | 4 | **sectors per FAT** (FAT32-specific, 32-bit) |
| `BPB_RootClus` | `0x2C` (44) | `u32(sec+44)` → `rootclus` | 4 | **start cluster of the root directory** (usually 2) |
| FS type string | `0x52` (82) | `sec[0x52..0x59]` | 8 | ASCII `"FAT32   "` (cosmetic only, not reliable) |

⚠️ In FAT12/16, "sectors per FAT" was in `u16(sec+22)` and the root directory
was a fixed area (`rent` entries). **FAT32 ignores both**: `BPB_FATSz16`
(offset 22) is 0, `BPB_FATSz32` (offset 36) counts instead, and the root lies
as a cluster chain from `BPB_RootClus` (offset 44). That is the most important difference
when parsing.

The real parse block from `fat_mount()`:

```c
bps      = u16(sec+11);    // bytes/sector   = 512
spc      = sec[13];        // sectors/cluster
rsvd     = u16(sec+14);    // reserved sectors
nfat     = sec[16];        // number of FATs
fatsz    = u32(sec+36);    // BPB_FATSz32  (0x24): sectors per FAT
rootclus = u32(sec+44);    // BPB_RootClus (0x2C): root start cluster
fat_start  = part_start + rsvd;
data_start = part_start + rsvd + nfat*fatsz;
return (bps == 512u);      // only 512-byte sectors are supported
```

## K8.18 The FAT as a Cluster Chain – Worked Through

The **File Allocation Table** is nothing but a large array of 32-bit numbers,
one cell per data cluster. Each cell says: "Which cluster comes after this one?"

| Cell value | Meaning |
|----------|-----------|
| `0x00000000` | cluster is **free** |
| `0x00000002 … 0x0FFFFFEF` | number of the **next** cluster in the chain |
| `0x0FFFFFF7` | **bad** cluster |
| `0x0FFFFFF8 … 0x0FFFFFFF` | **end of chain** (EOC) |

A file is thus a **linked list** of clusters. The directory entry
names only the *first* cluster; the FAT supplies the rest step by step.

**Worked example.** Assumptions: `bps=512`, `spc=8` (→ 4 KB per cluster),
`part_start=2048`, `rsvd=32`, `nfat=2`, `fatsz=1000`. From this:

```
   fat_start  = 2048 + 32            = 2080
   data_start = 2048 + 32 + 2*1000   = 4080
```

A 20,000-byte file starts at cluster 5. 20,000 / 4096 = rounded up **5
clusters**. Its chain in the FAT could look like this:

| Cluster `c` | FAT byte offset `c*4` | lies in FAT sector `fat_start + c*4/512` | byte in sector `c*4 % 512` | value read | means |
|-------------|----------------------|-------------------------------------------|----------------------------|----------------|-------|
| 5 | 20 | 2080 | 20 | `06 00 00 00` → `6` | continue at 6 |
| 6 | 24 | 2080 | 24 | `07 00 00 00` → `7` | continue at 7 |
| 7 | 28 | 2080 | 28 | `09 00 00 00` → `9` | continue at 9 (8 skipped!) |
| 9 | 36 | 2080 | 36 | `0C 00 00 00` → `12` | continue at 12 |
| 12 | 48 | 2080 | 48 | `FF FF FF 0F` → EOC | **end** |

The file thus occupies the clusters **5 → 6 → 7 → 9 → 12** (cluster 8 belonged to
another file – FAT files may be *fragmented*). The corresponding first
data sector of each cluster is `data_start + (c-2)*spc`, e.g. for cluster 5:
`4080 + (5-2)*8 = 4104`.

This lookup computation is exactly what `next_cluster()` does. Worth noting is the
**sector cache** `fat_cached`: because consecutive clusters usually lie in the *same*
FAT sector (a 512-byte sector holds 128 entries), the cache saves
repeatedly reading the same block:

```c
static unsigned fat_cached = 0xFFFFFFFFu;        // last loaded FAT sector (none)

static unsigned next_cluster(unsigned c){
    unsigned fatsec = fat_start + (c*4u)/bps;     // which sector holds entry c?
    if(fatsec != fat_cached){                     // only load if not already in the buffer
        sd_read(fatsec, fatbuf);
        fat_cached = fatsec;
    }
    return u32(fatbuf + (c*4u)%bps) & 0x0FFFFFFFu; // 32-bit entry, upper 4 bits masked
}
```

💡 A 512-byte FAT sector holds `512/4 = 128` cluster entries. An unfragmented
file of up to 128 clusters (= 128·`spc`·512 bytes) will get its whole chain from **one**
cached FAT sector – `next_cluster` then reads from the card only once.

## K8.19 From the File Name to the Bytes – the Whole Path

Now the chain from "I am looking for `IMAGE`" to the last byte read. Five
steps, each with its formula:

| Step | Input | Formula / action | Output |
|---------|---------|-----------------|---------|
| 1. Find root | `rootclus` | walk the cluster chain from `rootclus` | directory sectors |
| 2. Find entry | 8.3 name (11 bytes) | compare each 32-byte entry with `nm11()` | matching 32-byte entry |
| 3. Read start cluster | entry | `(u16(d+20)<<16) \| u16(d+26)` | `fclus` |
| 4. Cluster → sector | `fclus`, `spc` | `data_start + (fclus-2)*spc` | first file sector |
| 5. Follow the chain | `fclus` | read `spc` sectors, then `next_cluster()` | file content |

**The 32-byte directory entry** – the fields the code touches:

| Offset | Length | Field | Code | Remark |
|--------|-------|------|------|-----------|
| `0x00` | 11 | name 8.3 | `d[0..10]` | padded with spaces; `d[0]==0x00` end, `0xE5` deleted |
| `0x0B` | 1 | attributes | `d[11]` | see below |
| `0x14` | 2 | start cluster **HIGH** | `u16(d+20)` | upper 16 bits (always 0 for FAT12/16) |
| `0x1A` | 2 | start cluster **LOW** | `u16(d+26)` | lower 16 bits |
| `0x1C` | 4 | file size | `u32(d+28)` | in bytes |

**Attribute byte `d[11]`:**

| Bit / value | Name | Meaning |
|------------|------|-----------|
| `0x01` | Read-Only | write-protected |
| `0x02` | Hidden | hidden |
| `0x04` | System | system file |
| `0x08` | Volume-ID | **volume label** (not a real entry) |
| `0x10` | Directory | **subdirectory** (instead of file) |
| `0x20` | Archive | modified since last backup |
| `0x0F` | (= RO+Hid+Sys+Vol) | **long-file-name part** → skip |

⚠️ Because the FAT32 start cluster is 32 bits wide, it sits in **two** fields:
upper 16 bits at `0x14`, lower at `0x1A`. The code puts them back together:
`(u16(d+20)<<16) | u16(d+26)`. In FAT12/16 the high word is always 0 – that is why
`fat_demo.c` got by with `u16(d+26)` alone.

**The complete read code** from `load_file()` – search the root, check the entry,
then stream the file's cluster chain to `dst`:

```c
static unsigned load_file(const char*name11, unsigned char*dst){
    unsigned cluster = rootclus, guard = 0;       // root is itself a cluster chain
    while(cluster>=2u && cluster<0x0FFFFFF8u && guard<100000u){
        for(unsigned s=0; s<spc; s++){            // all sectors of this root cluster
            sd_read(data_start + (cluster-2u)*spc + s, sec);
            for(int e=0; e<512; e+=32){           // 16 entries per sector (512/32)
                unsigned char*d = sec+e;
                if(d[0]==0x00u) return 0;          // 0x00 = end of directory -> not found
                if(d[0]==0xE5u) continue;          // 0xE5 = deleted entry
                if((d[11]&0x0Fu)==0x0Fu) continue; // attribute 0x0F = LFN part, not 8.3
                if(d[11]&0x08u) continue;          // 0x08 = volume label, no file
                if(nm11(d, name11)){               // compare 11-byte 8.3 name
                    unsigned fclus = (u16(d+20)<<16) | u16(d+26);  // start cluster (HIGH<<16 | LOW)
                    unsigned size  = u32(d+28);                    // file size
                    /* read the file's cluster chain to dst */
                    unsigned cl = fclus; unsigned char*p = dst;
                    while(cl>=2u && cl<0x0FFFFFF8u){               // until EOC (>=0x0FFFFFF8)
                        unsigned fsec = data_start + (cl-2u)*spc;  // cluster -> first sector
                        for(unsigned k=0;k<spc;k++){ sd_read(fsec+k, p); p+=512; } // spc sectors
                        cl = next_cluster(cl);                     // next cluster from the FAT
                    }
                    return size;
                }
            }
        }
        cluster = next_cluster(cluster);           // continue the root over several clusters
        guard++;                                   // infinite-loop brake
    }
    return 0;                                      // file not in root
}
```

🔧 Three robustness details that are easily overlooked: (1) The **root itself** is
continued via `next_cluster()` – a full directory outgrows one cluster.
(2) `guard` bounds the loop in case a FAT forms a ring due to bit errors. (3) The check `cl < 0x0FFFFFF8u` handles the **entire** EOC range
(`0x0FFFFFF8…0x0FFFFFFF`), not just the ideal value `0x0FFFFFFF`.

This is how `boot_sd.c` calls all of this during Linux boot – with the 8.3 names
padded to 11 bytes:

```c
unsigned ksz = load_file("IMAGE      ", (unsigned char*)0x80000000u);  // kernel -> SDRAM
unsigned dsz = load_file("BOARD   DTB", (unsigned char*)0x807F0000u);  // device tree
```

📐 `"IMAGE      "` is exactly 11 characters: `IMAGE` + 6 spaces (8-character name field
full, empty 3-character extension field). `"BOARD   DTB"` is `BOARD` + 3 spaces + `DTB` –
the dot of the extension is **not** stored in the 8.3 entry; only the field boundary
at byte 8 counts.

## K8.20 Long File Names (VFAT/LFN) – Briefly Explained

The real file name on the PC is often longer than 8.3 (`Bericht-2024.txt`). FAT32
solves this with **VFAT**: before the actual 8.3 entry stand one or more
pseudo-entries with the attribute **`0x0F`** (= read-only + hidden + system +
volume, a combination that a real entry would never have). Each LFN entry carries
**13 UTF-16 characters** of the name, distributed over three gaps of the 32-byte record:

| Offset in LFN entry | Content |
|-----------------------|--------|
| `0x00` | sequence number (last fragment marked with bit `0x40`) |
| `0x01…0x0A` | 5 UTF-16 characters |
| `0x0B` | attribute = `0x0F` (marks LFN) |
| `0x0D` | **checksum** of the associated 8.3 name |
| `0x0E…0x19` | 6 UTF-16 characters |
| `0x1C…0x1F` | 2 UTF-16 characters |

The fragments lie in **reverse order** before the 8.3 entry; the
checksum binds them to it. Our firmware **ignores** LFN entirely (the
line `if((d[11]&0x0Fu)==0x0Fu) continue;`) and searches only via the short 8.3 names
– which is why the boot file is deliberately called `IMAGE` and not `linux-image-6.x`. For
a pure boot loader this is the simplest robust choice.

## K8.21 Troubleshooting FAT/SD

| Symptom | Probable cause | Check / remedy |
|---------|-------------------------|-------------------|
| `SD nicht bereit (CTRL=…)` | card missing, `MISO` open, wiring, SPI clock too fast | pull-up on `MISO`; `DIV` large enough (≤ 400 kHz during init); insert the card; try `sd_init()` several times (ACMD41 takes ms) |
| `kein Dateisystem` | sector 0 is neither VBR (`0xEB/0xE9`) nor MBR with `55AA` | reformat the card with FAT32; check that CMD17 really reads block 0 (see the `cmd_arg` bug, K8.11) |
| `VBR ohne 55AA` | start LBA from the MBR wrong, or partition not FAT32 | check the partition type at `p0[4]` (`0x0C` = FAT32 LBA); verify start LBA `u32(sec+446+8)` |
| Mount ok, but `bps != 512` | card with 4 KB sectors / exotic format | only 512-byte sectors are supported – format differently |
| File "not found" | 8.3 name padded wrongly; exists only as LFN | exactly 11 bytes, with spaces; create the file in the root with a short name (`IMAGE`, `BOARD.DTB`) |
| File stops after one cluster | chain is not followed (only first cluster read) | use `next_cluster()` + EOC check `< 0x0FFFFFF8` (as in `load_file`) |
| Reads "block 255" instead of 0 | `cmd_arg` in the sim model built from the CRC byte instead of byte 4 | K8.11 – argument = command bytes **1..4**, not 1..3 + CRC |
| Wrong start cluster for large files | high word of the cluster forgotten | `(u16(d+20)<<16) \| u16(d+26)`, not just `u16(d+26)` |

---

*Back to the overview in [E3 – Graphics, Keyboard, SD Card, Ethernet](E3-grafik-tastatur-sd.md).*
