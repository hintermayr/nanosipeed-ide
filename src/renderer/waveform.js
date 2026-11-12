'use strict';
/*
 * Minimaler VCD-Parser + Waveform-Renderer für den eingebauten
 * Simulator/Debugger. Zeigt digitale Signale als Zeitverlauf mit Cursor
 * und liest an der Cursor-Position alle Signalwerte aus.
 */

function parseVCD(text) {
  const lines = text.split(/\r?\n/);
  const signals = [];     // {id, name, width}
  const byId = {};        // id -> signal
  const changes = {};     // id -> [[time, value], ...]
  const scope = [];
  let timescale = '1ns';
  let inDefs = true;
  let t = 0;
  let maxT = 0;

  const ensure = (id) => { if (!changes[id]) changes[id] = []; return changes[id]; };

  for (let i = 0; i < lines.length; i++) {
    let line = lines[i].trim();
    if (!line) continue;

    if (inDefs) {
      if (line.startsWith('$timescale')) {
        const m = line.match(/\$timescale\s+(.+?)\s+\$end/);
        if (m) timescale = m[1].trim();
        else { const n = lines[i + 1] ? lines[i + 1].trim() : ''; if (n) timescale = n; }
      } else if (line.startsWith('$scope')) {
        const p = line.split(/\s+/); scope.push(p[2] || '');
      } else if (line.startsWith('$upscope')) {
        scope.pop();
      } else if (line.startsWith('$var')) {
        // $var <type> <width> <id> <name> [range] $end
        const p = line.replace(/\$end$/, '').trim().split(/\s+/);
        const width = parseInt(p[2], 10);
        const id = p[3];
        let name = p[4] || id;
        if (p[5] && p[5].startsWith('[')) name += p[5];
        if (!byId[id]) {
          const sig = { id, name, width, scope: scope.join('.') };
          byId[id] = sig; signals.push(sig);
        }
        ensure(id);
      } else if (line.startsWith('$enddefinitions')) {
        inDefs = false;
      }
      continue;
    }

    // value section
    if (line[0] === '#') {
      t = parseInt(line.slice(1), 10);
      if (t > maxT) maxT = t;
    } else if (line[0] === 'b' || line[0] === 'B') {
      const sp = line.indexOf(' ');
      const val = line.slice(1, sp);
      const id = line.slice(sp + 1);
      ensure(id).push([t, val]);
    } else if (line[0] === 'r' || line[0] === 'R') {
      const sp = line.indexOf(' ');
      ensure(line.slice(sp + 1)).push([t, line.slice(1, sp)]);
    } else {
      // scalar: <value><id>
      const val = line[0];
      const id = line.slice(1);
      if (id) ensure(id).push([t, val]);
    }
  }

  return { signals, changes, endTime: maxT || 1, timescale };
}

function valueAt(changes, id, time) {
  const arr = changes[id];
  if (!arr || arr.length === 0) return 'x';
  let lo = 0, hi = arr.length - 1, res = arr[0][1];
  if (time < arr[0][0]) return 'x';
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (arr[mid][0] <= time) { res = arr[mid][1]; lo = mid + 1; }
    else hi = mid - 1;
  }
  return res;
}

const WNS = 'http://www.w3.org/2000/svg';
function we(tag, attrs) {
  const e = document.createElementNS(WNS, tag);
  for (const k in attrs) e.setAttribute(k, attrs[k]);
  return e;
}

/**
 * Zeichnet die Wellenformen. options.onCursor(time, valuesMap) wird bei
 * Klick/Bewegung aufgerufen.
 */
