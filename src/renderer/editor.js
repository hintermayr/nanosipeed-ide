'use strict';
/*
 * SVG-Schaltplan-Editor: Blöcke platzieren, verschieben, Ports verdrahten,
 * auswählen und löschen. Reiner Vanilla-Code, keine Abhängigkeiten.
 */

const SVGNS = 'http://www.w3.org/2000/svg';
const BW = 152;          // Blockbreite
const HEAD = 26;         // Kopfhöhe
const PS = 24;           // Port-Abstand
const PR = 5;            // Port-Radius

function el(tag, attrs, children) {
  const e = document.createElementNS(SVGNS, tag);
  if (attrs) for (const k in attrs) e.setAttribute(k, attrs[k]);
  if (children) children.forEach((c) => e.appendChild(c));
  return e;
}

const LOGICAL_W = 2400, LOGICAL_H = 1500;

function createEditor(svg, hooks) {
  let state = { blocks: [], wires: [] };
  let counter = 1;
  let selection = null; // {kind:'block'|'wire', id}
  let drag = null;      // {mode, ...}
  let zoom = 1;

  svg.setAttribute('viewBox', `0 0 ${LOGICAL_W} ${LOGICAL_H}`);
  function applyZoom() {
    svg.setAttribute('width', LOGICAL_W * zoom);
    svg.setAttribute('height', LOGICAL_H * zoom);
  }
  function setZoom(z) { zoom = Math.max(0.2, Math.min(z, 4)); applyZoom(); return zoom; }
  applyZoom();

  // ---------- Undo / Redo ----------
  const undoStack = [], redoStack = [];
  const MAX_HISTORY = 100;
  let lastEditKey = null;
  function snapshot() {
    undoStack.push(JSON.stringify(state));
    if (undoStack.length > MAX_HISTORY) undoStack.shift();
    redoStack.length = 0;
    lastEditKey = null;
  }
  // Mehrere Änderungen derselben Eigenschaft (z. B. Tippen) = ein Undo-Schritt
  function snapshotProp(id, key) {
    const sig = id + '/' + key;
    if (lastEditKey === sig) return;
    snapshot();
    lastEditKey = sig;
  }
  function restore(json) {
    state = JSON.parse(json);
    selection = null;
    render(); emitChange(); emitSelect();
  }
  function undo() {
    if (!undoStack.length) return;
    redoStack.push(JSON.stringify(state));
    restore(undoStack.pop());
  }
  function redo() {
    if (!redoStack.length) return;
    undoStack.push(JSON.stringify(state));
    restore(redoStack.pop());
  }

  function emitChange() { hooks.onChange && hooks.onChange(getState()); }
  function emitSelect() { hooks.onSelect && hooks.onSelect(selection ? byId(selection.id) : null, selection); }

  function getState() { return JSON.parse(JSON.stringify(state)); }
  function setState(s) {
    state = s && s.blocks ? JSON.parse(JSON.stringify(s)) : { blocks: [], wires: [] };
    let max = 0;
    state.blocks.forEach((b) => { const n = parseInt(String(b.id).replace(/\D/g, ''), 10); if (n > max) max = n; });
    state.wires.forEach((w) => { const n = parseInt(String(w.id).replace(/\D/g, ''), 10); if (n > max) max = n; });
    counter = max + 1;
    selection = null;
    undoStack.length = 0; redoStack.length = 0; lastEditKey = null;
    render(); emitChange(); emitSelect();
  }
  function byId(id) { return state.blocks.find((b) => b.id === id); }

  function addBlock(type, x, y) {
    const def = Blocks.getDef(type);
    if (!def) return;
    snapshot();
    const idx = state.blocks.filter((b) => b.type === type).length;
    const b = Object.assign(
      { id: 'b' + counter++, type, x: x ?? 120, y: y ?? 90 },
      def.make ? def.make(idx) : {}
    );
    state.blocks.push(b);
    selection = { kind: 'block', id: b.id };
    render(); emitChange(); emitSelect();
    return b;
  }

  function blockHeight(b) {
    const def = Blocks.getDef(b.type);
    const ins = def.ports.filter((p) => p.dir === 'in').length;
    const outs = def.ports.filter((p) => p.dir === 'out').length;
    return HEAD + Math.max(ins, outs, 1) * PS + 8;
  }
  function portPos(b, portName) {
    const def = Blocks.getDef(b.type);
    const ins = def.ports.filter((p) => p.dir === 'in');
    const outs = def.ports.filter((p) => p.dir === 'out');
    let i = ins.findIndex((p) => p.name === portName);
    if (i >= 0) return { x: b.x, y: b.y + HEAD + i * PS + PS / 2 };
    let o = outs.findIndex((p) => p.name === portName);
    return { x: b.x + BW, y: b.y + HEAD + o * PS + PS / 2 };
  }

  function clientToSvg(e) {
    const r = svg.getBoundingClientRect();
    return { x: (e.clientX - r.left) / zoom, y: (e.clientY - r.top) / zoom };
  }

  function deleteSelection() {
    if (!selection) return;
    snapshot();
    if (selection.kind === 'block') {
      state.blocks = state.blocks.filter((b) => b.id !== selection.id);
      state.wires = state.wires.filter((w) => w.from.block !== selection.id && w.to.block !== selection.id);
    } else {
      state.wires = state.wires.filter((w) => w.id !== selection.id);
    }
    selection = null;
    render(); emitChange(); emitSelect();
  }

  function updateSelectedProp(key, value) {
    if (!selection || selection.kind !== 'block') return;
    const b = byId(selection.id);
    if (b && b[key] !== value) { snapshotProp(b.id, key); b[key] = value; render(); emitChange(); }
  }

  // ---------- Kopieren / Einfügen / Duplizieren / Verschieben ----------
  let clipboard = null;
  function copySelection() {
    if (selection && selection.kind === 'block') {
      const b = byId(selection.id);
      if (b) clipboard = JSON.parse(JSON.stringify(b));
    }
  }
  function pasteClipboard() {
    if (!clipboard) return;
    snapshot();
    const nb = Object.assign(JSON.parse(JSON.stringify(clipboard)), {
      id: 'b' + counter++,
      x: (clipboard.x || 100) + 30,
      y: (clipboard.y || 100) + 30,
    });
    state.blocks.push(nb);
    selection = { kind: 'block', id: nb.id };
    render(); emitChange(); emitSelect();
  }
  function duplicateSelection() {
    if (selection && selection.kind === 'block') { copySelection(); pasteClipboard(); }
  }
  function nudge(dx, dy) {
    if (!selection || selection.kind !== 'block') return;
    const b = byId(selection.id);
    if (!b) return;
    snapshotProp(b.id, 'nudge');
    b.x += dx; b.y += dy; render(); emitChange();
  }

  // ---------- Rendering ----------
  function render() {
    while (svg.firstChild) svg.removeChild(svg.firstChild);

    // Raster
    const defs = el('defs');
    const pat = el('pattern', { id: 'grid', width: 20, height: 20, patternUnits: 'userSpaceOnUse' });
    pat.appendChild(el('path', { d: 'M 20 0 L 0 0 0 20', fill: 'none', stroke: '#2a3140', 'stroke-width': 1 }));
    defs.appendChild(pat);
    svg.appendChild(defs);
    svg.appendChild(el('rect', { x: 0, y: 0, width: '100%', height: '100%', fill: 'url(#grid)' }));

    // Drähte
    state.wires.forEach((w) => {
      const a = byId(w.from.block), b = byId(w.to.block);
      if (!a || !b) return;
      const p1 = portPos(a, w.from.port), p2 = portPos(b, w.to.port);
      const dx = Math.max(30, Math.abs(p2.x - p1.x) / 2);
      const d = `M ${p1.x} ${p1.y} C ${p1.x + dx} ${p1.y}, ${p2.x - dx} ${p2.y}, ${p2.x} ${p2.y}`;
      const sel = selection && selection.kind === 'wire' && selection.id === w.id;
      const hit = el('path', { d, fill: 'none', stroke: 'transparent', 'stroke-width': 12, style: 'cursor:pointer' });
      const path = el('path', { d, fill: 'none', stroke: sel ? '#ffcc44' : '#8fb7ff', 'stroke-width': sel ? 3 : 2 });
      hit.addEventListener('mousedown', (e) => { e.stopPropagation(); select('wire', w.id); });
      svg.appendChild(hit); svg.appendChild(path);
    });

    // temporärer Draht
    if (drag && drag.mode === 'wire' && drag.cur) {
      const d = `M ${drag.start.x} ${drag.start.y} L ${drag.cur.x} ${drag.cur.y}`;
      svg.appendChild(el('path', { d, fill: 'none', stroke: '#ffcc44', 'stroke-width': 2, 'stroke-dasharray': '4 3' }));
    }

    // Blöcke
    state.blocks.forEach((b) => renderBlock(b));
  }

  function renderBlock(b) {
    const def = Blocks.getDef(b.type);
    const h = blockHeight(b);
    const g = el('g', { transform: `translate(${b.x},${b.y})` });
    const sel = selection && selection.kind === 'block' && selection.id === b.id;

    g.appendChild(el('rect', {
      x: 0, y: 0, width: BW, height: h, rx: 7,
      fill: '#222938', stroke: sel ? '#ffcc44' : '#3b4454', 'stroke-width': sel ? 2 : 1.5,
    }));
    g.appendChild(el('rect', { x: 0, y: 0, width: BW, height: HEAD, rx: 7, fill: def.color }));
    g.appendChild(el('rect', { x: 0, y: HEAD - 7, width: BW, height: 7, fill: def.color }));

    const title = el('text', { x: 8, y: 17, fill: '#fff', 'font-size': 12, 'font-weight': 600 });
    title.textContent = subtitle(b, def);
    g.appendChild(title);

    // Körper = ziehbar
    const body = el('rect', { x: 0, y: 0, width: BW, height: h, fill: 'transparent', style: 'cursor:move' });
    body.addEventListener('mousedown', (e) => {
      e.stopPropagation();
      const p = clientToSvg(e);
      select('block', b.id);
      drag = { mode: 'move', id: b.id, dx: p.x - b.x, dy: p.y - b.y };
    });
    g.appendChild(body);

    // Ports
    def.ports.forEach((p) => {
      const pos = portPos(b, p.name);
      const lx = pos.x - b.x, ly = pos.y - b.y;
      const c = el('circle', {
        cx: lx, cy: ly, r: PR, fill: p.dir === 'out' ? '#8fb7ff' : '#0e9f6e',
        stroke: '#11151c', 'stroke-width': 1.5, style: 'cursor:crosshair',
      });
      c.addEventListener('mousedown', (e) => { e.stopPropagation(); onPortDown(b, p, e); });
      c.addEventListener('mouseup', (e) => { e.stopPropagation(); onPortUp(b, p); });
      g.appendChild(c);
      const t = el('text', {
        x: p.dir === 'in' ? lx + 9 : lx - 9, y: ly + 4,
        fill: '#aeb7c6', 'font-size': 10,
        'text-anchor': p.dir === 'in' ? 'start' : 'end',
      });
      t.textContent = p.name;
      g.appendChild(t);
    });

    svg.appendChild(g);
  }

  function subtitle(b, def) {
    if (b.type === 'led' || b.type === 'button') return `${def.label} ${b.signal || ''}`.trim();
    if (b.type === 'clk27') return def.label;
    return def.label;
  }

  // ---------- Wire-Zeichnen ----------
  function onPortDown(b, p, e) {
    if (p.dir !== 'out') return; // Drähte starten am Ausgang
    const pos = portPos(b, p.name);
    drag = { mode: 'wire', from: { block: b.id, port: p.name }, start: pos, cur: pos };
    render();
  }
  function onPortUp(b, p) {
    if (!drag || drag.mode !== 'wire') return;
    if (p.dir === 'in' && drag.from.block !== b.id) {
      snapshot();
      // bestehende Quelle dieses Eingangs ersetzen
      state.wires = state.wires.filter((w) => !(w.to.block === b.id && w.to.port === p.name));
      state.wires.push({ id: 'w' + counter++, from: drag.from, to: { block: b.id, port: p.name } });
      emitChange();
    }
    drag = null;
    render();
  }

  function select(kind, id) {
    selection = { kind, id };
    render(); emitSelect();
  }

  // ---------- globale Maus-Events ----------
  svg.addEventListener('mousedown', () => { selection = null; render(); emitSelect(); });
  window.addEventListener('mousemove', (e) => {
    if (!drag) return;
    const p = clientToSvg(e);
    if (drag.mode === 'move') {
      const b = byId(drag.id);
      if (b) {
        if (!drag.moved) { snapshot(); drag.moved = true; }
        b.x = Math.round((p.x - drag.dx) / 10) * 10; b.y = Math.round((p.y - drag.dy) / 10) * 10; render();
      }
    } else if (drag.mode === 'wire') {
      drag.cur = p; render();
    }
  });
  window.addEventListener('mouseup', () => {
    if (drag && drag.mode === 'move') { drag = null; emitChange(); }
    else if (drag && drag.mode === 'wire') { drag = null; render(); }
  });
  window.addEventListener('keydown', (e) => {
    const inField = document.activeElement && /INPUT|SELECT|TEXTAREA/.test(document.activeElement.tagName);
    if (inField) return;
    const ctrl = e.ctrlKey || e.metaKey;
    const key = e.key.toLowerCase();
    if (ctrl && key === 'z' && !e.shiftKey) { e.preventDefault(); undo(); }
    else if (ctrl && (key === 'y' || (key === 'z' && e.shiftKey))) { e.preventDefault(); redo(); }
    else if (ctrl && key === 'c') { e.preventDefault(); copySelection(); }
    else if (ctrl && key === 'v') { e.preventDefault(); pasteClipboard(); }
    else if (ctrl && key === 'd') { e.preventDefault(); duplicateSelection(); }
    else if ((e.key === 'Delete' || e.key === 'Backspace') && selection) { e.preventDefault(); deleteSelection(); }
    else if (key.startsWith('arrow') && selection && selection.kind === 'block') {
      e.preventDefault();
      const s = e.shiftKey ? 1 : 10;
      if (key === 'arrowup') nudge(0, -s);
      else if (key === 'arrowdown') nudge(0, s);
      else if (key === 'arrowleft') nudge(-s, 0);
      else if (key === 'arrowright') nudge(s, 0);
    }
  });

  render();
  return { getState, setState, addBlock, deleteSelection, updateSelectedProp,
    getSelected: () => (selection && selection.kind === 'block' ? byId(selection.id) : null),
    setZoom, getZoom: () => zoom, zoomBy: (f) => setZoom(zoom * f),
    undo, redo, duplicate: duplicateSelection };
}

window.createEditor = createEditor;
