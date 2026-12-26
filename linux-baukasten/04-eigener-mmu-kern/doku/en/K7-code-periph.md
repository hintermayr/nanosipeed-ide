# K7 – PWM, SPI, I2C & I2S in code

This chapter is the **code walkthrough** for [E2](E2-pwm-spi-i2c-i2s.md): there we
*explained* the four interfaces, here we read the **actual source** line by line. The
focus is the memory-mapped peripheral controller `periph_mac.v` and the four cores
`pwm.v`, `spi_master.v`, `i2c_master.v` and `i2s_tx.v`
([from `src/cores`](../../../src/cores)). You see how the CPU writes a register over
the memory bus and how that turns into a pin wiggling – nothing hidden, nothing
invented: all offsets and signal names come straight from the code.

## K7.1 The controller header and the pins

```verilog
module periph_mac (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    // Pins
    output wire        pwm_out,
    output wire        spi_sck, spi_mosi,
    input  wire        spi_miso,
    output wire        i2c_scl,
    inout  wire        i2c_sda,
    output wire        i2s_bclk, i2s_lrck, i2s_sd
);
    wire [7:0] off = addr[7:0];
```
The controller hangs on the bus like any ordinary memory device: `wen`/`ren`
(write/read enable), `addr`, `wdata` in, `rdata` out – the same access style as
with the RAM from [Chapter K1](K1-code-rv32i.md). Outward it carries exactly the pins of
the four peripherals. The decisive line is the last one: only the **lower 8 address
bits** `off = addr[7:0]` select the register. The base address `0x0200_3000` has
already been stripped off by the bus decoder in front – inside the block only the
offset still matters.

## K7.2 The register map

The module header in the source documents the register map as a comment; it is at
the same time the decode table of the two `always` blocks. These offsets are real and
must appear exactly like this in the firmware:

| Offset | R/W | Name | Meaning |
|--------|-----|------|-----------|
| `0x00` | W | `PWM_DUTY` | `[7:0]` duty cycle 0..255 → `pwm_out` |
| `0x10` | W | `SPI_TX` | `[7:0]` send byte (starts transfer) |
| `0x14` | R | `SPI_STAT` | bit 8 = busy, `[7:0]` = last received byte |
| `0x20` | W | `I2C_ADDR` | `[6:0]` 7-bit slave address |
| `0x24` | W | `I2C_WDATA` | `[7:0]` byte to write |
| `0x28` | W | `I2C_CTRL` | bit 0 = `start_wr`, bit 1 = `start_rd` |
| `0x2C` | R | `I2C_STAT` | bit 9 = ackerr, bit 8 = busy, `[7:0]` = rdata |
| `0x30` | W | `I2S_SAMPLE` | `[15:0]` = left, `[31:16]` = right |

📐 The gaps (0x04..0x0C, 0x18..0x1C …) are intentional: four-byte word addresses with
a bit of room, so that further registers (e.g. SPI chip-select, I2C clock rate) can
fit in between later without renumbering everything.

## K7.3 Write and read decoding

The **write path** is a clocked `case` branch over `off`:

```verilog
    always @(posedge clk) begin
        spi_start <= 1'b0; i2c_swr <= 1'b0; i2c_srd <= 1'b0;
        if (!resetn) begin
            pwm_duty<=0; spi_tx<=0; i2c_addr<=0; i2c_wdata<=0; i2s_l<=0; i2s_r<=0;
        end else if (wen) case (off)
            8'h00: pwm_duty  <= wdata[7:0];
            8'h10: begin spi_tx <= wdata[7:0]; spi_start <= 1'b1; end
            8'h20: i2c_addr  <= wdata[6:0];
            8'h24: i2c_wdata <= wdata[7:0];
            8'h28: begin i2c_swr <= wdata[0]; i2c_srd <= wdata[1]; end
            8'h30: begin i2s_l <= wdata[15:0]; i2s_r <= wdata[31:16]; end
            default: ;
        endcase
    end
```
💡 Note the **first line in the block**: `spi_start`, `i2c_swr`, `i2c_srd` are driven
to 0 on *every* clock. Only when a matching write decode sets them to 1 in the same
clock (`0x10` or `0x28`) does a **one-clock pulse** arise. That is exactly the kind of
"start" impulse the cores expect – a permanent 1 signal would not bother them, but
the pulse is the clean start command. All other registers (`pwm_duty`,
`i2c_addr` …) are genuine holding registers that retain their value.

