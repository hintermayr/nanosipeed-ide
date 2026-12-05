# S10 – Adding Your Own Peripheral (From Idea to Tested Driver)

By now the home-built RISC-V has gained quite a range of peripherals:
UART, GPIO, PWM/SPI/I2C/I2S (`periph_mac.v`, [E2](E2-pwm-spi-i2c-i2s.md)), CAN
(`can_mac.v`), SD card (`sd_mac.v`) and Ethernet (`eth_mac.v`). What looks at first
glance like four very different building blocks in truth **always follows
the same recipe**. Once you have understood this recipe, you can bolt on
any new block in an afternoon – from a counter via a
display controller to a crystal frequency meter.

This chapter distills the pattern from the project's existing real controllers
and applies it step by step to a **new, small
teaching example**: a memory-mapped **running-light/blink controller**. At the end
you will have a Verilog wrapper, a C driver, a testbench and the path onto the
board.

> ⚠️ **Note:** The `blink_mac` block in this chapter is a *teaching example*
> devised specially for this guide. It is **not** part of the real
> project code – unlike `eth_mac.v`, `sd_mac.v`, `can_mac.v` and
> `periph_mac.v`, from which the pattern is taken. The code is nevertheless complete and
> runnable in the style of the project; you can adopt it 1:1.

## S10.1 The recipe that is always the same

Every peripheral in the project comes about in the same seven steps. Once
internalized, this becomes routine:

```mermaid
graph TD
    A["1. Logic core<br/>(if needed src/cores/*.v)<br/>e.g. pwm.v, spi_master.v, can_tx.v"]
      --> B["2. Memory-mapped wrapper<br/>*_mac.v at a base address<br/>registers via off = addr[7:0]"]
    B --> C["3. Integration into the SoC bus<br/>is_* decoding + rdata mux<br/>(see V7)"]
    C --> D["4. C driver<br/>#define of the registers (volatile)<br/>convenient driver functions"]
    D --> E["5. Testbench + model<br/>tb_*.v (+ behavioral model<br/>of the counterpart)"]
    E --> F["6. sim_*.sh<br/>build firmware -> iverilog -> vvp<br/>PASS/FAIL automatically"]
    F --> G["7. Pins in .cst + bitstream<br/>IO_LOC/IO_PORT, build_board.sh<br/>(see S4)"]
```

| Step | File(s) in the project | real example |
|------|------------------------|--------------|
| 1 Logic core | `src/cores/*.v` | `pwm.v`, `spi_master.v`, `i2c_master.v`, `can_tx.v`/`can_rx.v`, `sd_spi.v` |
| 2 Wrapper | `*_mac.v` | `periph_mac.v`, `can_mac.v`, `sd_mac.v`, `eth_mac.v` |
| 3 Bus | `soc_*_board.v` / `soc_linux_top32.v` | `is_eth`, `is_clint`, … + `sc_rdata` mux |
| 4 Driver | `*_demo.c` | `periph_demo.c`, `web_demo.c` |
| 5 Testbench | `tb_*.v` + `*_model.v` | `tb_web.v` + `w5500_model.v`, `i2c_slave_model.v` |
| 6 Sim script | `sim_*.sh` | `sim_web.sh`, `sim_periph.sh` |
| 7 Board | `*.cst` + `build_*.sh` | `soc_core_board.cst`, `build_board.sh` |

Not every block needs all steps: a simple building block (like our
blink example) gets by without a separate core, and a block without an external
counterpart needs no behavioral model. The framework stays identical.

## S10.2 The anatomy of a `*_mac` wrapper

Before we build one ourselves, let's look at what **all** real wrappers
have in common. Take `eth_mac.v` as the blueprint. Every `*_mac` block has exactly
the same outer skin:

```verilog
module eth_mac #(parameter DIV = 4) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,      // Schreibfreigabe (vom Bus)
    input  wire        ren,      // Lesefreigabe  (vom Bus)
    input  wire [31:0] addr,     // volle CPU-Adresse
    input  wire [31:0] wdata,    // zu schreibende Daten
    output reg  [31:0] rdata,    // gelesene Daten (zum Bus)
    // ... danach die geraetespezifischen Pins (SPI, CAN, SD, ...) ...
);
    wire [7:0] off = addr[7:0];  // Register-Offset innerhalb des Blocks
```

