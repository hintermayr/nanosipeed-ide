'use strict';
/*
 * PIC16-Instruktions-Simulator für den Debugger.
 * Bildet die Semantik von src/cores/pic16.v nach (16-Bit-W/ALU, Z/C-Flags,
 * Stack, Timer-Interrupt). Peripherie mit Statusabfragen (UART/SPI/I2C/CAN/SD)
 * wird als „bereit/nicht beschäftigt" stubbed, damit Warteschleifen terminieren.
 * Ein step() führt einen Befehl (bzw. die Interrupt-Annahme) aus.
 */

const OPS = {
  0x00: 'NOP', 0x01: 'MOVLW', 0x02: 'MOVWF', 0x03: 'MOVF', 0x04: 'ADDLW',
  0x05: 'ADDWF', 0x06: 'SUBLW', 0x07: 'SUBWF', 0x08: 'ANDLW', 0x09: 'IORLW',
  0x0a: 'XORLW', 0x0b: 'INCF', 0x0c: 'DECF', 0x0d: 'GOTO', 0x0e: 'BZ',
  0x0f: 'BNZ', 0x10: 'BC', 0x11: 'BNC', 0x12: 'CALL', 0x13: 'RET',
  0x14: 'CLRW', 0x15: 'CLRF', 0x16: 'HALT', 0x17: 'BSF', 0x18: 'BCF',
  0x19: 'BTFSS', 0x1a: 'BTFSC', 0x1b: 'RLF', 0x1c: 'RRF', 0x1d: 'RETI',
};
const ISR_VECTOR = 1;

// Peripherie-Adressen
const GPIO_OUT = 0x10, GPIO_IN = 0x11, TMR = 0x12, INTCON = 0x17, IRQ_PER = 0x35,
      SD_IDX = 0x3a;