The **read path** is purely combinational – only SPI and I2C return status:

```verilog
    always @* begin
        case (off)
            8'h14: rdata = {23'b0, spi_busy, spi_rx};
            8'h2C: rdata = {22'b0, i2c_ackerr, i2c_busy, i2c_rdata};
            default: rdata = 32'd0;
        endcase
    end
```
At `0x14` the code packs `spi_busy` onto **bit 8** and the received byte onto
`[7:0]`. At `0x2C`, `i2c_busy` is on bit 8, `i2c_ackerr` on **bit 9**, the read byte
on `[7:0]`. This bit layout is the contract with the firmware from
[K7.5](#k75-spi-der-loopback-selbsttest) / [K7.8](#k78-i2c-treiber-und-der-slave-im-test).

## K7.4 The block diagram: from the bus to the pins

```mermaid
flowchart LR
    CPU[RV32I-Kern] -->|wen/ren addr wdata| BUS[Speicherbus]
    BUS --> PM[periph_mac.v<br/>off = addr 7:0]
    PM -->|pwm_duty| PWM[pwm.v]
    PM -->|spi_tx / start| SPI[spi_master.v]
    PM -->|addr/wdata/ctrl| I2C[i2c_master.v]
    PM -->|i2s_l / i2s_r| I2S[i2s_tx.v]
    PM -. rdata .- SPI
    PM -. rdata .- I2C
    PWM --> P1([pwm_out])
    SPI --> P2([sck / mosi / miso])
    I2C --> P3([scl / sda])
    I2S --> P4([bclk / lrck / sd])
```
The controller is a pure **distributor**: it splits the word access into offset +
data, feeds that to the four instances and, for SPI/I2C, collects the status back
in. The actual work – generating the clock, shifting bits – is done by the cores.

## K7.5 PWM: duty cycle from a single comparison

The smallest core is `pwm.v` – just a counter and a comparison:

```verilog
module pwm #(parameter BITS = 8) (
    input  wire            clk,
    input  wire [BITS-1:0] duty,
    output reg             out
);
    reg [BITS-1:0] cnt = 0;
    initial out = 1'b0;
    always @(posedge clk) begin
        cnt <= cnt + 1'b1;
        out <= (cnt < duty);
    end
endmodule
```
The 8-bit counter `cnt` runs **freely** from 0 to 255 and starts over. On every
clock, `out = (cnt < duty)`: as long as the counter is smaller than the duty, the
output is high. So over one full count period (256 clocks) the pin is high for `duty`
of 256 clocks – that is the **duty cycle**.

📐 From this it follows directly: `duty = 0` → pin permanently 0; `duty = 255` → pin
high 255/256 of the time (never quite 100 %). The PWM frequency is `clk / 256`. In
`periph_mac.v` the core is wired with exactly this register:

```verilog
    reg [7:0] pwm_duty;
    pwm #(.BITS(8)) u_pwm (.clk(clk), .duty(pwm_duty), .out(pwm_out));
```
So the firmware only has to write **a single register**:
```c
PWM_DUTY = 0x80u;      /* 128/256 = 50 % Tastgrad */
```
No start, no waiting – `pwm_out` changes from the next counter pass onward.

## K7.6 SPI master: the byte engine with clock divider

`spi_master.v` is an **SPI mode-0 master** (CPOL=0, CPHA=0): SCK rests at 0, MOSI
changes on the falling SCK edge, MISO is sampled on the rising edge, MSB first. The
state sits in four registers:

```verilog
    reg [15:0] dc = 0;              // halbe SCK-Periode
    reg [3:0]  bits = 0;           // verbleibende Bits
    reg [7:0]  shreg = 0;
    reg        run = 1'b0;
```
`dc` is the **clock divider** (countdown for half an SCK period), `bits` counts the
bits still to be transferred, `shreg` is the shift register, `run` says "transfer in
progress". The start sits in the `!run` branch:

```verilog
        if (!run) begin
            sck <= 1'b0;
            if (start) begin
                shreg <= tx; mosi <= tx[7];
                bits <= 4'd8; dc <= DIV - 1; sck <= 1'b0;
                run <= 1'b1; busy <= 1'b1;
            end
        end
```
When the **start pulse** from `periph_mac.v` arrives (write access to `0x10`), the
core loads the TX byte into the shift register, immediately puts the MSB on `mosi`,
sets the bit counter to 8 and asserts `busy = 1`. From here the engine runs on its
own.

```verilog
        end else if (dc != 0) begin
            dc <= dc - 16'd1;
        end else begin
            dc <= DIV - 1;
            if (!sck) begin
                sck <= 1'b1;                       // steigende Flanke: MISO abtasten
                shreg <= {shreg[6:0], miso};
            end else begin
                sck <= 1'b0;                       // fallende Flanke: nächstes Bit
                if (bits == 4'd1) begin
                    run <= 1'b0; busy <= 1'b0; mosi <= 1'b0;
                    rx <= shreg;                   // komplettes Byte
                end else begin
                    bits <= bits - 4'd1;
                    mosi <= shreg[7];
                end
            end
        end
```
The clock divider `dc` counts down **half** an SCK period (so the full period is
`2*DIV` clocks, instantiated in `periph_mac.v` with `DIV=8`). When it reaches 0 an
SCK edge happens:

- **rising edge** (`!sck`): SCK goes to 1, and the MISO bit is shifted into the shift
  register from the right (`{shreg[6:0], miso}`) – **simultaneous** read-in.
- **falling edge**: SCK goes to 0. If that was the last bit (`bits == 1`), the
  transfer ends: `run`/`busy` to 0, and the complete byte lands in `rx`. Otherwise
  the next output bit (`shreg[7]`) is placed on `mosi`.

⚠️ The byte travels **shift-and-rotate** through `shreg`: on read-in MISO is appended
at the back, on output the topmost bit is read. After 8 edge pairs `shreg` holds
exactly the received byte – which is why the code writes `rx <= shreg` only at the
very end.

## K7.7 SPI: the loopback self-test

In the driver `periph_demo.c` SPI is a single blocking function:

```c
static unsigned spi_xfer(unsigned b){
    SPI_TX = b;                       /* sendet + startet */
    while (SPI_STAT & 0x100u) { }     /* warten bis !busy (Bit8) */
    return SPI_STAT & 0xFFu;          /* empfangenes Byte */
}
```
Writing to `SPI_TX` (offset `0x10`) starts the transfer; the loop polls **bit 8** of
`SPI_STAT` (`0x100` = busy) until the engine is done; then `SPI_STAT & 0xFF` yields
the received byte. Exactly this bit layout was produced in the read path of
[K7.3](#k73-schreib-und-lesedekodierung).

The self-test uses **loopback**: on the board (or in the testbench) MISO is
connected to MOSI, so every byte sent must come back unchanged:

```c
    unsigned r1 = spi_xfer(0x3Cu); ps("SPI 0x3C -> "); ph(r1); pc('\n');
    chk("SPI-Loopback rx==tx (0x3C)", r1==0x3Cu);
    unsigned r2 = spi_xfer(0xA7u); chk("SPI-Loopback rx==tx (0xA7)", r2==0xA7u);
```
💡 Why does this work? Because the master puts out each MOSI bit on the falling edge
and reads in the MISO bit on the next rising edge. With a direct connection
`miso == mosi`, so the core shifts out exactly what it reads back in – `rx == tx`. If
this fails, either the clock divider or the edge assignment is wrong.

## K7.8 I2C master: START, STOP, ACK and one byte

`i2c_master.v` is **byte-oriented**: one command drives a whole transaction. There
are two start signals – `start_wr` (START, address+W, 1 data byte, STOP) and
`start_rd` (START, address+R, read 1 byte with NACK, STOP). SDA is open-drain, the
master drives SCL itself (no clock stretching). The FSM has seven states:

```verilog
    localparam S_IDLE=3'd0, S_STA=3'd1, S_SEND=3'd2, S_ACK=3'd3,
               S_RECV=3'd4, S_PACK=3'd5, S_STO=3'd6;
```
SDA is never actively driven to 1, only pulled to 0 or released – exactly as
open-drain requires:

```verilog
    reg        sda_oe = 1'b0;      // 1 => SDA aktiv auf 0 ziehen
    assign sda = sda_oe ? 1'b0 : 1'bz;
    wire sda_i = sda;
```
Each bit is split into **four quarter-phases** `ph` (0..3), each quarter-phase
lasting `DIV` clocks (`qt` is the quarter-phase timer). This lets START, data bit and
STOP be placed cleanly against the SCL levels. The **START** pulls SDA down while SCL
is high:

```verilog
            S_STA: case (ph)
                0: begin sda_oe <= 1'b0; scl <= 1'b1; end
                1: scl <= 1'b1;
                2: sda_oe <= 1'b1;                 // SDA fällt bei SCL=1 => START
                3: scl <= 1'b0;
            endcase
```
Sending a **data byte** (`S_SEND`): in phase 0 the master puts the topmost shift bit
on SDA (`sda_oe <= ~shft[7]`, i.e. pull to 0 when bit=0), clocks SCL high in phase 1
and low again in phase 3, then shifts in the next bit:

```verilog
            S_SEND: case (ph)
                0: begin scl <= 1'b0; sda_oe <= ~shft[7]; end
                1: scl <= 1'b1;
                2: ;
                3: begin scl <= 1'b0; shft <= {shft[6:0], 1'b0}; bcnt <= bcnt + 4'd1; end
            endcase
```
Checking the **ACK** (`S_ACK`): the master releases SDA and looks whether the slave
pulled it down in phase 2 (while SCL is high). If SDA is still high then, the ACK is
missing → `ackerr`:

```verilog
            S_ACK: case (ph)
                0: begin scl <= 1'b0; sda_oe <= 1'b0; end   // SDA freigeben
                1: scl <= 1'b1;
                2: if (sda_i) ackerr <= 1'b1;               // kein ACK
                3: scl <= 1'b0;
            endcase
```
When **reading** (`S_RECV`) the master samples SDA in phase 2 and shifts the bit into
the `shft` register; the **STOP** lets SDA rise again while SCL is high:

```verilog
            S_STO: case (ph)
                0: begin scl <= 1'b0; sda_oe <= 1'b1; end   // SDA low
                1: scl <= 1'b1;
                2: sda_oe <= 1'b0;                 // SDA steigt bei SCL=1 => STOP
                3: scl <= 1'b1;
            endcase
```
The **step chain** connects these states. When a primitive is finished
(`prim_done`), a `step` counter advances – separately for writing and reading:

```verilog
                if (!reading) begin
                    case (step + 3'd1)
                        1: begin st <= S_SEND; shft <= {addr_r, 1'b0}; end  // Adr+W
                        2: st <= S_ACK;
                        3: begin st <= S_SEND; shft <= wdata_r; end         // Datenbyte
                        4: st <= S_ACK;
                        5: st <= S_STO;
                        default: begin st <= S_IDLE; busy <= 1'b0; end
                    endcase
                end else begin
                    case (step + 3'd1)
                        1: begin st <= S_SEND; shft <= {addr_r, 1'b1}; end  // Adr+R
                        2: st <= S_ACK;
                        3: st <= S_RECV;
                        4: st <= S_PACK;                                    // NACK vom Master
                        5: st <= S_STO;
                        default: begin st <= S_IDLE; busy <= 1'b0; end
                    endcase
                end
```
💡 When writing, the master appends the R/W bit as `{addr_r, 1'b0}` to the 7-bit
address, when reading as `{addr_r, 1'b1}`. After the read byte it sends a **NACK**
(`S_PACK`), because only a single byte is fetched – this signals "enough" to the
slave. Then STOP, back to `S_IDLE`, `busy = 0`.

## K7.9 I2C: the transaction flow

```mermaid
sequenceDiagram
    participant M as Master (i2c_master.v)
    participant S as Slave (0x50)
    Note over M,S: i2c_write(0x50, 0x42)
    M->>S: START
    M->>S: Adresse 0x50 + W  (S_SEND)
    S-->>M: ACK (SDA low)     (S_ACK)
    M->>S: Datenbyte 0x42     (S_SEND)
    S-->>M: ACK (SDA low)     (S_ACK)
    M->>S: STOP
    Note over M,S: i2c_read(0x50) -> 0xA5
    M->>S: START
    M->>S: Adresse 0x50 + R   (S_SEND)
    S-->>M: ACK               (S_ACK)
    S->>M: Datenbyte 0xA5     (S_RECV)
    M-->>S: NACK              (S_PACK)
    M->>S: STOP
```

## K7.10 I2C driver and the slave under test

In the driver the transaction is mirrored in two short functions. The bit layout is
again the one from [K7.3](#k73-schreib-und-lesedekodierung): busy = bit 8, ackerr =
bit 9:

```c
static int i2c_write(unsigned addr, unsigned data){
    I2C_ADDR = addr; I2C_WDATA = data; I2C_CTRL = 1u;   /* start_wr */
    while (I2C_STAT & 0x100u) { }                        /* busy */
    return !(I2C_STAT & 0x200u);                         /* 1 = ACK ok (kein ackerr) */
}
static unsigned i2c_read(unsigned addr){
    I2C_ADDR = addr; I2C_CTRL = 2u;                      /* start_rd */
    while (I2C_STAT & 0x100u) { }
    return I2C_STAT & 0xFFu;
}
```
`I2C_CTRL = 1` sets bit 0 (`start_wr`), `I2C_CTRL = 2` sets bit 1 (`start_rd`) –
exactly the decode at offset `0x28`. It is tested against `i2c_slave_model.v`
(address `0x50`, fixed read byte `0xA5`):

```c
    int ackw = i2c_write(0x50u, 0x42u);
    chk("I2C-Write ACK (Adr 0x50)", ackw);
    unsigned rd = i2c_read(0x50u);
    chk("I2C-Read == 0xA5", rd==0xA5u);
```

⚠️ **The pitfall from the project – ACK-clock off-by-one (`st=7`).** The slave model
carries a state counter `st` whose comment only lists states 0..6. When writing,
however, a **special case** arises: after the address ACK there is one more SCL clock
before the write data begins – if the slave counted this clock as a data bit, it
would be off by **one bit** (off-by-one). This is solved with the extra state `st=7`,
which skips exactly this one ACK clock:

```verilog
    always @(posedge scl) begin
        case (st)
            1: begin ... if (bitc==7) begin rw<=sda_s; st<=2; end end
            7: begin st<=3; bitc<=0; end          // ACK-Takt ueberspringen
            3: begin ... /* Schreibdaten */ end
        endcase
    end
    ...
            2: begin // ACK der Adresse
                 if (shin[7:1]==ADDR) begin drive_low<=1'b1;
                     if (rw) begin st<=5; bitc<=0; ... end
                     else      begin st<=7; bitc<=0; end   // 7 = ACK-Takt ueberspringen
```
After a successful address ACK, when **writing** the model jumps to `st=7` (idle for
one clock), and only then to `st=3` (read data in). Without this extra state the first
write data bit would be swallowed and `0x42` would never arrive correctly. This is a
pure **simulation-model detail** – the master itself does not have this bug – but it
is guaranteed to cost you an hour when rebuilding the slave if you overlook it.

🔧 **Verification:** with this corrected slave the overall test passes cleanly:
```bash
./sim_periph.sh      # erwartet: PASS 4/4 (Firmware) + TB-PASS 3/3
```
The **4/4** from the firmware are SPI loopback (0x3C, 0xA7), I2C write-ACK and
I2C-read==0xA5; the **3/3** from the testbench (`tb_periph.v`) check the PWM duty
cycle, I2S activity and the rest of the pin movement. Both counters are currently
green.

## K7.11 I2S transmitter: BCLK, LRCK and SD generated by itself

`i2s_tx.v` serializes a **stereo 16-bit sample** in the I2S standard format and
generates the bit clock (BCLK) and channel clock (LRCK) for it itself:

```verilog
    reg [15:0] dcnt;      // Taktteiler für BCLK
    reg [5:0]  bitc;      // Bitzähler 0..31 (16 L + 16 R)
    reg [31:0] shreg;     // {L[15:0], R[15:0]} MSB-first
```
The clock divider `dcnt` halves the system clock down to BCLK (`BCLK = clk / (2*DIV)`,
in `periph_mac.v` with `DIV=4`). `bitc` counts 32 bits per frame (16 left + 16
right), `shreg` holds both samples back to back. The heart is in the BCLK edge:

```verilog
            dcnt <= 0;
            bclk <= ~bclk;
            if (bclk) begin                 // fallende BCLK-Flanke: nächstes Bit
                if (bitc == 6'd0) begin      // Frame-Anfang: Samples laden
                    shreg <= {sample_l, sample_r};
                    frame_stb <= 1'b1;
                end
                sd   <= shreg[31];           // MSB zuerst
                shreg<= {shreg[30:0], 1'b0};
                lrck <= (bitc >= 6'd16);     // low = links, high = rechts
                bitc <= (bitc == 6'd31) ? 6'd0 : bitc + 6'd1;
            end
```
💡 Whenever `bclk` was just high (i.e. on the **falling** edge), a new bit is placed
on `sd` – MSB first out of the shift register. At the start of the frame
(`bitc == 0`) the current samples `{sample_l, sample_r}` are loaded and `frame_stb`
is pulsed (a "fetch new sample" signal for a later sample generator). `lrck` is low
for the first 16 bits (left channel) and high for the second 16 (right channel) –
exactly the LRCK convention from [E2.4](E2-pwm-spi-i2c-i2s.md#e24-i2s--digitaler-ton).

In `periph_mac.v` both channels are fed from a single 32-bit register:

```verilog
    reg [15:0] i2s_l, i2s_r; wire i2s_fstb;
    i2s_tx #(.DIV(4)) u_i2s (.clk(clk), .resetn(resetn), .sample_l(i2s_l), .sample_r(i2s_r),
        .bclk(i2s_bclk), .lrck(i2s_lrck), .sd(i2s_sd), .frame_stb(i2s_fstb));
```
The firmware streams a stereo sample with **one** write access (offset `0x30`,
`[15:0]` left, `[31:16]` right):

```c
    I2S_SAMPLE = (0x5678u << 16) | 0x1234u;   /* L=0x1234, R=0x5678 */
```
The core serializes the sample on its own from the next frame onward; the testbench
observes the bit sequence on `sd`. For actual sound, an external I2S DAC (e.g.
PCM5102) is attached to `bclk`/`lrck`/`sd`, fed at the sample-rate clock from a sine
table (via a timer interrupt).

## K7.12 Summary

- **`periph_mac.v`** is a lean distributor: `off = addr[7:0]` selects the register, a
  clocked `case` writes, a combinational `case` reads. The start signals of SPI/I2C
  are one-clock pulses (predriven to 0 on every clock).
- **PWM** is a counter + a comparison `out = (cnt < duty)` – one register is enough.
- **SPI** is a byte engine with a half-period clock divider `dc`: MOSI on the falling,
  MISO on the rising SCK edge, `busy`/`rx` as the contract to the firmware; the
  loopback test checks `rx == tx`.
- **I2C** splits every bit into four quarter-phases and runs, via the `step` chain,
  START → address → ACK → data → ACK/STOP; `ackerr` reports a missing ACK.
- **I2S** generates BCLK/LRCK itself and shifts 32 bits per frame (16 L + 16 R)
  MSB-first onto SD.
- **⚠️ Lesson:** the I2C **slave model** needed the extra state `st=7` to skip the ACK
  clock (off-by-one), otherwise it swallows the first data bit. With the correction
  the self-test stands green at **4/4 + 3/3**.

The overview of all four interfaces with the hardware background (transceivers,
pull-ups, DAC, driver/stack idea) is in [E2 – PWM, SPI, I2C, I2S](E2-pwm-spi-i2c-i2s.md).

---

*Continue with the next code walkthrough.*