These are the **always-identical bus signals** (`clk`, `resetn`, `wen`, `ren`,
`addr`, `wdata`, `rdata`) plus the device-specific pins. And the crucial
line: `wire [7:0] off = addr[7:0]`. Only the lowest 8 bits of the address select
the register *within* the block – which block is meant at all is
decided by the bus further up (`is_*`, S10.5). As a result every wrapper sees its
registers at `0x00`, `0x04`, `0x08`, … – independent of its base address.

Inside there are then **two** always blocks, and they look the same in *every* `*_mac`:

1. A **clocked** block (`always @(posedge clk)`) for **writing**: a
   `case (off)` branch that, on `wen`, sets the write registers or
   kicks off actions. This is also where default pulses (`bstart <= 1'b0;` or
   `spi_start <= 1'b0;`) and the reset live.
2. A **combinational** block (`always @*`) for **reading**: a second
   `case (off)` that fills `rdata` with status or data depending on the offset and
   otherwise returns `0`.

In `eth_mac.v` this looks like this (abridged):

```verilog
always @(posedge clk) begin
    if (!resetn) begin ... end
    else begin
        bstart <= 1'b0;                  // Default: Puls nur 1 Takt
        if (wen) case (off)
            8'h00: begin txbyte <= wdata[7:0]; bstart <= 1'b1; busy <= 1'b1; end
            8'h04: eth_cs <= ~wdata[0];
            default: ;
        endcase
        // ... Byte-Engine ...
    end
end

always @(*) begin
    rdata = 32'd0;
    if (ren) case (off)
        8'h00: rdata = {24'd0, rxb};     // zuletzt empfangenes Byte
        8'h08: rdata = {31'd0, busy};    // Status
        default: rdata = 32'd0;
    endcase
end
```

💡 **The register-map convention.** All real blocks name their registers
after a small, recurring vocabulary – mostly three roles:

| Role | Meaning | real example |
|------|---------|--------------|
| **DATA** | payload data in/out | `eth` 0x00 DATA, `sd` 0x0C BUFDATA, `periph` 0x30 I2S_SAMPLE |
| **CTRL** | commands/start bits | `sd` 0x00 CTRL, `can` 0x10 TX_START, `periph` 0x28 I2C_CTRL |
| **STAT** | status/busy/ready/error | `eth` 0x08 STAT, `sd` 0x00 STAT, `can` 0x14 RX_STAT |

Two subtleties worth knowing:

- **Same address, two meanings.** `eth_mac` puts at `0x00` *write* =
  send byte and *read* = received byte. `sd_mac` puts at `0x00` *write* =
  CTRL and *read* = STAT. This is allowed because the write path (`wen` block) and
  the read path (`ren` block) are separate. It saves addresses.
- **Start bits are one-clock pulses.** `bstart`, `spi_start`, `tx_start`, `i2c_swr`
  are set to `0` by default at the beginning of the block and to `1` in the `case` for exactly one
  clock. That way a single write access triggers exactly one action.

## S10.3 Designing the teaching example: a blink/running-light controller

Now we build one ourselves. The task: a block that, on command, sends a **running light**
across the board LEDs (a wandering "on" bit), takes the **speed** from
a register, **counts completed runs** and, on the side, lets you set the
LEDs **directly** as well. Small enough to fit everything into one wrapper –
big enough to show all four register roles (DATA/CTRL/STAT + a counter) and
a clean **busy/ready handshake**.

📐 **Register map** (base `0x0200_6000`, `off = addr[7:0]`):

| Offset | R/W | Name | Meaning |
|--------|-----|------|---------|
| `0x00` | W | `CTRL` | bit0 = start (one running-light pass), bit1 = clr (counter + LEDs to 0) |
| `0x00` | R | `STAT` | bit0 = busy (running light is currently active) |
| `0x04` | W | `DIV` | [15:0] step duration in clocks (blink speed) |
| `0x08` | R | `COUNT` | completed passes (32 bits) |
| `0x0C` | RW | `LED` | [5:0] direct LED bits (effective only when **not** busy) |

