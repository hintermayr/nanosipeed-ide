'use strict';
// In eine IIFE gekapselt: klassische <script> teilen EINEN globalen Scope -> die
// top-level `const` (OPS/GPIO_OUT/create) kollidierten sonst mit pic16sim.js.
(function () {
/*
 * PIC8-Instruktions-Simulator für den Debugger.
 * Bildet die Semantik von src/cores/pic8.v nach: 8-Bit-Akku (W), 16 Datenzellen,
 * 8-tiefer Stack, Z/C-Flags, frei laufender Timer. KEINE Interrupts (anders als PIC16).
 * Ein step() führt genau einen Befehl aus.
 *
 * Programmwort (von Pic8.assemble, Feld `prog`): [15:8]=Opcode, [7:0]=Operand.
 * Bit-Befehle: Operand = {bit[2:0], file[4:0]} (wie in pic8.v).
 */

const OPS = {
  0x00: 'NOP', 0x01: 'MOVLW', 0x02: 'MOVWF', 0x03: 'MOVF', 0x04: 'ADDLW',
  0x05: 'ADDWF', 0x06: 'SUBLW', 0x07: 'SUBWF', 0x08: 'ANDLW', 0x09: 'IORLW',
  0x0a: 'XORLW', 0x0b: 'INCF', 0x0c: 'DECF', 0x0d: 'GOTO', 0x0e: 'BZ',
  0x0f: 'BNZ', 0x10: 'BC', 0x11: 'BNC', 0x12: 'CALL', 0x13: 'RET',
  0x14: 'CLRW', 0x15: 'CLRF', 0x16: 'HALT', 0x17: 'BSF', 0x18: 'BCF',
  0x19: 'BTFSS', 0x1a: 'BTFSC', 0x1b: 'RLF', 0x1c: 'RRF',
};

const GPIO_OUT = 0x10, GPIO_IN = 0x11, TMR = 0x12;

function create() {
  const S = {
    prog: [], map: [],
    pc: 0, W: 0, Z: 0, C: 0, sp: 0,
    dmem: new Array(16).fill(0),
    stack: new Array(8).fill(0),
    leds: 0, buttons: 0, timer: 0,
    // Für die (gemeinsame) Debugger-Anzeige vorhanden, beim PIC8 ungenutzt:
    gie: 0, t0ie: 0, t0if: 0,
    halted: false, steps: 0,
  };

  function load(prog, map) {
    S.prog = (prog || []).slice();
    S.map = (map || []).slice();
    reset();
  }
  function reset() {
    S.pc = 0; S.W = 0; S.Z = 0; S.C = 0; S.sp = 0;
    S.dmem.fill(0); S.stack.fill(0);
    S.leds = 0; S.timer = 0;
    S.halted = false; S.steps = 0;
  }

  // Lesewert eines Operanden (volles 8-Bit-Feld), exakt wie wire `rdval` in pic8.v:
  // NUR GPIO_IN und TMR sind Sonderfälle – `MOVF GPIO_OUT` liest dmem[0] (Hardware!),
  // nicht das LED-Register. Der C-Compiler vermeidet daher Lesen von GPIO_OUT.
  function rd(f) {
    switch (f) {
      case GPIO_IN: return S.buttons & 3;
      case TMR: return tmrByte();
      default: return S.dmem[f & 0x0f] & 0xff;
    }
  }
  // Allgemeines Schreiben (MOVWF/CLRF-Semantik): GPIO_OUT -> LEDs, TMR -> Reset, sonst dmem.
  function wrGeneric(f, v) {
    v &= 0xff;
    if (f === GPIO_OUT) S.leds = v & 0x3f;
    else if (f === TMR) S.timer = 0;
    else S.dmem[f & 0x0f] = v;
  }
  // TMR: frei laufender Zähler. Hardware liest tmr_cnt[20:13]; hier ein logisches
  // Modell – oberes Bit (Bit 7) wechselt im „Laufen"-Modus etwa im Sekundentakt.
  function tmrByte() { return (S.timer >> 8) & 0xff; }

  function step() {
    if (S.halted) return { kind: 'halt' };
    S.timer = (S.timer + 1) >>> 0;

    const word = (S.prog[S.pc] | 0) >>> 0;
    const op = (word >> 8) & 0xff;
    const arg = word & 0xff;
    const mn = OPS[op] || 'NOP';
    let next = (S.pc + 1) & 0xff;

    // Operandenfelder
    const f = arg;                       // volles 8-Bit-Dateifeld (MOV/ADD/... )
    const bitn = (arg >> 5) & 0x07;      // Bit-Befehle: {bit[2:0], file[4:0]}
    const file5 = arg & 0x1f;
    const rdv = rd(f);
    // rmw-Wert für Bit-/Rotations-Befehle (file5-kodiert, wie in pic8.v)
    const rmw = (file5 === 0x10) ? (S.leds & 0x3f)
      : (file5 === 0x11) ? (S.buttons & 3)
      : (file5 === 0x12) ? tmrByte()
      : (S.dmem[file5 & 0x0f] & 0xff);
    // Ziel-Schreibfunktion für Bit-/Rotations-Befehle (GPIO_OUT gesondert, sonst dmem)
    const wrBit = (v) => { if (file5 === 0x10) S.leds = v & 0x3f; else S.dmem[file5 & 0x0f] = v & 0xff; };

    switch (mn) {
      case 'MOVLW': S.W = arg; break;
      case 'MOVWF': wrGeneric(f, S.W); break;
      case 'MOVF': S.W = rdv; S.Z = rdv === 0 ? 1 : 0; break;
      case 'ADDLW': { const r = S.W + arg; S.C = r > 0xff ? 1 : 0; S.W = r & 0xff; S.Z = S.W === 0 ? 1 : 0; break; }
      case 'ADDWF': { const r = S.W + rdv; S.C = r > 0xff ? 1 : 0; S.W = r & 0xff; S.Z = S.W === 0 ? 1 : 0; break; }
      case 'SUBLW': { const r = arg - S.W; S.C = r >= 0 ? 1 : 0; S.W = r & 0xff; S.Z = S.W === 0 ? 1 : 0; break; }
      case 'SUBWF': { const r = rdv - S.W; S.C = r >= 0 ? 1 : 0; S.W = r & 0xff; S.Z = S.W === 0 ? 1 : 0; break; }
      case 'ANDLW': S.W = (S.W & arg) & 0xff; S.Z = S.W === 0 ? 1 : 0; break;
      case 'IORLW': S.W = (S.W | arg) & 0xff; S.Z = S.W === 0 ? 1 : 0; break;
      case 'XORLW': S.W = (S.W ^ arg) & 0xff; S.Z = S.W === 0 ? 1 : 0; break;
      // INCF/DECF schreiben in pic8.v immer dmem[arg[3:0]] (kein GPIO-Sonderfall):
      case 'INCF': { const r = (rdv + 1) & 0xff; S.dmem[f & 0x0f] = r; S.Z = r === 0 ? 1 : 0; break; }
      case 'DECF': { const r = (rdv - 1) & 0xff; S.dmem[f & 0x0f] = r; S.Z = r === 0 ? 1 : 0; break; }
      case 'GOTO': next = arg & 0xff; break;
      case 'BZ': if (S.Z) next = arg & 0xff; break;
      case 'BNZ': if (!S.Z) next = arg & 0xff; break;
      case 'BC': if (S.C) next = arg & 0xff; break;
      case 'BNC': if (!S.C) next = arg & 0xff; break;
      case 'CALL': S.stack[S.sp & 7] = next; S.sp = (S.sp + 1) & 7; next = arg & 0xff; break;
      case 'RET': S.sp = (S.sp - 1) & 7; next = S.stack[S.sp & 7] & 0xff; break;
      case 'CLRW': S.W = 0; S.Z = 1; break;
      case 'CLRF': wrGeneric(f, 0); S.Z = 1; break;
      case 'BSF': wrBit(rmw | (1 << bitn)); break;
      case 'BCF': wrBit(rmw & ~(1 << bitn)); break;
      case 'BTFSS': if (rmw & (1 << bitn)) next = (S.pc + 2) & 0xff; break;
      case 'BTFSC': if (!(rmw & (1 << bitn))) next = (S.pc + 2) & 0xff; break;
      case 'RLF': { const r = ((rmw << 1) | S.C) & 0xff; wrBit(r); S.C = (rmw >> 7) & 1; break; }
      case 'RRF': { const r = ((S.C << 7) | (rmw >> 1)) & 0xff; wrBit(r); S.C = rmw & 1; break; }
      case 'HALT': S.halted = true; next = S.pc; break;
      default: break;
    }
    S.pc = next; S.steps++;
    return { kind: 'insn', mnem: mn };
  }

  function line() { return S.map[S.pc] || null; }

  return { state: S, load, reset, step, line };
}

window.Pic8Sim = { create, OPS };
})();
