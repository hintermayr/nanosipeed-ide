'use strict';
/* Projekt-Verwaltung: leeres Projekt und ein Blinky-Startbeispiel. */

function emptyProject() {
  return { version: 1, board: 'tangnano20k', blocks: [], wires: [] };
}

// Blinky: 27 MHz -> Taktteiler -> LED
function exampleBlinky() {
  return {
    version: 1,
    board: 'tangnano20k',
    blocks: [
      { id: 'b1', type: 'clk27', x: 80, y: 120, signal: 'clk', pin: '4' },
      { id: 'b2', type: 'blink', x: 320, y: 110, bits: 23 },
      { id: 'b3', type: 'led', x: 580, y: 120, signal: 'led0', pin: '15', invert: true },
    ],
    wires: [
      { id: 'w1', from: { block: 'b1', port: 'clk' }, to: { block: 'b2', port: 'clk' } },
      { id: 'w2', from: { block: 'b2', port: 'q' }, to: { block: 'b3', port: 'd' } },
    ],
  };
}

window.Project = { emptyProject, exampleBlinky };
