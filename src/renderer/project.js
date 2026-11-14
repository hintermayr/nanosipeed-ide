'use strict';
/* Projekt-Verwaltung: leeres Projekt + mehrere Schaltplan-Beispiele. */

function emptyProject() {
  return { version: 1, board: 'tangnano20k', blocks: [], wires: [] };
}

const P = (blocks, wires) => ({ version: 1, board: 'tangnano20k', blocks, wires });

// --- Hilfsbausteine mit Standardwerten ---
const clk = (id, x, y) => ({ id, type: 'clk27', x, y, signal: 'clk', pin: '4' });
const btn = (id, x, y, n, pin) => ({ id, type: 'button', x, y, signal: 'btn' + n, pin, invert: true });
const led = (id, x, y, n, pin) => ({ id, type: 'led', x, y, signal: 'led' + n, pin, invert: true });
const w = (id, fb, fp, tb, tp) => ({ id, from: { block: fb, port: fp }, to: { block: tb, port: tp } });

// 1) Blinky: 27 MHz -> Taktteiler -> LED
function exampleBlinky() {
  return P(
    [clk('b1', 80, 120), { id: 'b2', type: 'blink', x: 320, y: 110, bits: 23 }, led('b3', 580, 120, '0', '15')],
    [w('w1', 'b1', 'clk', 'b2', 'clk'), w('w2', 'b2', 'q', 'b3', 'd')]
  );
}

// 2) Taster schaltet LED
function exampleButton() {
  return P(
    [btn('b1', 120, 120, '1', '88'), led('b2', 460, 120, '0', '15')],
    [w('w1', 'b1', 'q', 'b2', 'd')]
  );
}

// Gemeinsames Muster für 2-Eingang-Gatter: zwei Taster -> Gatter -> LED
function twoInputGate(type) {
  return P(
    [
      btn('b1', 90, 80, '1', '88'),
      btn('b2', 90, 240, '2', '87'),
      { id: 'b3', type, x: 360, y: 150 },
      led('b4', 620, 160, '0', '15'),
    ],
    [
      w('w1', 'b1', 'q', 'b3', 'a'),
      w('w2', 'b2', 'q', 'b3', 'b'),
      w('w3', 'b3', 'y', 'b4', 'd'),
    ]
  );
}
const exampleAnd = () => twoInputGate('and2');
const exampleOr = () => twoInputGate('or2');
const exampleXor = () => twoInputGate('xor2'); // Wechselschalter

// 6) Inverter: LED leuchtet, wenn Taster NICHT gedrückt
function exampleNot() {
  return P(
    [btn('b1', 100, 140, '1', '88'), { id: 'b2', type: 'not', x: 360, y: 150 }, led('b3', 600, 160, '0', '15')],
    [w('w1', 'b1', 'q', 'b2', 'a'), w('w2', 'b2', 'y', 'b3', 'd')]
  );
}

// 7) Zwei LEDs blinken unterschiedlich schnell (ein Takt, zwei Teiler)
function exampleTwoBlink() {
  return P(
    [
      clk('b1', 70, 170),
      { id: 'b2', type: 'blink', x: 300, y: 80, bits: 22 },
      { id: 'b3', type: 'blink', x: 300, y: 260, bits: 24 },
      led('b4', 560, 90, '0', '15'),
      led('b5', 560, 270, '1', '16'),
    ],
    [
      w('w1', 'b1', 'clk', 'b2', 'clk'),
      w('w2', 'b1', 'clk', 'b3', 'clk'),
      w('w3', 'b2', 'q', 'b4', 'd'),
      w('w4', 'b3', 'q', 'b5', 'd'),
    ]
  );
}

// 8) Toggle-Flipflop: jeder Tastendruck schaltet die LED um
//    (DFF mit Rückkopplung über NOT; Taster als Takt – auf HW ggf. prellend)
function exampleToggle() {
  return P(
    [
      btn('b1', 90, 170, '1', '88'),
      { id: 'b2', type: 'dff', x: 340, y: 150 },
      { id: 'b3', type: 'not', x: 340, y: 320 },
      led('b4', 600, 160, '0', '15'),
    ],
    [
      w('w1', 'b1', 'q', 'b2', 'clk'),
      w('w2', 'b2', 'q', 'b3', 'a'),
      w('w3', 'b3', 'y', 'b2', 'd'),
      w('w4', 'b2', 'q', 'b4', 'd'),
    ]
  );
}

// 9) Binärzähler auf den LEDs (Bus): 27 MHz -> Zähler(6) -> LED-Bank
function exampleCounterLeds() {
  return P(
    [
      clk('b1', 70, 170),
      { id: 'b2', type: 'counter', x: 330, y: 150, bits: 6, prescale: 21 },
      { id: 'b3', type: 'ledbank', x: 610, y: 160, signal: 'leds', invert: true },
    ],
    [
      w('w1', 'b1', 'clk', 'b2', 'clk'),
      w('w2', 'b2', 'q', 'b3', 'd'),
    ]
  );
}

// 10) Demo-Mikrocontroller: 27 MHz -> MCU (zählt) -> LED-Bank
function exampleMcu() {
  return P(
    [
      clk('b1', 70, 170),
      { id: 'b2', type: 'nanomcu', x: 320, y: 150, prog: '10 40 21 51', prescale: 21 },
      { id: 'b3', type: 'ledbank', x: 620, y: 160, signal: 'leds', invert: true },
    ],
    [
      w('w1', 'b1', 'clk', 'b2', 'clk'),
      w('w2', 'b2', 'out', 'b3', 'd'),
    ]
  );
}

const EXAMPLES = [
  { id: 'blinky', name: 'Blinky (LED blinkt)', build: exampleBlinky },
  { id: 'counterleds', name: 'Binärzähler auf LEDs (Bus)', build: exampleCounterLeds },
  { id: 'mcu', name: 'Mikrocontroller zählt auf LEDs', build: exampleMcu },
  { id: 'button', name: 'Taster schaltet LED', build: exampleButton },
  { id: 'and', name: 'UND-Gatter (2 Taster)', build: exampleAnd },
  { id: 'or', name: 'ODER-Gatter (2 Taster)', build: exampleOr },
  { id: 'xor', name: 'XOR / Wechselschalter', build: exampleXor },
  { id: 'not', name: 'Inverter (NOT)', build: exampleNot },
  { id: 'twoblink', name: 'Zwei LEDs, zwei Takte', build: exampleTwoBlink },
  { id: 'toggle', name: 'Toggle-Flipflop (Taster)', build: exampleToggle },
];

window.Project = { emptyProject, exampleBlinky, EXAMPLES };
