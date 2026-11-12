'use strict';
/*
 * RISC-V-SoC-Generator (PicoRV32, RV32I) für das Tang Nano 20K.
 *
 * Memory-Map:
 *   0x00000000  RAM (Programm + Daten, initialisiert aus firmware.hex)
 *   0x02000000  GPIO-Ausgang  -> 6 LEDs (aktiv-HIGH im Register, LED invertiert)
 *   0x02000004  GPIO-Eingang  <- 2 Taster (gedrückt = 1)
 *   0x02000008  UART-TX-Daten (Byte schreiben sendet)
 *   0x0200000C  UART-Status   (Bit0 = sende gerade / busy)
 *   0x02000010  Timer         (frei laufender 32-Bit-Zyklenzähler @27 MHz, read-only)
 */

const DEFAULT_WORDS = 4096; // 16 KiB RAM
const CLK_FREQ = 27000000;
const BAUD = 115200;

function exampleC() {
  return `// RISC-V Firmware-Beispiel für das Tang Nano 20K
// Lauflicht auf den LEDs + "Hello" über UART (115200 Baud).

#define GPIO_OUT  (*(volatile unsigned int*)0x02000000)
#define GPIO_IN   (*(volatile unsigned int*)0x02000004)
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)

static void uart_putc(char c) {
    while (UART_STAT & 1) { }   // warten bis Sender frei
    UART_DATA = (unsigned char)c;
}
static void uart_puts(const char *s) {
    while (*s) uart_putc(*s++);
}
static void delay(volatile unsigned int n) {
    while (n--) { }
}

int main(void) {
    unsigned int pattern = 1;
    while (1) {
        GPIO_OUT = pattern & 0x3f;        // 6 LEDs
        if (GPIO_IN & 1) GPIO_OUT = 0x3f; // Taster 1: alle an
        uart_puts("Hello RISC-V on Tang Nano 20K\\n");
        delay(1500000);
        pattern <<= 1;
        if (pattern & 0x40) pattern = 1;  // Lauflicht umlaufen
    }
    return 0;
}
`;
}

const FW_HEADER = `#define GPIO_OUT  (*(volatile unsigned int*)0x02000000)
#define GPIO_IN   (*(volatile unsigned int*)0x02000004)
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
#define TIMER     (*(volatile unsigned int*)0x02000010)   // 32-Bit-Zyklenzähler @27 MHz

static void uart_putc(char c) { while (UART_STAT & 1) { } UART_DATA = (unsigned char)c; }
static void uart_puts(const char *s) { while (*s) uart_putc(*s++); }
static void delay(volatile unsigned int n) { while (n--) { } }
`;

function fwLedCount() {
  return FW_HEADER + `
// Binär-Zähler auf den 6 LEDs
int main(void) {
    unsigned int c = 0;
    while (1) {
        GPIO_OUT = c & 0x3f;
        delay(800000);
        c++;
    }
    return 0;
}
`;
}

function fwButtons() {
  return FW_HEADER + `
// Taster spiegeln: S1 -> alle LEDs an, S2 -> Muster, sonst aus
int main(void) {
    while (1) {
        unsigned int b = GPIO_IN;        // Bit0 = S1, Bit1 = S2 (gedrückt = 1)
        if (b & 1)      GPIO_OUT = 0x3f;
        else if (b & 2) GPIO_OUT = 0x15;
        else            GPIO_OUT = 0x00;
    }
    return 0;
}
`;
}

function fwUartCount() {
  return FW_HEADER + `
// Zählt Ziffern 0-9 und sendet sie über UART (115200 Baud)
int main(void) {
    char c = '0';
    uart_puts("UART-Zaehler startet\\n");
    while (1) {
        uart_putc(c);
        uart_putc('\\n');
        if (++c > '9') c = '0';
        delay(3000000);
    }
    return 0;
}
`;
}

const FIRMWARES = [
  { id: 'blink', name: 'Lauflicht + UART „Hello“', code: exampleC() },
  { id: 'ledcount', name: 'LED-Binärzähler', code: fwLedCount() },
  { id: 'buttons', name: 'Taster → LEDs', code: fwButtons() },
  { id: 'uartcount', name: 'UART-Zähler (0–9)', code: fwUartCount() },
];

function startS() {
  return `/* Startup für PicoRV32: Stackpointer setzen, main() aufrufen */
    .section .text.init
    .global _start
_start:
    la   sp, _stack_top
    call main
1:  j    1b
`;
}

function linker(words) {
  const len = (words * 4);
  return `/* Linker-Script: alles ins RAM ab Adresse 0 */
MEMORY {
    RAM (rwx) : ORIGIN = 0x00000000, LENGTH = ${len}
}
ENTRY(_start)
SECTIONS {
    . = 0x00000000;
    .text   : { *(.text.init) *(.text*) } > RAM
    .rodata : { *(.rodata*) *(.srodata*) } > RAM
    .data   : { *(.data*) *(.sdata*) } > RAM
    .bss    : { *(.bss*) *(.sbss*) *(COMMON) } > RAM
    . = ALIGN(4);
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
`;
}