function renderWaves(container, parsed, options) {
  options = options || {};
  container.innerHTML = '';
  const { signals, changes, endTime } = parsed;
  const zoom = options.zoom || 1;
  const labelW = 150;
  const laneH = 30;
  const padTop = 24;
  const basePlotW = Math.max((container.clientWidth || 800) - labelW - 40, 300);
  const plotW = basePlotW * zoom;
  const width = labelW + plotW + 20;
  const height = padTop + signals.length * laneH + 20;
  const scaleX = (tm) => labelW + (tm / endTime) * plotW;

  const svg = we('svg', { width, height, style: 'display:block' });

  // Zeitachse
  const axis = we('line', { x1: labelW, y1: padTop - 8, x2: labelW + plotW, y2: padTop - 8, stroke: '#3b4454' });
  svg.appendChild(axis);
  for (let k = 0; k <= 10; k++) {
    const tm = (endTime * k) / 10;
    const x = scaleX(tm);
    svg.appendChild(we('line', { x1: x, y1: padTop - 11, x2: x, y2: height - 10, stroke: '#242b38' }));
    const tx = we('text', { x: x + 2, y: padTop - 13, fill: '#6b7585', 'font-size': 9 });
    tx.textContent = Math.round(tm);
    svg.appendChild(tx);
  }

  signals.forEach((sig, idx) => {
    const y0 = padTop + idx * laneH;
    const yHi = y0 + 6;
    const yLo = y0 + laneH - 10;

    const lbl = we('text', { x: 8, y: y0 + laneH / 2, fill: '#cfd6e2', 'font-size': 11 });
    lbl.textContent = sig.name + (sig.width > 1 ? `[${sig.width}]` : '');
    svg.appendChild(lbl);

    const arr = changes[sig.id] || [];
    if (sig.width === 1) {
      let prevV = arr.length ? arr[0][1] : '0';
      const yFor = (v) => (v === '1' ? yHi : yLo);
      let path = `M ${labelW} ${yFor(prevV)}`;
      arr.forEach(([tm, v]) => {
        const x = scaleX(tm);
        path += ` H ${x} V ${yFor(v)}`;
        prevV = v;
      });
      path += ` H ${labelW + plotW}`;
      svg.appendChild(we('path', { d: path, fill: 'none', stroke: '#58d39b', 'stroke-width': 1.6 }));
    } else {
      // Mehr-Bit: Band mit Wert-Beschriftung
      const yMid = y0 + laneH / 2;
      const drawSeg = (x1, x2, val) => {
        svg.appendChild(we('line', { x1, y1: yHi, x2: x2, y2: yHi, stroke: '#f0a84b', 'stroke-width': 1.4 }));
        svg.appendChild(we('line', { x1, y1: yLo, x2: x2, y2: yLo, stroke: '#f0a84b', 'stroke-width': 1.4 }));
        const t = we('text', { x: (x1 + x2) / 2, y: yMid + 3, fill: '#f0c88b', 'font-size': 9, 'text-anchor': 'middle' });
        const dec = /^[01]+$/.test(val) ? parseInt(val, 2) : NaN;
        t.textContent = isNaN(dec) ? val : dec;
        svg.appendChild(t);
      };
      for (let j = 0; j < arr.length; j++) {
        const x1 = scaleX(arr[j][0]);
        const x2 = j + 1 < arr.length ? scaleX(arr[j + 1][0]) : labelW + plotW;
        if (x2 - x1 > 1) drawSeg(x1, x2, arr[j][1]);
      }
    }
    svg.appendChild(we('line', { x1: labelW, y1: y0 + laneH - 1, x2: labelW + plotW, y2: y0 + laneH - 1, stroke: '#1c222d' }));
  });

  // Cursor
  const cursor = we('line', { x1: labelW, y1: padTop - 11, x2: labelW, y2: height - 10, stroke: '#ffcc44', 'stroke-width': 1.2 });
  svg.appendChild(cursor);

  function updateCursor(clientX) {
    const r = svg.getBoundingClientRect();
    let x = clientX - r.left;
    x = Math.max(labelW, Math.min(labelW + plotW, x));
    cursor.setAttribute('x1', x); cursor.setAttribute('x2', x);
    const tm = ((x - labelW) / plotW) * endTime;
    if (options.onCursor) {
      const vals = {};
      signals.forEach((s) => { vals[s.name] = { value: valueAt(changes, s.id, tm), width: s.width }; });
      options.onCursor(tm, vals);
    }
  }
  svg.addEventListener('mousedown', (e) => updateCursor(e.clientX));
  svg.addEventListener('mousemove', (e) => { if (e.buttons & 1) updateCursor(e.clientX); });

  container.appendChild(svg);
  updateCursor(labelW);
}

window.Waveform = { parseVCD, renderWaves };