function create() {
  const S = {
    prog: [], map: [],
    pc: 0, W: 0, Z: 0, C: 0, sp: 0,
    dmem: new Array(16).fill(0),
    stack: new Array(8).fill(0),
    leds: 0, buttons: 0, timer: 0,
    gie: 0, t0ie: 0, t0if: 0, irqPer: 0, irqc: 0,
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
    S.gie = 0; S.t0ie = 0; S.t0if = 0; S.irqPer = 0; S.irqc = 0;
    S.halted = false; S.steps = 0;
  }

  function rd(f) {
    switch (f) {
      case GPIO_IN: return S.buttons & 3;
      case TMR: return S.timer & 0xffff;
      case GPIO_OUT: return S.leds & 0x3f;
      case INTCON: return (S.t0if << 7) | (S.t0ie << 1) | S.gie;
      case 0x14: return 0;           // UART_ST busy=0
      case 0x15: return 0;           // UART_RX
      case 0x16: return 0;           // UART_RST
      case 0x29: return 0;           // SPI_ST busy=0
      case 0x28: return 0;           // SPI_DATA
      case 0x33: return 0;           // I2C_ST
      case 0x31: return 0;           // I2C_DATA
      case 0x1e: return 0;           // CAN_CTRL busy=0
      case 0x20: return 0;           // CAN_RSTAT
      case 0x36: return 2;           // SD_CTRL: ready, nicht busy
      case 0x39: return 0;           // SD_DATA
      default: return S.dmem[f & 0x0f] & 0xffff;
    }
  }
  function wr(f, v) {
    v &= 0xffff;
    switch (f) {
      case GPIO_OUT: S.leds = v & 0x3f; break;
      case TMR: S.timer = 0; break;
      case INTCON: S.gie = v & 1; S.t0ie = (v >> 1) & 1; S.t0if = (v >> 7) & 1; break;
      case IRQ_PER: S.irqPer = v; break;
      case SD_IDX: break;
      // Statusabfrage-Peripherie: Schreiben wirkt nicht auf den Debugger
      case 0x13: case 0x28: case 0x2a: case 0x32: case 0x30:
      case 0x18: case 0x19: case 0x1a: case 0x1b: case 0x1c: case 0x1d:
      case 0x34: case 0x37: case 0x38: case 0x39: break;
      default: S.dmem[f & 0x0f] = v; break;
    }
  }

  // Ein Schritt: Interrupt-Annahme ODER ein Befehl.
  function step() {
    if (S.halted) return { kind: 'halt' };
    // Timer / Interrupt-Vorteiler (vereinfacht: pro Schritt)
    S.timer = (S.timer + 1) & 0xffff;
    if (S.irqPer) {
      S.irqc++;
      if (S.irqc >= S.irqPer) { S.irqc = 0; S.t0if = 1; }
    }
    if (S.gie && S.t0ie && S.t0if) {
      S.stack[S.sp & 7] = S.pc; S.sp = (S.sp + 1) & 7;
      S.pc = ISR_VECTOR; S.gie = 0; S.steps++;
      return { kind: 'irq' };
    }
    const word = S.prog[S.pc] >>> 0;
    const op = (word >>> 24) & 0xff;
    const arg = word & 0xffff;
    const f = arg & 0xff;
    const bit = (arg >> 8) & 0x0f;
    const mn = OPS[op] || 'NOP';
    let next = (S.pc + 1) & 0xff;

    const rdv = rd(f);
    const rmw = (f === GPIO_OUT) ? (S.leds & 0x3f) : rdv;
    switch (mn) {
      case 'MOVLW': S.W = arg; break;
      case 'MOVWF': wr(f, S.W); break;
      case 'MOVF': S.W = rdv; S.Z = rdv === 0 ? 1 : 0; break;
      case 'ADDLW': { const r = S.W + arg; S.C = r > 0xffff ? 1 : 0; S.W = r & 0xffff; S.Z = S.W === 0 ? 1 : 0; break; }
      case 'ADDWF': { const r = S.W + rdv; S.C = r > 0xffff ? 1 : 0; S.W = r & 0xffff; S.Z = S.W === 0 ? 1 : 0; break; }
      case 'SUBLW': { const r = arg - S.W; S.C = r >= 0 ? 1 : 0; S.W = r & 0xffff; S.Z = S.W === 0 ? 1 : 0; break; }
      case 'SUBWF': { const r = rdv - S.W; S.C = r >= 0 ? 1 : 0; S.W = r & 0xffff; S.Z = S.W === 0 ? 1 : 0; break; }
      case 'ANDLW': S.W = (S.W & arg) & 0xffff; S.Z = S.W === 0 ? 1 : 0; break;
      case 'IORLW': S.W = (S.W | arg) & 0xffff; S.Z = S.W === 0 ? 1 : 0; break;
      case 'XORLW': S.W = (S.W ^ arg) & 0xffff; S.Z = S.W === 0 ? 1 : 0; break;
      case 'INCF': { const r = (rdv + 1) & 0xffff; wr(f, r); S.Z = r === 0 ? 1 : 0; break; }
      case 'DECF': { const r = (rdv - 1) & 0xffff; wr(f, r); S.Z = r === 0 ? 1 : 0; break; }
      case 'GOTO': next = arg & 0xff; break;
      case 'BZ': if (S.Z) next = arg & 0xff; break;
      case 'BNZ': if (!S.Z) next = arg & 0xff; break;
      case 'BC': if (S.C) next = arg & 0xff; break;
      case 'BNC': if (!S.C) next = arg & 0xff; break;
      case 'CALL': S.stack[S.sp & 7] = next; S.sp = (S.sp + 1) & 7; next = arg & 0xff; break;
      case 'RET': S.sp = (S.sp - 1) & 7; next = S.stack[S.sp & 7] & 0xff; break;
      case 'RETI': S.sp = (S.sp - 1) & 7; next = S.stack[S.sp & 7] & 0xff; S.gie = 1; break;
      case 'CLRW': S.W = 0; S.Z = 1; break;
      case 'CLRF': wr(f, 0); S.Z = 1; break;
      case 'BSF': wr(f, rmw | (1 << bit)); break;
      case 'BCF': wr(f, rmw & ~(1 << bit)); break;
      case 'BTFSS': if (rmw & (1 << bit)) next = (S.pc + 2) & 0xff; break;
      case 'BTFSC': if (!(rmw & (1 << bit))) next = (S.pc + 2) & 0xff; break;
      case 'RLF': { const r = ((rmw << 1) | S.C) & 0xffff; wr(f, r); S.C = (rmw >> 15) & 1; break; }
      case 'RRF': { const r = ((S.C << 15) | (rmw >> 1)) & 0xffff; wr(f, r); S.C = rmw & 1; break; }
      case 'HALT': S.halted = true; next = S.pc; break;
      default: break;
    }
    S.pc = next; S.steps++;
    return { kind: 'insn', mnem: mn };
  }

  function line() { return S.map[S.pc] || null; }   // Quellzeile am aktuellen PC

  return { state: S, load, reset, step, line };
}

window.Pic16Sim = { create, OPS };
