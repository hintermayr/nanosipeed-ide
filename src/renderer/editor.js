'use strict';
/*
 * SVG-Schaltplan-Editor: Blöcke platzieren, verschieben, Ports verdrahten,
 * (mehrfach) auswählen, löschen, kopieren, Undo/Redo, Zoom. Vanilla, dependency-frei.
 */

const SVGNS = 'http://www.w3.org/2000/svg';
const BW = 152;          // Blockbreite
const HEAD = 26;         // Kopfhöhe
const PS = 24;           // Port-Abstand
const PR = 5;            // Port-Radius
const LOGICAL_W = 2400, LOGICAL_H = 1500;

function el(tag, attrs, children) {
  const e = document.createElementNS(SVGNS, tag);
  if (attrs) for (const k in attrs) e.setAttribute(k, attrs[k]);
  if (children) children.forEach((c) => e.appendChild(c));
  return e;
}

function createEditor(svg, hooks) {
  let state = { blocks: [], wires: [] };
  let counter = 1;
  let selBlocks = new Set();  // ausgewählte Block-IDs (Mehrfachauswahl)
  let selWire = null;         // ausgewählte Draht-ID (exklusiv zu Blöcken)
  let drag = null;            // {mode:'move'|'wire'|'box', ...}
  let zoom = 1;

  svg.setAttribute('viewBox', `0 0 ${LOGICAL_W} ${LOGICAL_H}`);
  function applyZoom() { svg.setAttribute('width', LOGICAL_W * zoom); svg.setAttribute('height', LOGICAL_H * zoom); }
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
  function snapshotProp(id, key) {  // gleiche Eigenschaft hintereinander = ein Undo-Schritt
    const sig = id + '/' + key;
    if (lastEditKey === sig) return;
    snapshot();
    lastEditKey = sig;
  }
  function restore(json) {
    state = JSON.parse(json);
    selBlocks = new Set(); selWire = null;
    render(); emitChange(); emitSelect();
  }
  function undo() { if (undoStack.length) { redoStack.push(JSON.stringify(state)); restore(undoStack.pop()); } }
  function redo() { if (redoStack.length) { undoStack.push(JSON.stringify(state)); restore(redoStack.pop()); } }

  function emitChange() { hooks.onChange && hooks.onChange(getState()); }
  function emitSelect() { hooks.onSelect && hooks.onSelect(getSelected()); }
  function getSelected() { return selBlocks.size === 1 ? byId([...selBlocks][0]) : null; }

  function getState() { return JSON.parse(JSON.stringify(state)); }
  function setState(s) {
    state = s && s.blocks ? JSON.parse(JSON.stringify(s)) : { blocks: [], wires: [] };
    let max = 0;
    state.blocks.forEach((b) => { const n = parseInt(String(b.id).replace(/\D/g, ''), 10); if (n > max) max = n; });
    state.wires.forEach((w) => { const n = parseInt(String(w.id).replace(/\D/g, ''), 10); if (n > max) max = n; });
    counter = max + 1;
    selBlocks = new Set(); selWire = null;
    undoStack.length = 0; redoStack.length = 0; lastEditKey = null;
    render(); emitChange(); emitSelect();
  }
  function byId(id) { return state.blocks.find((b) => b.id === id); }

  function addBlock(type, x, y) {
    const def = Blocks.getDef(type);
    if (!def) return;
    snapshot();
    const idx = state.blocks.filter((b) => b.type === type).length;
    const b = Object.assign({ id: 'b' + counter++, type, x: x ?? 120, y: y ?? 90 }, def.make ? def.make(idx) : {});
    state.blocks.push(b);
    selBlocks = new Set([b.id]); selWire = null;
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
    const i = ins.findIndex((p) => p.name === portName);
    if (i >= 0) return { x: b.x, y: b.y + HEAD + i * PS + PS / 2 };
    const o = outs.findIndex((p) => p.name === portName);
    return { x: b.x + BW, y: b.y + HEAD + o * PS + PS / 2 };
  }

  function clientToSvg(e) {
    const r = svg.getBoundingClientRect();
    return { x: (e.clientX - r.left) / zoom, y: (e.clientY - r.top) / zoom };
  }

  function deleteSelection() {
    if (selWire) {
      snapshot();
      state.wires = state.wires.filter((w) => w.id !== selWire);
      selWire = null;
      render(); emitChange(); emitSelect();
      return;
    }
    if (selBlocks.size) {
      snapshot();
      const ids = selBlocks;
      state.blocks = state.blocks.filter((b) => !ids.has(b.id));
      state.wires = state.wires.filter((w) => !ids.has(w.from.block) && !ids.has(w.to.block));
      selBlocks = new Set();
      render(); emitChange(); emitSelect();
    }
  }

  function updateSelectedProp(key, value) {
    if (selBlocks.size !== 1) return;
    const id = [...selBlocks][0];
    const b = byId(id);
    if (b && b[key] !== value) { snapshotProp(id, key); b[key] = value; render(); emitChange(); }
  }

  // ---------- Kopieren / Einfügen / Duplizieren / Verschieben ----------
  let clipboard = null;
  function copySelection() {
    if (selBlocks.size) clipboard = [...selBlocks].map((id) => JSON.parse(JSON.stringify(byId(id)))).filter(Boolean);
  }
  function pasteClipboard() {
    if (!clipboard || !clipboard.length) return;
    snapshot();
    selBlocks = new Set(); selWire = null;
    clipboard.forEach((src) => {
      const nb = JSON.parse(JSON.stringify(src));
      nb.id = 'b' + counter++;
      nb.x = (src.x || 100) + 30;
      nb.y = (src.y || 100) + 30;
      state.blocks.push(nb);
      selBlocks.add(nb.id);
    });
    render(); emitChange(); emitSelect();
  }
  function duplicateSelection() { if (selBlocks.size) { copySelection(); pasteClipboard(); } }
  function bringToFront() {
    if (!selBlocks.size) return;
    snapshot();
    const sel = state.blocks.filter((b) => selBlocks.has(b.id));
    state.blocks = state.blocks.filter((b) => !selBlocks.has(b.id)).concat(sel);
    render(); emitChange();
  }
  function nudge(dx, dy) {
    if (!selBlocks.size) return;
    snapshotProp('sel', 'nudge');
    selBlocks.forEach((id) => { const b = byId(id); if (b) { b.x += dx; b.y += dy; } });
    render(); emitChange();
  }

  // ---------- Auswahl ----------
  function selectOneBlock(id) { selWire = null; selBlocks = new Set([id]); emitSelect(); }
  function toggleBlock(id) { selWire = null; if (selBlocks.has(id)) selBlocks.delete(id); else selBlocks.add(id); emitSelect(); }
  function selectWire(id) { selBlocks = new Set(); selWire = id; emitSelect(); }
  function clearSelection() { selBlocks = new Set(); selWire = null; emitSelect(); }

  // ---------- Rendering ----------
  function render() {
    while (svg.firstChild) svg.removeChild(svg.firstChild);

    const defs = el('defs');
    const pat = el('pattern', { id: 'grid', width: 20, height: 20, patternUnits: 'userSpaceOnUse' });
    pat.appendChild(el('path', { d: 'M 20 0 L 0 0 0 20', fill: 'none', stroke: '#2a3140', 'stroke-width': 1 }));
    defs.appendChild(pat);
    svg.appendChild(defs);
    svg.appendChild(el('rect', { x: 0, y: 0, width: '100%', height: '100%', fill: 'url(#grid)' }));

    state.wires.forEach((w) => {
      const a = byId(w.from.block), b = byId(w.to.block);
      if (!a || !b) return;
      const p1 = portPos(a, w.from.port), p2 = portPos(b, w.to.port);
      const dx = Math.max(30, Math.abs(p2.x - p1.x) / 2);
      const d = `M ${p1.x} ${p1.y} C ${p1.x + dx} ${p1.y}, ${p2.x - dx} ${p2.y}, ${p2.x} ${p2.y}`;
      const sel = selWire === w.id;
      const hit = el('path', { d, fill: 'none', stroke: 'transparent', 'stroke-width': 12, style: 'cursor:pointer' });
      const path = el('path', { d, fill: 'none', stroke: sel ? '#ffcc44' : '#8fb7ff', 'stroke-width': sel ? 3 : 2 });
      hit.addEventListener('mousedown', (e) => { e.stopPropagation(); if (e.button === 0) selectWire(w.id); render(); });
      svg.appendChild(hit); svg.appendChild(path);
    });

    if (drag && drag.mode === 'wire' && drag.cur) {
      const d = `M ${drag.start.x} ${drag.start.y} L ${drag.cur.x} ${drag.cur.y}`;
      svg.appendChild(el('path', { d, fill: 'none', stroke: '#ffcc44', 'stroke-width': 2, 'stroke-dasharray': '4 3' }));
    }

    state.blocks.forEach((b) => renderBlock(b));

    // Auswahl-Rahmen (Box-Select)
    if (drag && drag.mode === 'box') {
      const x = Math.min(drag.x0, drag.x1), y = Math.min(drag.y0, drag.y1);
      const w = Math.abs(drag.x1 - drag.x0), h = Math.abs(drag.y1 - drag.y0);
      svg.appendChild(el('rect', { x, y, width: w, height: h, fill: 'rgba(45,108,223,0.12)', stroke: '#2d6cdf', 'stroke-width': 1, 'stroke-dasharray': '5 3' }));
    }
  }

  function renderBlock(b) {
    const def = Blocks.getDef(b.type);
    if (!def) return;
    const h = blockHeight(b);
    const g = el('g', { transform: `translate(${b.x},${b.y})` });
    const sel = selBlocks.has(b.id);

    g.appendChild(el('rect', {
      x: 0, y: 0, width: BW, height: h, rx: 7,
      fill: '#222938', stroke: sel ? '#ffcc44' : '#3b4454', 'stroke-width': sel ? 2 : 1.5,
    }));
    g.appendChild(el('rect', { x: 0, y: 0, width: BW, height: HEAD, rx: 7, fill: def.color }));
    g.appendChild(el('rect', { x: 0, y: HEAD - 7, width: BW, height: 7, fill: def.color }));

    const title = el('text', { x: 8, y: 17, fill: '#fff', 'font-size': 12, 'font-weight': 600 });
    title.textContent = subtitle(b, def);
    g.appendChild(title);

    const body = el('rect', { x: 0, y: 0, width: BW, height: h, fill: 'transparent', style: 'cursor:move' });
    body.addEventListener('mousedown', (e) => {
      e.stopPropagation();
      if (e.button !== 0) return;
      if (e.shiftKey) { toggleBlock(b.id); render(); return; }
      if (!selBlocks.has(b.id)) selectOneBlock(b.id);
      const origin = clientToSvg(e);
      const start = new Map();
      selBlocks.forEach((id) => { const bb = byId(id); if (bb) start.set(id, { x: bb.x, y: bb.y }); });
      drag = { mode: 'move', origin, start, moved: false };
      render();
    });
    body.addEventListener('contextmenu', (e) => {
      e.preventDefault(); e.stopPropagation();
      if (!selBlocks.has(b.id)) selectOneBlock(b.id);
      render();
      hooks.onContextMenu && hooks.onContextMenu(e.clientX, e.clientY, true);
    });
    g.appendChild(body);

    def.ports.forEach((p) => {
      const pos = portPos(b, p.name);
      const lx = pos.x - b.x, ly = pos.y - b.y;
      const fill = p.dir === 'out' ? '#8fb7ff' : '#0e9f6e';
      // Bus-Ports als Quadrat, 1-Bit-Ports als Kreis
      const c = p.bus
        ? el('rect', { x: lx - PR, y: ly - PR, width: 2 * PR, height: 2 * PR, rx: 1, fill, stroke: '#11151c', 'stroke-width': 1.5, style: 'cursor:crosshair' })
        : el('circle', { cx: lx, cy: ly, r: PR, fill, stroke: '#11151c', 'stroke-width': 1.5, style: 'cursor:crosshair' });
      c.addEventListener('mousedown', (e) => { e.stopPropagation(); if (e.button === 0) onPortDown(b, p, e); });
      c.addEventListener('mouseup', (e) => { e.stopPropagation(); onPortUp(b, p); });
      g.appendChild(c);
      const t = el('text', {
        x: p.dir === 'in' ? lx + 9 : lx - 9, y: ly + 4,
        fill: '#aeb7c6', 'font-size': 10, 'text-anchor': p.dir === 'in' ? 'start' : 'end',
      });
      t.textContent = p.name;
      g.appendChild(t);
    });

    svg.appendChild(g);
  }

  function subtitle(b, def) {
    if (b.type === 'led' || b.type === 'button' || b.type === 'ledbank') return `${def.label} ${b.signal || ''}`.trim();
    if (['counter', 'busreg', 'busadd', 'bussub', 'busand', 'busor', 'busxor', 'busmux2', 'buscmpeq', 'busshift'].includes(b.type)) return `${def.label} [${b.bits || 6}]`;
    if (b.type === 'busconst') return `${def.label} ${b.value != null ? b.value : 0}`;
    if (b.type === 'lut') return `${def.label} ${b.inbits || 3}→${b.outbits || 6}`;
    return def.label;
  }

  // ---------- Wire-Zeichnen ----------
  function onPortDown(b, p, e) {
    if (p.dir !== 'out') return;
    const pos = portPos(b, p.name);
    drag = { mode: 'wire', from: { block: b.id, port: p.name }, start: pos, cur: pos };
    render();
  }
  function onPortUp(b, p) {
    if (!drag || drag.mode !== 'wire') return;
    if (p.dir === 'in' && drag.from.block !== b.id) {
      snapshot();
      state.wires = state.wires.filter((w) => !(w.to.block === b.id && w.to.port === p.name));
      state.wires.push({ id: 'w' + counter++, from: drag.from, to: { block: b.id, port: p.name } });
      emitChange();
    }
    drag = null;
    render();
  }

  // ---------- globale Maus-Events ----------
  svg.addEventListener('mousedown', (e) => {
    if (e.button !== 0) return;              // Mittel-/Rechtsklick nicht fürs Box-Select
    const p = clientToSvg(e);
    drag = { mode: 'box', x0: p.x, y0: p.y, x1: p.x, y1: p.y, add: e.shiftKey };
    if (!e.shiftKey) { selBlocks = new Set(); selWire = null; emitSelect(); }
    render();
  });
  svg.addEventListener('contextmenu', (e) => {
    e.preventDefault();
    hooks.onContextMenu && hooks.onContextMenu(e.clientX, e.clientY, false);
  });
  window.addEventListener('mousemove', (e) => {
    if (!drag) return;
    const p = clientToSvg(e);
    if (drag.mode === 'move') {
      if (!drag.moved) { snapshot(); drag.moved = true; }
      const dx = p.x - drag.origin.x, dy = p.y - drag.origin.y;
      drag.start.forEach((pos, id) => { const b = byId(id); if (b) { b.x = Math.round((pos.x + dx) / 10) * 10; b.y = Math.round((pos.y + dy) / 10) * 10; } });
      render();
    } else if (drag.mode === 'wire') {
      drag.cur = p; render();
    } else if (drag.mode === 'box') {
      drag.x1 = p.x; drag.y1 = p.y; render();
    }
  });
  window.addEventListener('mouseup', () => {
    if (!drag) return;
    if (drag.mode === 'move') { drag = null; emitChange(); }
    else if (drag.mode === 'wire') { drag = null; render(); }
    else if (drag.mode === 'box') {
      const x = Math.min(drag.x0, drag.x1), y = Math.min(drag.y0, drag.y1);
      const w = Math.abs(drag.x1 - drag.x0), h = Math.abs(drag.y1 - drag.y0);
      if (w > 3 || h > 3) {
        if (!drag.add) selBlocks = new Set();
        state.blocks.forEach((b) => {
          const bh = blockHeight(b);
          if (b.x < x + w && b.x + BW > x && b.y < y + h && b.y + bh > y) selBlocks.add(b.id);
        });
        emitSelect();
      }
      drag = null; render();
    }
  });
  window.addEventListener('keydown', (e) => {
    const inField = document.activeElement && /INPUT|SELECT|TEXTAREA/.test(document.activeElement.tagName);
    if (inField) return;
    const ctrl = e.ctrlKey || e.metaKey;
    const key = e.key.toLowerCase();
    const hasSel = selBlocks.size || selWire;
    if (ctrl && key === 'a') { e.preventDefault(); selWire = null; selBlocks = new Set(state.blocks.map((b) => b.id)); emitSelect(); render(); }
    else if (ctrl && key === 'z' && !e.shiftKey) { e.preventDefault(); undo(); }
    else if (ctrl && (key === 'y' || (key === 'z' && e.shiftKey))) { e.preventDefault(); redo(); }
    else if (ctrl && key === 'c') { e.preventDefault(); copySelection(); }
    else if (ctrl && key === 'v') { e.preventDefault(); pasteClipboard(); }
    else if (ctrl && key === 'd') { e.preventDefault(); duplicateSelection(); }
    else if ((e.key === 'Delete' || e.key === 'Backspace') && hasSel) { e.preventDefault(); deleteSelection(); }
    else if (e.key === 'Escape') { clearSelection(); render(); }
    else if (key.startsWith('arrow') && selBlocks.size) {
      e.preventDefault();
      const s = e.shiftKey ? 1 : 10;
      if (key === 'arrowup') nudge(0, -s);
      else if (key === 'arrowdown') nudge(0, s);
      else if (key === 'arrowleft') nudge(-s, 0);
      else if (key === 'arrowright') nudge(s, 0);
    }
  });

  render();
  return {
    getState, setState, addBlock, deleteSelection, updateSelectedProp, getSelected,
    selectBlock: (id) => { selectOneBlock(id); render(); },
    setZoom, getZoom: () => zoom, zoomBy: (f) => setZoom(zoom * f),
    getSelectionCount: () => selBlocks.size + (selWire ? 1 : 0),
    undo, redo, copy: copySelection, paste: pasteClipboard,
    duplicate: duplicateSelection, bringToFront,
  };
}

window.createEditor = createEditor;