Note how this fits into the real vocabulary: `CTRL`/`STAT` share
`0x00` as in `sd_mac`, `busy` sits in STAT bit0 as in `eth`/`sd`, and `COUNT`
is a read-only counter value like `RX_ID`/`RX_DATA` in `can_mac`.

We choose the **free base address** `0x0200_6000` in the UART/peripheral window
`0x0200_xxxx`, above the blocks already occupied (UART `0x0200_0xxx`, CAN
`0x0200_2xxx`, periph `0x0200_3xxx`, SD `0x0200_4xxx`, Ethernet `0x0200_5xxx`).
Each block gets its own 4 KiB window (`addr[31:12]`) so that decoding
stays simple (S10.5).

## S10.4 Step 2: The wrapper `blink_mac.v`

Here is the complete wrapper – the same outer skin and the same two
always blocks as in `eth_mac`, only with our running-light logic in between:

```verilog
// blink_mac.v – LEHRBEISPIEL (nicht Teil des realen Projektcodes!)
// Memory-mapped Lauflicht-/Blink-Controller fuer den eigenen RISC-V-SoC.
// Registerkarte (Basis 0x0200_6000, off = addr[7:0]):
//   0x00 W  CTRL   Bit0=start (ein Lauflicht-Durchlauf), Bit1=clr
//   0x00 R  STAT   Bit0=busy  (Lauflicht laeuft gerade)
//   0x04 W  DIV    [15:0] Schrittdauer in Takten
//   0x08 R  COUNT  abgeschlossene Durchlaeufe (32 Bit)
//   0x0C RW LED    [5:0] direkte LED-Bits (nur wenn !busy)
`default_nettype none

module blink_mac #(parameter N = 6) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    output wire [N-1:0] blink_led          // -> Board-LEDs / Header-Pins
);
    wire [7:0] off = addr[7:0];

    // ---- interne Register / Zustand ----
    reg [15:0] div;                        // Schrittdauer
    reg [15:0] divcnt;                     // Vorteiler-Zaehler
    reg [N-1:0] led_reg;                   // aktuelles LED-Muster
    reg [$clog2(N):0] pos;                 // Position des wandernden Bits
    reg [31:0] runs;                       // abgeschlossene Durchlaeufe
    reg        busy;                       // Lauflicht laeuft

    assign blink_led = led_reg;

    // ---- getakteter Block: Schreiben + Lauflicht-FSM ----
    always @(posedge clk) begin
        if (!resetn) begin
            div <= 16'd270000;             // ~10 ms bei 27 MHz
            divcnt <= 16'd0; led_reg <= {N{1'b0}};
            pos <= 0; runs <= 32'd0; busy <= 1'b0;
        end else begin
            // --- Registerzugriffe ---
            if (wen) case (off)
                8'h00: begin
                    if (wdata[0] && !busy) begin        // start (nur wenn frei)
                        busy    <= 1'b1;
                        pos     <= 0;
                        divcnt  <= div;
                        led_reg <= {{(N-1){1'b0}}, 1'b1}; // erstes Bit an
                    end
                    if (wdata[1]) begin runs <= 32'd0; led_reg <= {N{1'b0}}; end
                end
                8'h04: div <= wdata[15:0];
                8'h0C: if (!busy) led_reg <= wdata[N-1:0];
                default: ;
            endcase
            // --- Lauflicht-FSM (laeuft, solange busy) ---
            if (busy) begin
                if (divcnt != 16'd0) divcnt <= divcnt - 16'd1;
                else begin
                    divcnt <= div;
                    if (pos == N-1) begin               // letzte Position erreicht
                        busy    <= 1'b0;                 // fertig
                        led_reg <= {N{1'b0}};
                        runs    <= runs + 32'd1;
                    end else begin
                        pos     <= pos + 1'b1;
                        led_reg <= (1 << (pos + 1));     // Bit weiterschieben
                    end
                end
            end
        end
    end

    // ---- kombinatorischer Block: Lesen ----
    always @(*) begin
        rdata = 32'd0;
        if (ren) case (off)
            8'h00: rdata = {31'd0, busy};               // STAT
            8'h08: rdata = runs;                         // COUNT
            8'h0C: rdata = {{(32-N){1'b0}}, led_reg};    // LED zurueckgelesen
            default: rdata = 32'd0;
        endcase
    end
