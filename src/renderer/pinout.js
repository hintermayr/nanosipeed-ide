'use strict';
/*
 * Grafische Pinout-Übersicht des Sipeed Tang Nano 20K.
 * Pin-Nummern verifiziert gegen Sipeeds offizielle Beispiel-Constraints
 * (github.com/sipeed/TangNano-20K-example) und apicula.
 */

// Funktionsgruppen -> {Name, Gowin-Pin, von der IDE genutzt?}
const PINGROUPS = [
  {
    key: 'clk', title: 'Takt', color: '#2d6cdf', pins: [
      { name: '27 MHz System-Takt', pin: '4', used: true },
    ],
  },
  {
    key: 'led', title: 'LEDs (aktiv LOW)', color: '#0e9f6e', pins: [
      { name: 'LED0', pin: '15', used: true }, { name: 'LED1', pin: '16', used: true },
      { name: 'LED2', pin: '17', used: true }, { name: 'LED3', pin: '18', used: true },
      { name: 'LED4', pin: '19', used: true }, { name: 'LED5', pin: '20', used: true },
    ],
  },
  {
    key: 'btn', title: 'Taster (aktiv LOW)', color: '#c77d2e', pins: [
      { name: 'S1 / BTN1', pin: '88', used: true }, { name: 'S2 / BTN2', pin: '87', used: true },
    ],
  },
  {
    key: 'uart', title: 'UART (Onboard-USB-Brücke)', color: '#7a4fd0', pins: [
      { name: 'UART TX', pin: '69', used: true }, { name: 'UART RX', pin: '70', used: false },
    ],
  },
  {
    key: 'hdmi', title: 'HDMI / TMDS', color: '#b0477a', pins: [
      { name: 'TMDS Clk +', pin: '33' }, { name: 'TMDS Clk −', pin: '34' },
      { name: 'TMDS D0 +', pin: '35' }, { name: 'TMDS D0 −', pin: '36' },
      { name: 'TMDS D1 +', pin: '37' }, { name: 'TMDS D1 −', pin: '38' },
      { name: 'TMDS D2 +', pin: '39' }, { name: 'TMDS D2 −', pin: '40' },
    ],
  },
  {
    key: 'sd', title: 'TF-/SD-Karte (SPI/SDIO)', color: '#5a84a8', pins: [
      { name: 'SD CLK', pin: '83' }, { name: 'SD CMD/MOSI', pin: '82' },
      { name: 'SD DAT0/MISO', pin: '84' }, { name: 'SD DAT1', pin: '85' },
      { name: 'SD DAT2', pin: '80' }, { name: 'SD DAT3/CS', pin: '81' },
    ],
  },
];

const PNS = 'http://www.w3.org/2000/svg';
function pe(tag, attrs, text) {
  const e = document.createElementNS(PNS, tag);
  for (const k in attrs) e.setAttribute(k, attrs[k]);
  if (text != null) e.textContent = text;
  return e;
}

// kleines Bauteil mit Beschriftung + Pin-Nummer
function part(svg, x, y, w, h, fill, label, pin) {
  const g = pe('g', {});
  g.appendChild(pe('rect', { x, y, width: w, height: h, rx: 4, fill, stroke: '#0c1016', 'stroke-width': 1 }));
  g.appendChild(pe('text', Object.assign({ x: x + w / 2, y: y + h / 2 + 1, fill: '#fff', 'font-size': 10, 'text-anchor': 'middle' }), label));
  if (pin != null) {
    const t = pe('text', { x: x + w / 2, y: y + h + 12, fill: '#aeb7c6', 'font-size': 10, 'text-anchor': 'middle', 'font-weight': 600 }, pin);
    g.appendChild(t);
  }
  svg.appendChild(g);
}

