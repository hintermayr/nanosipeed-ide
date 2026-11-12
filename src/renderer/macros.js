'use strict';
/*
 * Eigene Makros: Der Nutzer gibt ein Verilog-Modul an, dessen Ports automatisch
 * erkannt werden. Das Makro erscheint als Baustein in der Palette und wird beim
 * Codegen als Modul-Instanz eingebunden. Persistiert in localStorage.
 *
 * Hinweis: Die Schaltplan-Netze sind 1-Bit; Makro-Ports sollten 1-Bit sein.
 */

const STORE_KEY = 'nanosipeed_macros';
const CATEGORY = 'Eigene Makros';
let list = []; // [{name, verilog, ports:[{name,dir}]}]

function sanitize(s) {
  return (s || '').trim().replace(/[^A-Za-z0-9_]/g, '_').replace(/^(\d)/, '_$1');
}

/** Modulname + Ein-/Ausgänge aus Verilog extrahieren (ANSI- und Deklarations-Stil). */
function parseModule(src) {
  const clean = String(src || '')
    .replace(/\/\/[^\n]*/g, ' ')
    .replace(/\/\*[\s\S]*?\*\//g, ' ');
  const nameMatch = clean.match(/\bmodule\s+(\w+)/);
  const name = nameMatch ? nameMatch[1] : null;

  // Bit-Ranges entfernen – das Schaltplan-Modell ist 1-Bit.
  const s = clean.replace(/\[[^\]]*\]/g, ' ');

  // Positionen aller Richtungs-Schlüsselwörter sammeln.
  const dirRe = /\b(input|output)\b/g;
  const marks = [];
  let m;
  while ((m = dirRe.exec(s))) marks.push({ dir: m[1] === 'input' ? 'in' : 'out', kw: m.index, after: dirRe.lastIndex });

  const ports = [];
  const seen = new Set();
  const nextDelim = (from) => {
    const cand = [];
    const semi = s.indexOf(';', from); if (semi >= 0) cand.push(semi);
    const paren = s.indexOf(')', from); if (paren >= 0) cand.push(paren);
    return cand.length ? Math.min(...cand) : s.length;
  };
  marks.forEach((mk, i) => {
    // Abschnitt endet am nächsten Richtungs-Keyword, ';' oder ')'.
    let end = nextDelim(mk.after);
    if (i + 1 < marks.length) end = Math.min(end, marks[i + 1].kw);
    const seg = s.slice(mk.after, end).replace(/\b(wire|reg|logic|signed|unsigned)\b/g, ' ');
    seg.split(',').forEach((tok) => {
      const nm = tok.trim();
      if (/^[A-Za-z_]\w*$/.test(nm) && !seen.has(nm)) { seen.add(nm); ports.push({ name: nm, dir: mk.dir }); }
    });
  });
  return { name, ports };
}

function typeOf(name) { return 'u_' + sanitize(name); }

function registerDef(macro) {
  const type = typeOf(macro.name);
  Blocks.BLOCK_DEFS[type] = {
    label: macro.name,
    category: CATEGORY,
    color: '#9c3d6e',
    ports: macro.ports,
    props: [],
    make: () => ({}),
    isUser: true,
    moduleName: macro.name,
    verilog: macro.verilog,
  };
  if (!Blocks.CATEGORIES.includes(CATEGORY)) Blocks.CATEGORIES.push(CATEGORY);
  return type;
}

function persist() {
  try { localStorage.setItem(STORE_KEY, JSON.stringify(list)); } catch (_) { /* egal */ }
}

function loadAll() {
  try { list = JSON.parse(localStorage.getItem(STORE_KEY) || '[]') || []; }
  catch (_) { list = []; }
  list.forEach(registerDef);
  return list.slice();
}

/** Makro aus Verilog anlegen/aktualisieren. Gibt {ok, type|error} zurück. */
function add(verilog) {
  const { name, ports } = parseModule(verilog);
  if (!name) return { ok: false, error: 'Kein „module <name>“ gefunden.' };
  if (!ports.length) return { ok: false, error: 'Keine input/output-Ports erkannt.' };
  const macro = { name, verilog, ports };
  const idx = list.findIndex((x) => x.name === name);
  if (idx >= 0) list[idx] = macro; else list.push(macro);
  const type = registerDef(macro);
  persist();
  return { ok: true, type, name, ports };
}

function remove(name) {
  const type = typeOf(name);
  delete Blocks.BLOCK_DEFS[type];
  list = list.filter((x) => x.name !== name);
  persist();
  return type;
}

function getList() { return list.slice(); }

function template() {
  return `module mux4 (
    input  a,
    input  b,
    input  c,
    input  d,
    input  s0,
    input  s1,
    output y
);
    assign y = s1 ? (s0 ? d : c) : (s0 ? b : a);
endmodule
`;
}

window.Macros = { loadAll, add, remove, getList, parseModule, template, typeOf, CATEGORY };