function socVerilog(words) {
  words = Math.max(256, parseInt(words || DEFAULT_WORDS, 10));
  const aw = Math.ceil(Math.log2(words));        // Adressbits für Wortindex
  const hi = aw + 1;                             // oberes Bit in mem_addr[hi:2]
  const ramBytes = words * 4;
  const stackHex = (ramBytes >>> 0).toString(16).toUpperCase().padStart(8, '0');
  const divisor = Math.round(CLK_FREQ / BAUD);

  return `// Automatisch erzeugt von NanoSipeed IDE
// RISC-V-SoC (PicoRV32) für Tang Nano 20K  (GW2AR-18C)
// RAM: ${words} Wörter (${ramBytes} Bytes). Benötigt picorv32.v + firmware.hex.
\`default_nettype none

module soc_top (
    input  wire        clk27,
    output wire [5:0]  led,
    input  wire [1:0]  btn,
    output wire        uart_tx
);
    // ---- Reset: nach 256 Takten freigeben ----
    reg [7:0] rstcnt = 8'd0;
    wire resetn = rstcnt[7];
    always @(posedge clk27) if (!resetn) rstcnt <= rstcnt + 8'd1;

    // ---- CPU-Speicherbus ----
    wire        mem_valid, mem_instr, mem_ready;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    reg  [31:0] mem_rdata;

    picorv32 #(
        .PROGADDR_RESET(32'h0000_0000),
        .STACKADDR     (32'h${stackHex}),
        .BARREL_SHIFTER(1),
        .COMPRESSED_ISA(0),
        .ENABLE_MUL(0),
        .ENABLE_DIV(0),
        .ENABLE_IRQ(0)
    ) cpu (
        .clk        (clk27),
        .resetn     (resetn),
        .trap       (),
        .mem_valid  (mem_valid),
        .mem_instr  (mem_instr),
        .mem_ready  (mem_ready),
        .mem_addr   (mem_addr),
        .mem_wdata  (mem_wdata),
        .mem_wstrb  (mem_wstrb),
        .mem_rdata  (mem_rdata),
        .mem_la_read(), .mem_la_write(), .mem_la_addr(), .mem_la_wdata(), .mem_la_wstrb(),
        .pcpi_valid(), .pcpi_insn(), .pcpi_rs1(), .pcpi_rs2(),
        .pcpi_wr(1'b0), .pcpi_rd(32'b0), .pcpi_wait(1'b0), .pcpi_ready(1'b0),
        .irq(32'b0), .eoi(),
        .trace_valid(), .trace_data()
    );

    // ---- Adressdekodierung ----
    localparam [31:0] ADDR_GPIO_OUT = 32'h0200_0000;
    localparam [31:0] ADDR_GPIO_IN  = 32'h0200_0004;
    localparam [31:0] ADDR_UART_TX  = 32'h0200_0008;
    localparam [31:0] ADDR_UART_ST  = 32'h0200_000C;
    localparam [31:0] ADDR_CYCLES   = 32'h0200_0010;

    wire is_ram  = (mem_addr < 32'd${ramBytes});
    wire is_gout = (mem_addr == ADDR_GPIO_OUT);
    wire is_gin  = (mem_addr == ADDR_GPIO_IN);
    wire is_utx  = (mem_addr == ADDR_UART_TX);
    wire is_ust  = (mem_addr == ADDR_UART_ST);
    wire is_cyc  = (mem_addr == ADDR_CYCLES);

    // ---- RAM (wird als BSRAM synthetisiert, init aus firmware.hex) ----
    reg [31:0] ram [0:${words - 1}];
    initial $readmemh("firmware.hex", ram);
    wire [${aw - 1}:0] widx = mem_addr[${hi}:2];

    // ---- Peripherie ----
    reg  [5:0] gpio_out = 6'd0;
    reg [31:0] cycles = 32'd0;          // frei laufender Zyklenzähler (Timer)
    always @(posedge clk27) cycles <= cycles + 32'd1;
    wire [1:0] btn_lvl  = ~btn;        // Taster aktiv-LOW -> gedrückt = 1
    assign led = ~gpio_out;            // LEDs aktiv-LOW -> Register-1 = LED an

    reg        uart_start;
    reg  [7:0] uart_byte;
    wire       uart_busy;
    uart_tx #(.DIVISOR(${divisor})) utx (
        .clk(clk27), .start(uart_start), .data(uart_byte),
        .tx(uart_tx), .busy(uart_busy)
    );

    // ---- Bus-Handshake (1 Takt Latenz) ----
    reg ready;
    assign mem_ready = ready;

    always @(posedge clk27) begin
        ready      <= 1'b0;
        uart_start <= 1'b0;
        if (mem_valid && !ready) begin
            ready    <= 1'b1;
            mem_rdata <= 32'h0000_0000;
            if (is_ram) begin
                mem_rdata <= ram[widx];
                if (mem_wstrb[0]) ram[widx][ 7: 0] <= mem_wdata[ 7: 0];
                if (mem_wstrb[1]) ram[widx][15: 8] <= mem_wdata[15: 8];
                if (mem_wstrb[2]) ram[widx][23:16] <= mem_wdata[23:16];
                if (mem_wstrb[3]) ram[widx][31:24] <= mem_wdata[31:24];
            end else if (is_gout) begin
                if (mem_wstrb[0]) gpio_out <= mem_wdata[5:0];
                mem_rdata <= {26'b0, gpio_out};
            end else if (is_gin) begin
                mem_rdata <= {30'b0, btn_lvl};
            end else if (is_utx) begin
                if (|mem_wstrb) begin
                    uart_byte  <= mem_wdata[7:0];
                    uart_start <= 1'b1;
                end
            end else if (is_ust) begin
                mem_rdata <= {31'b0, uart_busy};
            end else if (is_cyc) begin
                mem_rdata <= cycles;
            end
        end
    end
endmodule

// -------- Einfacher UART-Sender (8N1) --------
module uart_tx #(
    parameter DIVISOR = 234
) (
    input  wire       clk,
    input  wire       start,
    input  wire [7:0] data,
    output reg        tx,
    output wire       busy
);
    reg [31:0] clkcnt  = 0;
    reg [3:0]  bitidx  = 0;
    reg [9:0]  frame   = 10'b11_1111_1111;
    reg        sending = 1'b0;
    assign busy = sending;
    initial tx = 1'b1;

    always @(posedge clk) begin
        if (!sending) begin
            tx <= 1'b1;
            if (start) begin
                frame   <= {1'b1, data, 1'b0}; // [0]=Start(0) ... [9]=Stop(1)
                bitidx  <= 4'd0;
                clkcnt  <= 0;
                sending <= 1'b1;
            end
        end else begin
            tx <= frame[bitidx];
            if (clkcnt == DIVISOR - 1) begin
                clkcnt <= 0;
                if (bitidx == 4'd9) sending <= 1'b0;
                else bitidx <= bitidx + 4'd1;
            end else begin
                clkcnt <= clkcnt + 1;
            end
        end
    end
endmodule
`;
}

