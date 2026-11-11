'use strict';
/*
 * Block-Bibliothek für den Schaltplan-Editor.
 * Jeder Blocktyp hat Ports (links = Eingänge, rechts = Ausgänge) und optionale
 * editierbare Eigenschaften. Die eigentliche Verilog-Erzeugung liegt in codegen.js.
 *
 * Pin-Belegung Tang Nano 20K (GW2AR-18C, QN88P):
 *   27-MHz-Takt : 4
 *   LEDs (6)    : 15,16,17,18,19,20   (aktiv LOW)
 *   Taster      : S1=88, S2=87        (aktiv LOW)
 */

const BOARD = {
  name: 'Sipeed Tang Nano 20K',
  clockPin: '4',
  ledPins: ['15', '16', '17', '18', '19', '20'],
  buttonPins: ['88', '87'],
  ioType: 'LVCMOS33',
};

// category: Reihenfolge/Gruppierung in der Palette
const BLOCK_DEFS = {
  // ---------------- Board-Ressourcen ----------------
  clk27: {
    label: '27 MHz Takt',
    category: 'Board',
    color: '#2d6cdf',
    ports: [{ name: 'clk', dir: 'out' }],
    props: [],
    make: () => ({ signal: 'clk', pin: BOARD.clockPin }),
  },
  button: {
    label: 'Taster',
    category: 'Board',
    color: '#2d6cdf',
    ports: [{ name: 'q', dir: 'out' }],
    props: [
      { key: 'signal', label: 'Signalname', type: 'text' },
      { key: 'pin', label: 'Pin', type: 'select', options: BOARD.buttonPins },
      { key: 'invert', label: 'Aktiv-LOW (gedrückt = 1)', type: 'bool' },
    ],
    make: (i) => ({ signal: 'btn' + (i + 1), pin: BOARD.buttonPins[0], invert: true }),
  },
  led: {
    label: 'LED',
    category: 'Board',
    color: '#2d6cdf',
    ports: [{ name: 'd', dir: 'in' }],
    props: [
      { key: 'signal', label: 'Signalname', type: 'text' },
      { key: 'pin', label: 'Pin', type: 'select', options: BOARD.ledPins },
      { key: 'invert', label: 'Aktiv-LOW (1 = LED an)', type: 'bool' },
    ],
    make: (i) => ({ signal: 'led' + i, pin: BOARD.ledPins[i % 6], invert: true }),
  },

  // ---------------- Konstanten ----------------
  const0: {
    label: "Konstante 0",
    category: 'Logik',
    color: '#5a6472',
    ports: [{ name: 'y', dir: 'out' }],
    props: [],
    make: () => ({}),
  },
  const1: {
    label: "Konstante 1",
    category: 'Logik',
    color: '#5a6472',
    ports: [{ name: 'y', dir: 'out' }],
    props: [],
    make: () => ({}),
  },

  // ---------------- Gatter ----------------
  not: {
    label: 'NOT',
    category: 'Logik',
    color: '#7a4fd0',
    ports: [{ name: 'a', dir: 'in' }, { name: 'y', dir: 'out' }],
    props: [],
    make: () => ({}),
  },
  and2: {
    label: 'AND',
    category: 'Logik',
    color: '#7a4fd0',
    ports: [{ name: 'a', dir: 'in' }, { name: 'b', dir: 'in' }, { name: 'y', dir: 'out' }],
    props: [],
    make: () => ({}),
  },
  or2: {
    label: 'OR',
    category: 'Logik',
    color: '#7a4fd0',
    ports: [{ name: 'a', dir: 'in' }, { name: 'b', dir: 'in' }, { name: 'y', dir: 'out' }],
    props: [],
    make: () => ({}),
  },
  xor2: {
    label: 'XOR',
    category: 'Logik',
    color: '#7a4fd0',
    ports: [{ name: 'a', dir: 'in' }, { name: 'b', dir: 'in' }, { name: 'y', dir: 'out' }],
    props: [],
    make: () => ({}),
  },

  // ---------------- Sequentiell ----------------
  dff: {
    label: 'D-Flipflop',
    category: 'Sequentiell',
    color: '#0e9f6e',
    ports: [
      { name: 'clk', dir: 'in' },
      { name: 'd', dir: 'in' },
      { name: 'q', dir: 'out' },
    ],
    props: [],
    make: () => ({}),
  },
  blink: {
    label: 'Blinker (Taktteiler)',
    category: 'Sequentiell',
    color: '#0e9f6e',
    ports: [
      { name: 'clk', dir: 'in' },
      { name: 'q', dir: 'out' },
    ],
    props: [
      { key: 'bits', label: 'Teiler-Bits (höher = langsamer)', type: 'number' },
    ],
    make: () => ({ bits: 23 }),
  },
};

const CATEGORIES = ['Board', 'Logik', 'Sequentiell'];

function getDef(type) {
  return BLOCK_DEFS[type];
}
function portDir(type, portName) {
  const d = BLOCK_DEFS[type];
  const p = d && d.ports.find((x) => x.name === portName);
  return p ? p.dir : null;
}

window.Blocks = { BOARD, BLOCK_DEFS, CATEGORIES, getDef, portDir };
