'use strict';
// In eine IIFE gekapselt: klassische <script> teilen sich EINEN globalen
// lexikalischen Scope -> top-level `const` (OPCODES/EXAMPLES/assemble/...) kollidierten
// mit pic16.js/project.js ("already declared") und liessen die ganze Datei scheitern,
// wodurch window.Pic8 fehlte und app.js danach abbrach. Lokal gekapselt, Export per window.
(function () {
/*
 * PIC8 – Assembler + Hilfsgeneratoren für den 8-Bit-Mikrocontroller.
 * Instruktionswort: [15:8]=Opcode, [7:0]=Operand. Muss zu src/cores/pic8.v passen.
 *
 * IO:  GPIO_OUT = 0x10 (6 LEDs),  GPIO_IN = 0x11 (2 Taster, gedrückt = 1).
 * Datenregister: 0x00–0x0F.
 */

const OPCODES = {
  NOP: 0x00, MOVLW: 0x01, MOVWF: 0x02, MOVF: 0x03, ADDLW: 0x04,
  ADDWF: 0x05, SUBLW: 0x06, SUBWF: 0x07, ANDLW: 0x08, IORLW: 0x09,
  XORLW: 0x0A, INCF: 0x0B, DECF: 0x0C, GOTO: 0x0D, BZ: 0x0E,
  BNZ: 0x0F, BC: 0x10, BNC: 0x11, CALL: 0x12, RET: 0x13,
  CLRW: 0x14, CLRF: 0x15, HALT: 0x16,
  BSF: 0x17, BCF: 0x18, BTFSS: 0x19, BTFSC: 0x1A, RLF: 0x1B, RRF: 0x1C,
};
const NO_OPERAND = new Set(['NOP', 'RET', 'CLRW', 'HALT']);
const BIT_OPS = new Set(['BSF', 'BCF', 'BTFSS', 'BTFSC']); // zwei Operanden: f, bit
const SYMBOLS = { GPIO_OUT: 0x10, GPIO_IN: 0x11, TMR: 0x12 };

/** Assembliert Quelltext -> { ok, hex, words, error }. 2-Pass mit Labels. */
function assemble(src) {
  const rawLines = String(src || '').split(/\r?\n/);
  const insns = [];     // {mnem, operand, line}
  const labels = {};
  let addr = 0;

  // Pass 1: Labels + Instruktionen sammeln
  for (let n = 0; n < rawLines.length; n++) {
    let line = rawLines[n].replace(/;.*$/, '').trim();
    if (!line) continue;
    // optionales Label am Zeilenanfang
    const lm = line.match(/^([A-Za-z_]\w*)\s*:\s*(.*)$/);
    if (lm) {
      const name = lm[1];
      if (labels[name] != null) return { ok: false, error: `Label „${name}“ doppelt (Zeile ${n + 1})` };
      labels[name] = addr;
      line = lm[2].trim();
      if (!line) continue;
    }
    const parts = line.split(/\s+/);
    const mnem = parts[0].toUpperCase();
    if (OPCODES[mnem] == null) return { ok: false, error: `Unbekannter Befehl „${parts[0]}“ (Zeile ${n + 1})` };
    const rest = line.slice(parts[0].length).trim();
    const args = rest ? rest.split(/[\s,]+/).filter(Boolean) : [];
    insns.push({ mnem, args, line: n + 1 });
    addr++;
    if (addr > 256) return { ok: false, error: 'Programm zu groß (max. 256 Befehle).' };
  }

  // Pass 2: kodieren
  const words = [];
  for (const ins of insns) {
    let operand = 0;
    if (NO_OPERAND.has(ins.mnem)) {
      operand = 0;
    } else if (BIT_OPS.has(ins.mnem)) {
      if (ins.args.length < 2) return { ok: false, error: `${ins.mnem} erwartet „f, bit“ (Zeile ${ins.line})` };
      const rf = resolve(ins.args[0], labels);
      const rb = resolve(ins.args[1], labels);
      if (rf.error) return { ok: false, error: `${rf.error} (Zeile ${ins.line})` };
      if (rb.error) return { ok: false, error: `${rb.error} (Zeile ${ins.line})` };
      operand = (((rb.value & 7) << 5) | (rf.value & 0x1f)) & 0xff;
    } else {
      const r = resolve(ins.args[0], labels);
      if (r.error) return { ok: false, error: `${r.error} (Zeile ${ins.line})` };
      operand = r.value;
    }
    words.push(((OPCODES[ins.mnem] << 8) | (operand & 0xff)) & 0xffff);
  }

  const prog = words.slice();                 // reine Programmwörter (ohne Padding) für den Debugger
  const map = insns.map((ins) => ins.line);   // Befehlsadresse -> Quellzeile (1-basiert)
  // auf 256 Wörter mit NOP auffüllen (sauberes $readmemh, keine X)
  while (words.length < 256) words.push(0x0000);
  const hex = words.map((w) => w.toString(16).padStart(4, '0')).join('\n') + '\n';
  return { ok: true, hex, words: insns.length, prog, map, labels };
}

function resolve(tok, labels) {
  if (tok == null || tok === '') return { value: 0 };
  const t = tok.trim();
  if (SYMBOLS[t] != null) return { value: SYMBOLS[t] };
  if (labels[t] != null) return { value: labels[t] };
  if (/^0x[0-9a-fA-F]+$/.test(t)) return { value: parseInt(t, 16) & 0xff };
  if (/^\d+$/.test(t)) {
    const v = parseInt(t, 10);
    if (v > 255) return { error: `Operand ${v} > 255` };
    return { value: v };
  }
  return { error: `Unbekannter Operand „${tok}“` };
}

function cst() {
  const C = [];
  C.push('// PIC8 Constraints – Tang Nano 20K (NanoSipeed IDE)');
  C.push('IO_LOC  "clk27" 4;');
  C.push('IO_PORT "clk27" IO_TYPE=LVCMOS33;');
  ['15', '16', '17', '18', '19', '20'].forEach((p, i) => {
    C.push(`IO_LOC  "led[${i}]" ${p};`);
    C.push(`IO_PORT "led[${i}]" IO_TYPE=LVCMOS33 DRIVE=8;`);
  });
  C.push('IO_LOC  "btn[0]" 88;');
  C.push('IO_PORT "btn[0]" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "btn[1]" 87;');
  C.push('IO_PORT "btn[1]" IO_TYPE=LVCMOS33;');
  // UART für On-Chip-Debug + Programm-Laden (Pin 69 TX, 70 RX)
  C.push('IO_LOC  "uart" 69;');
  C.push('IO_PORT "uart" IO_TYPE=LVCMOS33;');
  C.push('IO_LOC  "uartrx" 70;');
  C.push('IO_PORT "uartrx" IO_TYPE=LVCMOS33 PULL_MODE=UP;');
  return C.join('\n') + '\n';
}

function testbench(cycles) {
  cycles = Math.max(100, parseInt(cycles || 8000, 10));
  return [
    '`timescale 1ns/1ps',
    'module tb;',
    '  reg clk27 = 0;',
    "  reg [1:0] btn = 2'b11;",
    '  wire [5:0] led; wire uart;',
    '  pic8_top dut (.clk27(clk27), .led(led), .btn(btn), .uart(uart), .uartrx(1\'b1));',
    '  always #18.5 clk27 = ~clk27;',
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

// -------------------- Beispielprogramme --------------------
const EXAMPLES = [
  {
    id: 'counter', name: '8-Bit-Zähler auf LEDs',
    code: `; 8-Bit-Zähler auf den LEDs
        CLRF  0          ; Register 0 = Zähler = 0
loop:   MOVF  0          ; W = Zähler
        MOVWF GPIO_OUT   ; LEDs = Zähler
        MOVLW 8          ; kurze Verzögerung
        MOVWF 1
del:    DECF  1
        BNZ   del
        INCF  0          ; Zähler + 1
        GOTO  loop
`,
  },
  {
    id: 'knight', name: 'Lauflicht (1 Bit wandert)',
    code: `; Lauflicht über die 6 LEDs
        MOVLW 1
        MOVWF 1          ; Muster (Reg 1) = 0b000001
show:   MOVF  1
        MOVWF GPIO_OUT   ; LEDs = Muster
        MOVLW 6          ; Verzögerung
        MOVWF 2
dly:    DECF  2
        BNZ   dly
        MOVF  1          ; Muster == 0x20 (oberste LED)?
        XORLW 0x20
        BZ    rst
        MOVF  1          ; Muster = Muster * 2 (nach links)
        ADDWF 1
        MOVWF 1
        GOTO  show
rst:    MOVLW 1          ; zurück an den Anfang
        MOVWF 1
        GOTO  show
`,
  },
  {
    id: 'buttons', name: 'Taster steuern LEDs',
    code: `; Taster 1 schaltet alle LEDs
loop:   MOVF  GPIO_IN    ; W = Taster (Bit0=S1, Bit1=S2)
        ANDLW 1
        BZ    off
        MOVLW 0x3f       ; alle LEDs an
        MOVWF GPIO_OUT
        GOTO  loop
off:    CLRW
        MOVWF GPIO_OUT
        GOTO  loop
`,
  },
  {
    id: 'bitled', name: 'Einzelne LEDs (BSF/BCF)',
    code: `; Nur LED0 und LED2 einschalten
        CLRF  GPIO_OUT
        BSF   GPIO_OUT, 0
        BSF   GPIO_OUT, 2
stop:   GOTO  stop
`,
  },
  {
    id: 'btfss', name: 'Taster-Bit abfragen (BTFSS)',
    code: `; S1 gedrückt -> alle LEDs an, sonst aus
loop:   BTFSS GPIO_IN, 0   ; überspringt GOTO, wenn S1 gedrückt
        GOTO  off
        MOVLW 0x3f
        MOVWF GPIO_OUT
        GOTO  loop
off:    CLRW
        MOVWF GPIO_OUT
        GOTO  loop
`,
  },
  {
    id: 'timer', name: 'Timer-Blinker (TMR)',
    code: `; Blinken über den Hardware-Timer TMR (@0x12)
loop:   BTFSS TMR, 7       ; oberstes Timer-Bit gesetzt?
        GOTO  off
        MOVLW 0x3f         ; alle LEDs an
        MOVWF GPIO_OUT
        GOTO  loop
off:    CLRW               ; LEDs aus
        MOVWF GPIO_OUT
        GOTO  loop
`,
  },
];

window.Pic8 = { OPCODES, assemble, cst, testbench, EXAMPLES };
})();