function socCst() {
  const C = [];
  C.push('// RISC-V-SoC Constraints – Tang Nano 20K (NanoSipeed IDE)');
  C.push('IO_LOC  "clk27" 4;');
  C.push('IO_PORT "clk27" IO_TYPE=LVCMOS33;');
  const ledPins = ['15', '16', '17', '18', '19', '20'];
  ledPins.forEach((p, i) => {
    C.push(`IO_LOC  "led[${i}]" ${p};`);
    C.push(`IO_PORT "led[${i}]" IO_TYPE=LVCMOS33 DRIVE=8;`);
  });
  C.push('IO_LOC  "btn[0]" 88;');
  C.push('IO_PORT "btn[0]" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "btn[1]" 87;');
  C.push('IO_PORT "btn[1]" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "uart_tx" 69;');
  C.push('IO_PORT "uart_tx" IO_TYPE=LVCMOS33;');
  return C.join('\n') + '\n';
}

/* Testbench für die SoC-Simulation (Icarus Verilog). Taktet die CPU und gibt
 * die Top-Signale + SoC-internen Signale (gpio_out, mem_*, uart) als VCD aus. */
function socTestbench(cycles) {
  cycles = Math.max(100, parseInt(cycles || 20000, 10));
  return [
    '`timescale 1ns/1ps',
    'module tb;',
    '  reg clk27 = 0;',
    "  reg [1:0] btn = 2'b11;   // Taster losgelassen (aktiv LOW)",
    '  wire [5:0] led;',
    '  wire uart_tx;',
    '  soc_top dut (.clk27(clk27), .led(led), .btn(btn), .uart_tx(uart_tx));',
    '  always #18.5 clk27 = ~clk27;   // ~27 MHz',
    '  initial begin',
    '    $dumpfile("sim.vcd");',
    '    $dumpvars(1, tb);',
    '    $dumpvars(1, dut);',
    `    repeat (${cycles}) @(posedge clk27);`,
    '    $finish;',
    '  end',
    'endmodule',
    '',
  ].join('\n');
}

window.Soc = {
  DEFAULT_WORDS, CLK_FREQ, BAUD,
  exampleC, startS, linker, socVerilog, socCst, socTestbench, FIRMWARES,
};