endmodule
```

Compare line by line with `eth_mac.v` – it is the same skeleton:

- `wire [7:0] off = addr[7:0];` → register selection.
- Clocked block with `if (wen) case (off)` → writing/commands.
- `busy <= 1'b1` at start, `busy <= 1'b0` at the end → the **handshake**, exactly as
  `eth_mac` wraps its `busy` around the SPI byte engine.
- Combinational block with `rdata = 32'd0; if (ren) case (off)` → reading.

⚠️ **Pitfall – the busy/ready handshake must be gap-free.** `busy` is set in *one*
place (start) and cleared again in *one* place (last position). There is
no path on which `busy` gets stuck. Always check this: every device whose
driver waits with `while (STAT & busy) {}` (SPI, I2C, SD, Ethernet – and here
our blink) freezes the CPU **forever** if `busy` never goes back. In
`eth_mac` the byte engine sets `busy <= 1'b0` exactly at the last bit
(`if (bbit == 4'd1)`); we do the same at `pos == N-1`.

## S10.5 Step 3: Hooking into the SoC bus

Now the block gets its base address. This is the step that is most often
forgotten – and without it the wrapper is never addressed. [Deep Dive
V7](V7-soc-bus-detail.md) explains the bus fabric in detail; here are the
three concrete steps using `soc_core_board.v` as the example.

```mermaid
graph LR
    CPU["rv32ima_mmu_core<br/>mem_addr / mem_wdata<br/>mem_wstrb / mem_rdata"]
      --> DEC{"Address decoder<br/>is_* = comparison on<br/>mem_addr[31:12]"}
    DEC -->|is_ram| RAM[Boot BRAM<br/>bram_do]
    DEC -->|is_utx / is_gpio| UART[UART / GPIO]
    DEC -->|"is_blink<br/>(0x02006)"| NEU["blink_mac<br/>(NEW)<br/>blink_rdata"]
    RAM --> MUX["rdata mux<br/>sel_ram ? bram_do :<br/>sc_rdata"]
    UART --> MUX
    NEU --> MUX
    MUX --> CPU
```

**(a) Add the address decoding.** To the existing `is_*` wires, one
for our 4 KiB window is added (exactly in the style of `is_eth` from `tb_web.v`,
which checks `mem_addr[31:12] == 20'h02005`):

```verilog
wire is_blink = (mem_addr[31:12] == 20'h02006);   // 0x0200_6xxx
```

**(b) Create the instance** and wire it to the bus signals. `wen`/`ren`
is formed from "addressed **and** access in progress **and** direction matches" –
the same expression as for `eth_mac` in `tb_web.v`
(`.wen(is_eth && access && we)`):

```verilog
wire [31:0] blink_rdata;
wire [5:0]  blink_led;
blink_mac #(.N(6)) u_blink (
    .clk(clk), .resetn(resetn),
    .wen(is_blink && access &&  is_write),
    .ren(is_blink && access && !is_write),
    .addr(mem_addr), .wdata(mem_wdata), .rdata(blink_rdata),
    .blink_led(blink_led)
);
```

**(c) Include it in the rdata mux.** In the board SoC the clocked block collects the
read data of the non-BRAM slaves in `sc_rdata`. An `else if` is added there:

```verilog
// im Lese-Zweig (if (!is_write) ...):
else if (is_blink) sc_rdata <= blink_rdata;
```

⚠️ **The most common pitfall of all: forgetting the rdata mux.** You can have `is_blink`
and the instance wired perfectly – if `blink_rdata` does **not** flow into the
`sc_rdata` cascade, the CPU always reads `0` at `COUNT`/`STAT`, the
driver hangs in its `while (busy)` loop, and you search for the error for
hours in the wrapper, where there is none. Remember: **decoding, instance and
rdata mux are a triad** – all three or none. (Details on why the
`sel_ram` mux treats the BRAM separately are in [V7](V7-soc-bus-detail.md), Pitfall 1.)

