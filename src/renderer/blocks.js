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
  nand2: {
    label: 'NAND',
    category: 'Logik',
    color: '#7a4fd0',
    ports: [{ name: 'a', dir: 'in' }, { name: 'b', dir: 'in' }, { name: 'y', dir: 'out' }],
    props: [],
    make: () => ({}),
  },
  nor2: {
    label: 'NOR',
    category: 'Logik',
    color: '#7a4fd0',
    ports: [{ name: 'a', dir: 'in' }, { name: 'b', dir: 'in' }, { name: 'y', dir: 'out' }],
    props: [],
    make: () => ({}),
  },
  xnor2: {
    label: 'XNOR',
    category: 'Logik',
    color: '#7a4fd0',
    ports: [{ name: 'a', dir: 'in' }, { name: 'b', dir: 'in' }, { name: 'y', dir: 'out' }],
    props: [],
    make: () => ({}),
  },
  and3: {
    label: 'AND3',
    category: 'Logik',
    color: '#7a4fd0',
    ports: [{ name: 'a', dir: 'in' }, { name: 'b', dir: 'in' }, { name: 'c', dir: 'in' }, { name: 'y', dir: 'out' }],
    props: [],
    make: () => ({}),
  },
  or3: {
    label: 'OR3',
    category: 'Logik',
    color: '#7a4fd0',
    ports: [{ name: 'a', dir: 'in' }, { name: 'b', dir: 'in' }, { name: 'c', dir: 'in' }, { name: 'y', dir: 'out' }],
    props: [],
    make: () => ({}),
  },

  // ---------------- Logische Makros ----------------
  mux2: {
    label: 'MUX 2:1',
    category: 'Makros',
    color: '#c77d2e',
    ports: [
      { name: 'a', dir: 'in' }, { name: 'b', dir: 'in' }, { name: 'sel', dir: 'in' },
      { name: 'y', dir: 'out' },
    ],
    props: [],
    make: () => ({}),
  },
  cmpeq: {
    label: 'Vergleicher =',
    category: 'Makros',
    color: '#c77d2e',
    ports: [{ name: 'a', dir: 'in' }, { name: 'b', dir: 'in' }, { name: 'y', dir: 'out' }],
    props: [],
    make: () => ({}),
  },
  hadd: {
    label: 'Halbaddierer',
    category: 'Makros',
    color: '#c77d2e',
    ports: [
      { name: 'a', dir: 'in' }, { name: 'b', dir: 'in' },
      { name: 's', dir: 'out' }, { name: 'c', dir: 'out' },
    ],
    props: [],
    make: () => ({}),
  },
  fadd: {
    label: 'Volladdierer',
    category: 'Makros',
    color: '#c77d2e',
    ports: [
      { name: 'a', dir: 'in' }, { name: 'b', dir: 'in' }, { name: 'cin', dir: 'in' },
      { name: 's', dir: 'out' }, { name: 'cout', dir: 'out' },
    ],
    props: [],
    make: () => ({}),
  },
  tff: {
    label: 'T-Flipflop',
    category: 'Makros',
    color: '#c77d2e',
    ports: [
      { name: 'clk', dir: 'in' }, { name: 't', dir: 'in' },
      { name: 'q', dir: 'out' },
    ],
    props: [],
    make: () => ({}),
  },
  mux4: {
    label: 'MUX 4:1',
    category: 'Makros',
    color: '#c77d2e',
    ports: [
      { name: 'a', dir: 'in' }, { name: 'b', dir: 'in' }, { name: 'c', dir: 'in' }, { name: 'd', dir: 'in' },
      { name: 's0', dir: 'in' }, { name: 's1', dir: 'in' },
      { name: 'y', dir: 'out' },
    ],
    props: [],
    make: () => ({}),
  },
  demux2: {
    label: 'DEMUX 1:2',
    category: 'Makros',
    color: '#c77d2e',
    ports: [
      { name: 'd', dir: 'in' }, { name: 'sel', dir: 'in' },
      { name: 'y0', dir: 'out' }, { name: 'y1', dir: 'out' },
    ],
    props: [],
    make: () => ({}),
  },
  dec2: {
    label: 'Dekoder 2→4',
    category: 'Makros',
    color: '#c77d2e',
    ports: [
      { name: 'a0', dir: 'in' }, { name: 'a1', dir: 'in' },
      { name: 'y0', dir: 'out' }, { name: 'y1', dir: 'out' },
      { name: 'y2', dir: 'out' }, { name: 'y3', dir: 'out' },
    ],
    props: [],
    make: () => ({}),
  },

  // ---------------- Busse (Mehrbit) ----------------
  counter: {
    label: 'Zähler',
    category: 'Bus',
    color: '#1a9b8a',
    ports: [{ name: 'clk', dir: 'in' }, { name: 'q', dir: 'out', bus: true }],
    props: [
      { key: 'bits', label: 'Breite (Bits)', type: 'number' },
      { key: 'prescale', label: 'Vorteiler-Bits (Tempo)', type: 'number' },
    ],
    make: () => ({ bits: 6, prescale: 21 }),
  },
  ledbank: {
    label: 'LED-Bank (6)',
    category: 'Bus',
    color: '#1a9b8a',
    ports: [{ name: 'd', dir: 'in', bus: true }],
    props: [
      { key: 'signal', label: 'Signalname', type: 'text' },
      { key: 'invert', label: 'Aktiv-LOW (1 = LED an)', type: 'bool' },
    ],
    make: () => ({ signal: 'leds', invert: true }),
  },
  bitsel: {
    label: 'Bit-Auswahl',
    category: 'Bus',
    color: '#1a9b8a',
    ports: [{ name: 'in', dir: 'in', bus: true }, { name: 'y', dir: 'out' }],
    props: [{ key: 'index', label: 'Bit-Index', type: 'number' }],
    make: () => ({ index: 0 }),
  },
  busreg: {
    label: 'Bus-Register',
    category: 'Bus',
    color: '#1a9b8a',
    ports: [
      { name: 'clk', dir: 'in' }, { name: 'd', dir: 'in', bus: true },
      { name: 'q', dir: 'out', bus: true },
    ],
    props: [{ key: 'bits', label: 'Breite (Bits)', type: 'number' }],
    make: () => ({ bits: 6 }),
  },
  busadd: {
    label: 'Addierer',
    category: 'Bus',
    color: '#1a9b8a',
    ports: [
      { name: 'a', dir: 'in', bus: true }, { name: 'b', dir: 'in', bus: true },
      { name: 's', dir: 'out', bus: true }, { name: 'cout', dir: 'out' },
    ],
    props: [{ key: 'bits', label: 'Breite (Bits)', type: 'number' }],
    make: () => ({ bits: 6 }),
  },
  busconst: {
    label: 'Bus-Konstante',
    category: 'Bus',
    color: '#1a9b8a',
    ports: [{ name: 'out', dir: 'out', bus: true }],
    props: [
      { key: 'bits', label: 'Breite (Bits)', type: 'number' },
      { key: 'value', label: 'Wert (dezimal)', type: 'number' },
    ],
    make: () => ({ bits: 6, value: 1 }),
  },
  busand: {
    label: 'Bus-AND', category: 'Bus', color: '#1a9b8a',
    ports: [{ name: 'a', dir: 'in', bus: true }, { name: 'b', dir: 'in', bus: true }, { name: 'y', dir: 'out', bus: true }],
    props: [{ key: 'bits', label: 'Breite (Bits)', type: 'number' }],
    make: () => ({ bits: 6 }),
  },
  busor: {
    label: 'Bus-OR', category: 'Bus', color: '#1a9b8a',
    ports: [{ name: 'a', dir: 'in', bus: true }, { name: 'b', dir: 'in', bus: true }, { name: 'y', dir: 'out', bus: true }],
    props: [{ key: 'bits', label: 'Breite (Bits)', type: 'number' }],
    make: () => ({ bits: 6 }),
  },
  busxor: {
    label: 'Bus-XOR', category: 'Bus', color: '#1a9b8a',
    ports: [{ name: 'a', dir: 'in', bus: true }, { name: 'b', dir: 'in', bus: true }, { name: 'y', dir: 'out', bus: true }],
    props: [{ key: 'bits', label: 'Breite (Bits)', type: 'number' }],
    make: () => ({ bits: 6 }),
  },
  busmux2: {
    label: 'Bus-MUX 2:1', category: 'Bus', color: '#1a9b8a',
    ports: [
      { name: 'a', dir: 'in', bus: true }, { name: 'b', dir: 'in', bus: true },
      { name: 'sel', dir: 'in' }, { name: 'y', dir: 'out', bus: true },
    ],
    props: [{ key: 'bits', label: 'Breite (Bits)', type: 'number' }],
    make: () => ({ bits: 6 }),
  },
  buscmpeq: {
    label: 'Bus-Vergleicher =', category: 'Bus', color: '#1a9b8a',
    ports: [{ name: 'a', dir: 'in', bus: true }, { name: 'b', dir: 'in', bus: true }, { name: 'eq', dir: 'out' }],
    props: [{ key: 'bits', label: 'Breite (Bits)', type: 'number' }],
    make: () => ({ bits: 6 }),
  },
  bussub: {
    label: 'Subtrahierer', category: 'Bus', color: '#1a9b8a',
    ports: [
      { name: 'a', dir: 'in', bus: true }, { name: 'b', dir: 'in', bus: true },
      { name: 'd', dir: 'out', bus: true }, { name: 'bout', dir: 'out' },
    ],
    props: [{ key: 'bits', label: 'Breite (Bits)', type: 'number' }],
    make: () => ({ bits: 6 }),
  },
  busshift: {
    label: 'Shifter', category: 'Bus', color: '#1a9b8a',
    ports: [{ name: 'in', dir: 'in', bus: true }, { name: 'out', dir: 'out', bus: true }],
    props: [
      { key: 'bits', label: 'Breite (Bits)', type: 'number' },
      { key: 'amount', label: 'Verschiebung', type: 'number' },
      { key: 'left', label: 'Nach links (sonst rechts)', type: 'bool' },
    ],
    make: () => ({ bits: 6, amount: 1, left: false }),
  },
  lut: {
    label: 'LUT / ROM', category: 'Bus', color: '#1a9b8a',
    ports: [{ name: 'addr', dir: 'in', bus: true }, { name: 'y', dir: 'out', bus: true }],
    props: [
      { key: 'inbits', label: 'Adressbits', type: 'number' },
      { key: 'outbits', label: 'Datenbits', type: 'number' },
      { key: 'table', label: 'Werte (Komma/Space)', type: 'text' },
    ],
    make: () => ({ inbits: 3, outbits: 6, table: '0,1,4,9,16,25,36,49' }),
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
  nanomcu: {
    label: 'Mikrocontroller (8-Bit)',
    category: 'Sequentiell',
    color: '#0e9f6e',
    ports: [
      { name: 'clk', dir: 'in' },
      { name: 'in', dir: 'in', bus: true },
      { name: 'out', dir: 'out', bus: true },
    ],
    props: [
      { key: 'prog', label: 'Programm (Hex-Bytes)', type: 'text' },
      { key: 'prescale', label: 'Vorteiler-Bits (Tempo)', type: 'number' },
    ],
    // Demo: zählt den Ausgang hoch (LDI 0, OUT, ADD 1, JMP 1)
    make: () => ({ prog: '10 40 21 51', prescale: 21 }),
  },
};

const CATEGORIES = ['Board', 'Logik', 'Makros', 'Bus', 'Sequentiell'];

function getDef(type) {
  return BLOCK_DEFS[type];
}
function portDir(type, portName) {
  const d = BLOCK_DEFS[type];
  const p = d && d.ports.find((x) => x.name === portName);
  return p ? p.dir : null;
}

window.Blocks = { BOARD, BLOCK_DEFS, CATEGORIES, getDef, portDir };