function renderBoardSvg() {
  const W = 300, H = 560;
  const svg = pe('svg', { width: W, height: H, viewBox: `0 0 ${W} ${H}`, style: 'max-width:100%' });
  // Platine
  svg.appendChild(pe('rect', { x: 20, y: 10, width: W - 40, height: H - 20, rx: 10, fill: '#17603a', stroke: '#0b2f1d', 'stroke-width': 2 }));
  svg.appendChild(pe('text', { x: W / 2, y: 30, fill: '#d7ffe8', 'font-size': 12, 'text-anchor': 'middle', 'font-weight': 700 }, 'Tang Nano 20K'));

  // Pin-Header (zwei Reihen entlang der Längskanten)
  for (const hx of [30, W - 42]) {
    for (let i = 0; i < 14; i++) {
      svg.appendChild(pe('circle', { cx: hx + 6, cy: 70 + i * 28, r: 4, fill: '#caa64a', stroke: '#0c1016' }));
    }
  }
  svg.appendChild(pe('text', { x: 36, y: 56, fill: '#9aa6b7', 'font-size': 9 }, 'Header'));
  svg.appendChild(pe('text', { x: W - 60, y: 56, fill: '#9aa6b7', 'font-size': 9 }, 'Header'));

  // FPGA
  part(svg, W / 2 - 42, 230, 84, 84, '#1b1b22', 'GW2AR-18C', null);
  svg.appendChild(pe('text', { x: W / 2, y: 328, fill: '#7c899a', 'font-size': 9, 'text-anchor': 'middle' }, 'FPGA (QN88)'));

  // 6 LEDs in einer Reihe
  const ledPins = ['15', '16', '17', '18', '19', '20'];
  ledPins.forEach((p, i) => {
    const x = 70 + i * 28;
    svg.appendChild(pe('circle', { cx: x, cy: 150, r: 7, fill: '#f04b4b', stroke: '#0c1016' }));
    svg.appendChild(pe('text', { x, y: 170, fill: '#aeb7c6', 'font-size': 9, 'text-anchor': 'middle' }, p));
  });
  svg.appendChild(pe('text', { x: W / 2, y: 128, fill: '#d7ffe8', 'font-size': 10, 'text-anchor': 'middle' }, '6× LED (15–20)'));

  // Taster
  part(svg, 70, 380, 44, 30, '#2a3342', 'S1', '88');
  part(svg, W - 114, 380, 44, 30, '#2a3342', 'S2', '87');

  // HDMI + TF + USB-C
  part(svg, W / 2 - 55, 445, 50, 26, '#b0477a', 'HDMI', '33–40');
  part(svg, W / 2 + 5, 445, 50, 26, '#5a84a8', 'TF', '80–85');
  part(svg, W / 2 - 30, 515, 60, 24, '#111', 'USB-C', null);
  svg.appendChild(pe('text', { x: W / 2, y: 552, fill: '#7c899a', 'font-size': 9, 'text-anchor': 'middle' }, 'UART-Brücke: TX 69 / RX 70'));

  return svg;
}

function renderPinTable() {
  const wrap = document.createElement('div');
  PINGROUPS.forEach((grp) => {
    const h = document.createElement('div');
    h.className = 'pin-grp';
    h.innerHTML = `<span class="dot" style="background:${grp.color}"></span>${grp.title}`;
    wrap.appendChild(h);
    const tbl = document.createElement('table');
    tbl.className = 'pin-table';
    grp.pins.forEach((p) => {
      const used = p.used ? '<span class="used">IDE</span>' : '';
      const tr = document.createElement('tr');
      tr.innerHTML = `<td>${p.name}</td><td class="pin">${p.pin}</td><td class="u">${used}</td>`;
      tbl.appendChild(tr);
    });
    wrap.appendChild(tbl);
  });
  const note = document.createElement('p');
  note.className = 'pin-note';
  note.innerHTML =
    'Pins verifiziert gegen Sipeeds offizielle Beispiel-Constraints. Weitere freie Header-GPIOs ' +
    'siehe offizielles Pinout-Diagramm im Sipeed-Wiki.';
  wrap.appendChild(note);
  return wrap;
}

function renderPinout(container) {
  container.innerHTML = '';
  const left = document.createElement('div');
  left.className = 'pin-board';
  left.appendChild(renderBoardSvg());
  const right = document.createElement('div');
  right.className = 'pin-list';
  right.appendChild(renderPinTable());
  container.appendChild(left);
  container.appendChild(right);
}

window.Pinout = { PINGROUPS, renderPinout };