💡 **BSRAM inference – only relevant if your block contains memory.** Our
blink block has only individual registers, so it's not an issue. But if your peripheral
contains a real **buffer memory** (like `sd_mac` with its 512-byte block buffer),
the same rule applies as for the boot RAM: a **clocked, unconditional
read port** (`do <= mem[idx];` outside any `if` condition) and the attribute
`(* syn_ramstyle = "block_ram" *)`, otherwise the memory turns into distributed LUT-RAM
and utilization explodes (149 % instead of 27 %, see [S4](S4-bitstream-board.md)
and [V7](V7-soc-bus-detail.md)).

## S10.6 Step 4: The C driver

The driver is built the same way for all blocks: one `#define` per register pointing to
a `volatile` pointer, plus a few convenient functions on top. The `volatile` is
**mandatory** here – it tells the compiler that every access touches real hardware
and must not be optimized away or merged (in detail in
[G10](G10-volatile-und-mmio.md)). `web_demo.c` already accesses `eth_mac` this way;
we do it the same way:

```c
/* blink_demo.c – Treiber + Demo fuer den Lauflicht-Controller (Lehrbeispiel). */
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }

/* --- blink_mac --- */
#define BLINK 0x02006000u
#define BLINK_CTRL  (*(volatile unsigned*)(BLINK+0x00u))   /* W: Bit0=start,Bit1=clr */
#define BLINK_STAT  (*(volatile unsigned*)(BLINK+0x00u))   /* R: Bit0=busy           */
#define BLINK_DIV   (*(volatile unsigned*)(BLINK+0x04u))   /* W: step duration       */
#define BLINK_COUNT (*(volatile unsigned*)(BLINK+0x08u))   /* R: passes              */
#define BLINK_LED   (*(volatile unsigned*)(BLINK+0x0Cu))   /* RW: direct LED bits    */

/* convenient driver functions (the "stack" principle, cf. E2.6) */
static void     blink_speed(unsigned div){ BLINK_DIV = div; }
static void     blink_set(unsigned bits)  { BLINK_LED = bits & 0x3Fu; }
static unsigned blink_runs(void)          { return BLINK_COUNT; }
static void     blink_once(void){
    BLINK_CTRL = 1u;                 /* start */
    while (BLINK_STAT & 1u) { }      /* wait for !busy (handshake!) */
}

void main(void){
    ps("\n== Blink-Controller-Demo ==\n");
    blink_speed(270000u);            /* ~10 ms per step */
    blink_set(0x2Au);                /* direct: pattern 101010 */
    for (int i = 0; i < 3; i++) blink_once();   /* 3 running-light passes */
    ps("Durchlaeufe: ");
    { unsigned v = blink_runs(); char b[10]; int n=0;
      if(!v) pc('0'); while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }
    ps("\nFERTIG.\n"); pc('$');
    for(;;){}
}
```

Note the `while (BLINK_STAT & 1u) { }` in `blink_once()` – that is exactly the
`while (ETH_STAT & 1u) { }` from the `spi()` function in `web_demo.c`. This very
waiting on the `busy` bit is the reason why the handshake in the wrapper (S10.4)
must be gap-free.

## S10.7 Steps 5+6: Testbench, model and `sim_*.sh`

Every peripheral is verified in simulation **before** going on the board (in detail in
[S9](S9-simulation-und-test.md)). There are two flavors:

1. **Direct register testbench** – the testbench pokes the registers itself, without a
   CPU. Ideal for a small, self-contained block like ours.
2. **Firmware-in-sim** – the real CPU runs the C driver, just as `tb_web.v` runs the
   `web_demo.c` web server against a `w5500_model.v`. Necessary as soon as
   an **external counterpart** takes part (W5500, I2C slave, CAN node).

Our blink block drives only LEDs (pure output, no counterpart), so
flavor 1 suffices – a self-checking testbench in the style of the "TB-PASS" principle from
[E2](E2-pwm-spi-i2c-i2s.md):

```verilog
`timescale 1ns/1ps
`default_nettype none
// tb_blink.v – direkte Registertestbench fuer blink_mac (Lehrbeispiel).
module tb_blink;
    reg clk=0; always #5 clk=~clk;
    reg resetn=0; initial begin repeat(5) @(posedge clk); resetn=1; end

    reg         wen=0, ren=0, is_write=0;
    reg  [31:0] addr=0, wdata=0;
    wire [31:0] rdata;
    wire [5:0]  led;
    blink_mac #(.N(6)) dut (.clk(clk), .resetn(resetn), .wen(wen), .ren(ren),
        .addr(addr), .wdata(wdata), .rdata(rdata), .blink_led(led));

    // kleine Helfer fuer Bus-Zugriffe
    task wr(input [7:0] off, input [31:0] d);
        begin @(posedge clk); addr<={24'h020060,off}; wdata<=d; wen<=1;
              @(posedge clk); wen<=0; end
    endtask
    task rd(input [7:0] off, output [31:0] d);
        begin @(posedge clk); addr<={24'h020060,off}; ren<=1;
              @(posedge clk); #1 d=rdata; ren<=0; end
    endtask

    integer pass=0, fail=0; reg [31:0] v;
    initial begin
        wait(resetn); @(posedge clk);
        // Test 1: DIV klein setzen, starten, busy muss kommen
        wr(8'h04, 32'd3);               // sehr schnelle Schritte
        wr(8'h00, 32'd1);               // start
        rd(8'h00, v);                   // STAT lesen
        if (v[0]) begin $display("TB1 ok: busy nach Start"); pass=pass+1; end
        else      begin $display("TB1 FAIL: nicht busy");    fail=fail+1; end
        // Test 2: warten bis Durchlauf fertig (busy faellt)
        begin : wait_done integer t;
            for (t=0; t<1000; t=t+1) begin rd(8'h00,v); if(!v[0]) disable wait_done; end
        end
        if (!v[0]) begin $display("TB2 ok: busy wieder 0"); pass=pass+1; end
        else       begin $display("TB2 FAIL: busy haengt");  fail=fail+1; end
        // Test 3: COUNT muss jetzt 1 sein
        rd(8'h08, v);
        if (v==32'd1) begin $display("TB3 ok: COUNT=1"); pass=pass+1; end
        else          begin $display("TB3 FAIL: COUNT=%0d",v); fail=fail+1; end
        $display("TB-PASS %0d/%0d", pass, pass+fail);
        $finish;
    end
    initial begin #2000000; $display("TIMEOUT"); $finish; end
endmodule
```

The sim script follows `sim_web.sh` – only without the firmware step, because the testbench
needs no CPU:

```bash
#!/usr/bin/env bash
# sim_blink.sh – verifiziert blink_mac direkt (Lehrbeispiel).
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
echo "== Sim blink_mac =="
"$TC/iverilog" -g2012 -o tbblink.vvp tb_blink.v blink_mac.v
"$TC/vvp" tbblink.vvp
rm -f tbblink.vvp
```

**Expected output:**

```
== Sim blink_mac ==
TB1 ok: busy nach Start
TB2 ok: busy wieder 0
TB3 ok: COUNT=1
TB-PASS 3/3
```

🔧 **Verification principle.** Check exactly the three things the driver
relies on: (1) after `start`, STAT reports `busy` – otherwise `while(busy)` would run
straight through. (2) `busy` falls again – otherwise the CPU hangs. (3) The counter value
is right – otherwise the rdata mux is wrong. You ask the same three questions for every
`*_mac`: *Does the action start? Does it end cleanly? Does the data come back?*

If you additionally want to test the **whole path** including CPU and driver (flavor
2), you build a `tb_blink_fw.v` following the pattern of `tb_web.v` (CPU +
`firmware.hex` from `blink_demo.c` + `is_blink` decoding + `blink_mac`) and
extend the sim script with the firmware build from `sim_web.sh`.

## S10.8 Step 7: Onto the board – pins and bitstream

What remains is the path to real silicon. The blink block drives six LEDs. If you use
the **board LEDs**, the pins are already declared in `soc_core_board.cst`
(`led[0]`..`led[5]`, pins 15–20) – you simply wire `blink_led` in the SoC top
to the `led` output instead of (or multiplexed with) `gpio_out`.

If you instead route the running-light bits to **your own header pins**, you add the
constraints exactly as described in [S4.6](S4-bitstream-board.md) – every line with a
**semicolon**:

```
IO_LOC  "blink_led[0]" 25;
IO_PORT "blink_led[0]" IO_TYPE=LVCMOS33;
IO_LOC  "blink_led[1]" 26;
IO_PORT "blink_led[1]" IO_TYPE=LVCMOS33;
// ... usw. fuer die restlichen Bits ...
```

You will find the pin numbers in the **Board/Pinout** tab of the IDE or in the
Sipeed schematic. Then you build and flash as usual:

```bash
./build_board.sh                                   # yosys -> nextpnr -> gowin_pack
openFPGALoader -b tangnano20k soc_core_board.fs    # ins SRAM (fluechtig, zum Testen)
# openFPGALoader -b tangnano20k -f soc_core_board.fs  # dauerhaft in SPI-Flash
picocom -b 115200 /dev/ttyUSB1                      # Konsole: "Blink-Controller-Demo"
```

⚠️ **Check utilization and timing** (S4.3): `nextpnr` must report utilization < 100 % and
`fmax ≥ 27 MHz`. A tiny block like this hardly matters; the
check is routine nonetheless, because a memory accidentally inferred as LUT-RAM
(S10.5) tips the picture immediately.

## S10.9 Checklist for your own peripheral

Before you declare a new block "done":

| ✔ | Step | Check |
|---|------|-------|
| ☐ | Core/logic | Does the bare core work (with its own mini-TB if needed)? |
| ☐ | Wrapper `*_mac.v` | `off = addr[7:0]`, two always blocks, reset, start pulses = 1 clock? |
| ☐ | Register map | Documented in the header (offset/R-W/name/meaning)? |
| ☐ | busy/ready | `busy` is set **and** reliably cleared again? |
| ☐ | Decoding | `is_<name>` on a free address window (`addr[31:12]`)? |
| ☐ | Instance | `wen`/`ren` = `is_… && access && (!)is_write`? |
| ☐ | **rdata mux** | `<name>_rdata` included in the `sc_rdata` cascade? |
| ☐ | Memory? | If a buffer: unconditional read port + `block_ram` attribute? |
| ☐ | C driver | `#define` with `volatile`, wait loop on `busy`? |
| ☐ | Testbench | Start / end / data checked → PASS? |
| ☐ | sim script | `sim_<name>.sh` green? |
| ☐ | `.cst` + build | Pins with semicolon, utilization < 100 %, `fmax ≥ 27 MHz`? |

## S10.10 Summary

- Every peripheral in the project follows **one recipe in seven steps**: core →
  `*_mac` wrapper → bus integration → C driver → testbench+model → `sim_*.sh` →
  `.cst`+bitstream.
- The **wrapper** always has the same outer skin (`clk/resetn/wen/ren/addr/wdata/
  rdata` + pins), `wire [7:0] off = addr[7:0]`, a clocked write `case` and
  a combinational read `case`. Registers follow the vocabulary **DATA/CTRL/
  STAT**; start bits are one-clock pulses.
- The **bus integration** is a triad: `is_<name>` decoding, instance with
  `wen`/`ren`, **and** `<name>_rdata` into the rdata mux – forgetting the mux is
  the most common pitfall.
- The **driver** accesses via `volatile` `#define`s and waits via
  `while (STAT & busy)` – that is why the `busy` handshake in the wrapper must be
  gap-free.
- **Verify in simulation** (start/end/data → PASS) **before** you go onto the board via
  `.cst` + `build_board.sh`.
- Our `blink_mac` was a **teaching example** – but derived step by step from the
  real pattern of `eth_mac`, `sd_mac`, `can_mac` and `periph_mac`.

---

*Cross-references: the bus fabric and the rdata mux in detail in
[V7 – The SoC Bus and Address Decoding](V7-soc-bus-detail.md); the path to the
bitstream and the `.cst` constraints in [S4 – From Core to Bitstream on the
Board](S4-bitstream-board.md); testbenches and simulation in
[S9 – Simulation and Testing](S9-simulation-und-test.md); the four real
interfaces as a model in [E2 – PWM, SPI, I2C, I2S](E2-pwm-spi-i2c-i2s.md).*
