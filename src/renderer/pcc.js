'use strict';
// In eine IIFE gekapselt (wie pic8.js/pic16.js): gemeinsamer Script-Scope.
(function () {
/*
 * PCC – kleiner C-Subset-Compiler für die PIC8/PIC16-Akku-Architektur.
 * Erzeugt Assembler, den Pic8.assemble bzw. Pic16.assemble übersetzt.
 *
 * Unterstützt (bewusst klein gehalten – 16 Datenzellen, Akku W, 8-tiefer Stack):
 *   - Typen int/char/unsigned (alle 1 Zelle), void – ALLE Variablen sind global.
 *   - Funktionen ohne Parameter; Rückgabe per `return expr;` (Wert in W).
 *     Aufruf nur als ganze Anweisung `f();` oder als komplette rechte Seite `x = f();`.
 *   - Zuweisung  =, +=, -=, &=, |=, ^=  ·  v++  v--
 *   - Ausdrücke: + - (ganzzahlig), & | ^ (rechts Konstante), << (um Konstante),
 *     unär - ~ ! , Klammern, Konstanten (dez/hex/'c'), Variablen, GPIO_IN, TMR.
 *   - Kontrollfluss: if/else, while, for, break, continue, return, { }, ;
 *   - Register: GPIO_OUT (nur schreiben; |=/&= mit Einzelbit -> BSF/BCF),
 *     GPIO_IN, TMR (nur lesen).
 *
 * GPIO_OUT ist NICHT lesbar (Hardware liefert dmem[0]) -> Lesen wird abgelehnt.
 */

const KEYWORDS = new Set(['int', 'char', 'unsigned', 'void', 'if', 'else', 'while',
  'for', 'return', 'break', 'continue']);
const TYPES = new Set(['int', 'char', 'unsigned', 'void']);
const REGS = { GPIO_OUT: 'GPIO_OUT', GPIO_IN: 'GPIO_IN', TMR: 'TMR' };

// ---------------------------------------------------------------- Lexer
function lex(src) {
  const toks = [];
  const s = String(src || '');
  let i = 0, line = 1;
  const push = (k, v) => toks.push({ k, v, line });
  while (i < s.length) {
    const c = s[i];
    if (c === '\n') { line++; i++; continue; }
    if (c === ' ' || c === '\t' || c === '\r') { i++; continue; }
    if (c === '/' && s[i + 1] === '/') { while (i < s.length && s[i] !== '\n') i++; continue; }
    if (c === '/' && s[i + 1] === '*') {
      i += 2;
      while (i < s.length && !(s[i] === '*' && s[i + 1] === '/')) { if (s[i] === '\n') line++; i++; }
      i += 2; continue;
    }
    if (c === "'") { // Zeichenliteral
      let v;
      if (s[i + 1] === '\\') {
        const e = s[i + 2];
        v = e === 'n' ? 10 : e === 't' ? 9 : e === '0' ? 0 : e === 'r' ? 13 : e.charCodeAt(0);
        i += 4;
      } else { v = s.charCodeAt(i + 1); i += 3; }
      push('num', v & 0xffff); continue;
    }
    if (/[0-9]/.test(c)) {
      let j = i;
      if (c === '0' && (s[i + 1] === 'x' || s[i + 1] === 'X')) { j = i + 2; while (/[0-9a-fA-F]/.test(s[j])) j++; push('num', parseInt(s.slice(i, j), 16) & 0xffff); }
      else { while (/[0-9]/.test(s[j])) j++; push('num', parseInt(s.slice(i, j), 10) & 0xffff); }
      i = j; continue;
    }
    if (/[A-Za-z_]/.test(c)) {
      let j = i; while (/[A-Za-z0-9_]/.test(s[j])) j++;
      const w = s.slice(i, j); i = j;
      push(KEYWORDS.has(w) ? w : 'id', w); continue;
    }
    // mehrstellige Operatoren
    const two = s.substr(i, 2);
    if (['==', '!=', '<=', '>=', '<<', '>>', '&&', '||', '++', '--', '+=', '-=', '&=', '|=', '^='].includes(two)) {
      push('op', two); i += 2; continue;
    }
    if ('+-*/%&|^~!<>=(){};,'.includes(c)) { push('op', c); i++; continue; }
    throw err(line, `unerwartetes Zeichen „${c}“`);
  }
  push('eof', null);
  return toks;
}

function err(line, msg) { const e = new Error(`Zeile ${line}: ${msg}`); e.compile = true; return e; }

// ---------------------------------------------------------------- Parser -> AST
function parse(toks) {
  let p = 0;
  const peek = () => toks[p];
  const next = () => toks[p++];
  const at = (k, v) => toks[p].k === k && (v === undefined || toks[p].v === v);
  const eat = (k, v) => { if (!at(k, v)) throw err(toks[p].line, `„${v || k}“ erwartet, „${toks[p].v != null ? toks[p].v : toks[p].k}“ gefunden`); return next(); };

  const funcs = [];
  const globals = [];   // {name, init?}  (Reihenfolge = Zellenzuordnung)

  function parseProgram() {
    while (!at('eof')) {
      if (!TYPES.has(peek().k)) throw err(peek().line, 'Typ (int/char/unsigned/void) erwartet');
      next(); // Typ
      const name = eat('id').v;
      if (at('op', '(')) {
        next(); eat('op', ')');
        const body = parseBlock();
        funcs.push({ name, body });
      } else {
        // globale Variable(n), evtl. mit Initialisierung, Kommaliste
        parseGlobalDecl(name);
      }
    }
    return { funcs, globals };
  }

  function parseGlobalDecl(firstName) {
    let name = firstName;
    for (;;) {
      let init = null;
      if (at('op', '=')) { next(); init = parseExpr(); }
      globals.push({ name, init, line: toks[p - 1].line });
      if (at('op', ',')) { next(); name = eat('id').v; continue; }
      break;
    }
    eat('op', ';');
  }

  function parseBlock() {
    eat('op', '{');
    const stmts = [];
    while (!at('op', '}')) stmts.push(parseStmt());
    next(); // }
    return { t: 'block', stmts };
  }

  function parseStmt() {
    const tk = peek();
    if (at('op', '{')) return parseBlock();
    if (at('op', ';')) { next(); return { t: 'empty' }; }
    if (TYPES.has(tk.k)) {           // lokale Deklaration -> globale Zelle + evtl. Init
      next();
      const decls = [];
      for (;;) {
        const name = eat('id').v;
        let init = null;
        if (at('op', '=')) { next(); init = parseExpr(); }
        decls.push({ name, init, line: name && tk.line });
        globals.push({ name, init: null, line: tk.line });   // Zelle anlegen
        if (at('op', ',')) { next(); continue; }
        break;
      }
      eat('op', ';');
      // Initialisierungen als Zuweisungen ausführen (an Ort und Stelle)
      const inits = decls.filter((d) => d.init != null)
        .map((d) => ({ t: 'assign', target: { kind: 'var', name: d.name }, op: '=', expr: d.init }));
      return inits.length === 1 ? inits[0] : { t: 'block', stmts: inits };
    }
    if (at('if')) {
      next(); eat('op', '('); const cond = parseExpr(); eat('op', ')');
      const then = parseStmt();
      let els = null;
      if (at('else')) { next(); els = parseStmt(); }
      return { t: 'if', cond, then, els };
    }
    if (at('while')) {
      next(); eat('op', '('); const cond = parseExpr(); eat('op', ')');
      return { t: 'while', cond, body: parseStmt() };
    }
    if (at('for')) {
      next(); eat('op', '(');
      const init = at('op', ';') ? null : parseSimpleStmt();
      eat('op', ';');
      const cond = at('op', ';') ? null : parseExpr();
      eat('op', ';');
      const post = at('op', ')') ? null : parseSimpleStmt();
      eat('op', ')');
      return { t: 'for', init, cond, post, body: parseStmt() };
    }
    if (at('return')) {
      next();
      const e = at('op', ';') ? null : parseExpr();
      eat('op', ';'); return { t: 'return', expr: e };
    }
    if (at('break')) { next(); eat('op', ';'); return { t: 'break' }; }
    if (at('continue')) { next(); eat('op', ';'); return { t: 'continue' }; }
    const st = parseSimpleStmt(); eat('op', ';'); return st;
  }

  // Zuweisung / Inkrement / Aufruf (ohne abschließendes ;)
  function parseSimpleStmt() {
    const tk = peek();
    if (tk.k !== 'id') throw err(tk.line, 'Anweisung erwartet');
    const name = next().v;
    // Aufruf als Anweisung?
    if (at('op', '(')) { next(); eat('op', ')'); return { t: 'call', name, discard: true, line: tk.line }; }
    // Inkrement/Dekrement
    if (at('op', '++') || at('op', '--')) { const op = next().v; return { t: 'incdec', name, op, line: tk.line }; }
    // Zuweisung
    const target = REGS[name] ? { kind: 'reg', name } : { kind: 'var', name };
    if (at('op', '=') || ['+=', '-=', '&=', '|=', '^='].some((o) => at('op', o))) {
      const op = next().v;
      // rechte Seite evtl. reiner Funktionsaufruf
      if (op === '=' && peek().k === 'id' && toks[p + 1] && toks[p + 1].k === 'op' && toks[p + 1].v === '(') {
        const fn = next().v; next(); eat('op', ')');
        return { t: 'assign', target, op: '=', call: fn, line: tk.line };
      }
      const expr = parseExpr();
      return { t: 'assign', target, op, expr, line: tk.line };
    }
    throw err(tk.line, `Zuweisung oder Aufruf erwartet nach „${name}“`);
  }

  // ---- Ausdrücke (Vorrang-Kletterer) ----
  const PREC = {
    '||': 1, '&&': 2, '|': 3, '^': 4, '&': 5, '==': 6, '!=': 6,
    '<': 7, '>': 7, '<=': 7, '>=': 7, '<<': 8, '>>': 8, '+': 9, '-': 9,
  };
  function parseExpr() { return parseBin(0); }
  function parseBin(minp) {
    let left = parseUnary();
    for (;;) {
      const t = peek();
      if (t.k !== 'op' || PREC[t.v] == null || PREC[t.v] < minp) break;
      const op = next().v;
      const right = parseBin(PREC[op] + 1);
      left = { t: 'bin', op, l: left, r: right, line: t.line };
    }
    return left;
  }
  function parseUnary() {
    const t = peek();
    if (at('op', '-') || at('op', '~') || at('op', '!')) { const op = next().v; return { t: 'unary', op, e: parseUnary(), line: t.line }; }
    return parsePrimary();
  }
  function parsePrimary() {
    const t = peek();
    if (at('op', '(')) { next(); const e = parseExpr(); eat('op', ')'); return e; }
    if (t.k === 'num') { next(); return { t: 'num', v: t.v, line: t.line }; }
    if (t.k === 'id') {
      next();
      if (at('op', '(')) throw err(t.line, 'Funktionsaufruf nur als ganze Anweisung „f();“ oder rechte Seite „x = f();“ erlaubt');
      if (t.v === 'GPIO_OUT') throw err(t.line, 'GPIO_OUT ist nicht lesbar (nur schreiben)');
      if (REGS[t.v]) return { t: 'reg', name: t.v, line: t.line };
      return { t: 'var', name: t.v, line: t.line };
    }
    throw err(t.line, `Ausdruck erwartet, „${t.v != null ? t.v : t.k}“ gefunden`);
  }

  return parseProgram();
}

// ---------------------------------------------------------------- Codegen
function codegen(ast, bits) {
  const MAXLIT = bits === 16 ? 0xffff : 0xff;
  const MASK = MAXLIT;
  const asm = [];
  const emit = (s) => asm.push('        ' + s);
  const emitL = (l) => asm.push(l + ':');
  let lc = 0;
  const newLabel = () => '__L' + (lc++);

  // Zellenzuordnung: Globale ab 0 aufwärts, Temporäre ab 15 abwärts.
  const cell = {};
  let nextCell = 0;
  for (const g of ast.globals) {
    if (cell[g.name] != null) throw err(g.line || 0, `Variable „${g.name}“ mehrfach deklariert`);
    if (nextCell > 15) throw err(g.line || 0, 'zu viele Variablen (max. 16 Zellen)');
    cell[g.name] = nextCell++;
  }
  const numGlobals = nextCell;
  let tmpTop = 15, lowestTmp = 16;
  const allocTmp = () => { const c = tmpTop--; if (c < lowestTmp) lowestTmp = c; if (c < 0) throw err(0, 'Ausdruck zu komplex'); return c; };
  const freeTmp = () => { tmpTop++; };

  const funcByName = {};
  for (const f of ast.funcs) {
    if (funcByName[f.name]) throw err(0, `Funktion „${f.name}“ mehrfach definiert`);
    funcByName[f.name] = f;
  }
  if (!funcByName.main) throw err(0, 'Funktion „main“ fehlt');

  const varCell = (name) => {
    if (cell[name] == null) throw err(0, `unbekannte Variable „${name}“`);
    return cell[name];
  };
  const checkLit = (v, line) => { if (v < 0) v &= MASK; if (v > MAXLIT) throw err(line || 0, `Konstante ${v} > ${MAXLIT} (${bits}-Bit)`); return v & MASK; };

  // Ausdruck -> Ergebnis in W
  function evalExpr(n) {
    switch (n.t) {
      case 'num': emit('MOVLW ' + checkLit(n.v, n.line)); return;
      case 'var': emit('MOVF ' + varCell(n.name)); return;
      case 'reg':
        if (n.name === 'GPIO_OUT') throw err(n.line, 'GPIO_OUT ist nicht lesbar');
        emit('MOVF ' + n.name); return;
      case 'unary': return evalUnary(n);
      case 'bin': return evalBin(n);
      default: throw err(n.line || 0, 'ungültiger Ausdruck (Funktionsaufruf nur als ganze rechte Seite)');
    }
  }

  function evalUnary(n) {
    if (n.op === '-') { evalExpr(n.e); emit('SUBLW 0'); return; }      // W = 0 - W
    if (n.op === '~') { evalExpr(n.e); emit('XORLW ' + MASK); return; }
    throw err(n.line, 'unäres „!“ nur in Bedingungen erlaubt');
  }

  function isConst(n) { return n.t === 'num'; }

  function evalBin(n) {
    const { op, l, r } = n;
    if (op === '+') {
      evalExpr(l); const t = allocTmp(); emit('MOVWF ' + t); evalExpr(r); emit('ADDWF ' + t); freeTmp(); return;
    }
    if (op === '-') {
      evalExpr(l); const t = allocTmp(); emit('MOVWF ' + t); evalExpr(r); emit('SUBWF ' + t); freeTmp(); return; // W = l - r
    }
    if (op === '&' || op === '|' || op === '^') {
      const lit = { '&': 'ANDLW', '|': 'IORLW', '^': 'XORLW' }[op];
      if (isConst(r)) { evalExpr(l); emit(lit + ' ' + checkLit(r.v, n.line)); return; }
      if (isConst(l)) { evalExpr(r); emit(lit + ' ' + checkLit(l.v, n.line)); return; }
      throw err(n.line, `„${op}“ nur mit einer Konstanten erlaubt`);
    }
    if (op === '<<') {
      if (!isConst(r)) throw err(n.line, '„<<“ nur um eine Konstante erlaubt');
      evalExpr(l);
      for (let k = 0; k < (r.v & 0x1f); k++) { const t = allocTmp(); emit('MOVWF ' + t); emit('ADDWF ' + t); freeTmp(); }
      return;
    }
    if (op === '>>') throw err(n.line, '„>>“ wird nicht unterstützt');
    if (['==', '!=', '<', '>', '<=', '>='].includes(op)) throw err(n.line, 'Vergleiche sind nur in Bedingungen (if/while/for) erlaubt');
    throw err(n.line, `Operator „${op}“ wird nicht unterstützt`);
  }

  // Bedingung: Sprung nach `label`, wenn Bedingung == whenTrue.
  function condBranch(n, label, whenTrue) {
    if (n.t === 'unary' && n.op === '!') return condBranch(n.e, label, !whenTrue);
    if (n.t === 'bin' && (n.op === '&&' || n.op === '||')) return condLogic(n, label, whenTrue);
    if (n.t === 'bin' && ['==', '!=', '<', '>', '<=', '>='].includes(n.op)) return condCmp(n, label, whenTrue);
    // sonst: Ausdruck != 0 testen
    evalExpr(n);
    emit('IORLW 0');                       // Z aus W setzen, W unverändert
    emit((whenTrue ? 'BNZ ' : 'BZ ') + label);
  }

  function condLogic(n, label, whenTrue) {
    if (n.op === '&&') {
      if (!whenTrue) { condBranch(n.l, label, false); condBranch(n.r, label, false); return; }
      const skip = newLabel();
      condBranch(n.l, skip, false); condBranch(n.r, label, true); emitL(skip); return;
    }
    // '||'
    if (whenTrue) { condBranch(n.l, label, true); condBranch(n.r, label, true); return; }
    const skip = newLabel();
    condBranch(n.l, skip, true); condBranch(n.r, label, false); emitL(skip);
  }

  function condCmp(n, label, whenTrue) {
    const { op, l, r } = n;
    // Subtraktion l-r (==,!=,<,>=) bzw. r-l (>,<=); danach Flags auswerten.
    const sub = (a, b) => { evalExpr(a); const t = allocTmp(); emit('MOVWF ' + t); evalExpr(b); emit('SUBWF ' + t); freeTmp(); };
    // Branch-Mnemonik je nach whenTrue
    const B = { Z: whenTrue ? 'BZ' : 'BNZ', NZ: whenTrue ? 'BNZ' : 'BZ', C: whenTrue ? 'BC' : 'BNC', NC: whenTrue ? 'BNC' : 'BC' };
    switch (op) {
      case '==': sub(l, r); emit(B.Z + ' ' + label); return;
      case '!=': sub(l, r); emit(B.NZ + ' ' + label); return;
      case '<':  sub(l, r); emit(B.NC + ' ' + label); return;   // l<r  <=> C==0
      case '>=': sub(l, r); emit(B.C + ' ' + label); return;    // l>=r <=> C==1
      case '>':  sub(r, l); emit(B.NC + ' ' + label); return;   // l>r  <=> r<l  <=> (r-l) C==0
      case '<=': sub(r, l); emit(B.C + ' ' + label); return;    // l<=r <=> r>=l <=> (r-l) C==1
    }
  }

  // ---- Anweisungen ----
  const loopStack = [];   // {brk, cont}

  function genStmt(s, isMain) {
    switch (s.t) {
      case 'block': for (const st of s.stmts) genStmt(st, isMain); return;
      case 'empty': return;
      case 'assign': return genAssign(s);
      case 'incdec': {
        const c = varCell(s.name);
        emit((s.op === '++' ? 'INCF ' : 'DECF ') + c);
        return;
      }
      case 'call': emit('CALL ' + callTarget(s.name)); return;
      case 'return':
        if (s.expr) evalExpr(s.expr);
        emit(isMain ? 'HALT' : 'RET');
        return;
      case 'if': {
        const lElse = newLabel();
        condBranch(s.cond, lElse, false);
        genStmt(s.then, isMain);
        if (s.els) {
          const lEnd = newLabel();
          emit('GOTO ' + lEnd);
          emitL(lElse);
          genStmt(s.els, isMain);
          emitL(lEnd);
        } else {
          emitL(lElse);
        }
        return;
      }
      case 'while': {
        const lTop = newLabel(), lEnd = newLabel();
        emitL(lTop);
        condBranch(s.cond, lEnd, false);
        loopStack.push({ brk: lEnd, cont: lTop });
        genStmt(s.body, isMain);
        loopStack.pop();
        emit('GOTO ' + lTop);
        emitL(lEnd);
        return;
      }
      case 'for': {
        if (s.init) genStmt(s.init, isMain);
        const lTop = newLabel(), lEnd = newLabel(), lPost = newLabel();
        emitL(lTop);
        if (s.cond) condBranch(s.cond, lEnd, false);
        loopStack.push({ brk: lEnd, cont: lPost });
        genStmt(s.body, isMain);
        loopStack.pop();
        emitL(lPost);
        if (s.post) genStmt(s.post, isMain);
        emit('GOTO ' + lTop);
        emitL(lEnd);
        return;
      }
      case 'break': {
        if (!loopStack.length) throw err(0, '„break“ außerhalb einer Schleife');
        emit('GOTO ' + loopStack[loopStack.length - 1].brk); return;
      }
      case 'continue': {
        if (!loopStack.length) throw err(0, '„continue“ außerhalb einer Schleife');
        emit('GOTO ' + loopStack[loopStack.length - 1].cont); return;
      }
      default: throw err(0, 'unbekannte Anweisung');
    }
  }

  function callTarget(name) {
    if (!funcByName[name]) throw err(0, `unbekannte Funktion „${name}“`);
    return name;
  }

  function genAssign(s) {
    // Funktionsaufruf als rechte Seite: x = f();
    if (s.call) {
      emit('CALL ' + callTarget(s.call));   // Ergebnis in W
      return storeW(s.target, s.line);
    }
    // Register GPIO_OUT: |=/&= mit Einzelbit -> BSF/BCF (GPIO_OUT ist nicht lesbar)
    if (s.target.kind === 'reg' && s.target.name === 'GPIO_OUT' && (s.op === '|=' || s.op === '&=')) {
      const bit = singleBit(s);
      if (bit < 0) throw err(s.line, 'GPIO_OUT |=/&= nur mit Einzelbit-Maske (GPIO_OUT ist nicht lesbar)');
      emit((s.op === '|=' ? 'BSF GPIO_OUT, ' : 'BCF GPIO_OUT, ') + bit);
      return;
    }
    // Zusammengesetzte Zuweisung v op= e  ->  v = v op e
    let expr = s.expr;
    if (s.op !== '=') {
      if (s.target.kind !== 'var') throw err(s.line, 'zusammengesetzte Zuweisung nur für Variablen');
      const binop = { '+=': '+', '-=': '-', '&=': '&', '|=': '|', '^=': '^' }[s.op];
      expr = { t: 'bin', op: binop, l: { t: 'var', name: s.target.name }, r: s.expr, line: s.line };
    }
    evalExpr(expr);
    return storeW(s.target, s.line);
  }

  function storeW(target, line) {
    if (target.kind === 'reg') {
      if (target.name !== 'GPIO_OUT') throw err(line, `„${target.name}“ ist nicht beschreibbar`);
      emit('MOVWF GPIO_OUT'); return;
    }
    emit('MOVWF ' + varCell(target.name));
  }

  // Konstanten-Faltung eines Ausdrucks -> Zahl oder null.
  function constFold(n) {
    if (!n) return null;
    if (n.t === 'num') return n.v & MASK;
    if (n.t === 'unary') {
      const e = constFold(n.e); if (e == null) return null;
      if (n.op === '~') return (~e) & MASK;
      if (n.op === '-') return (-e) & MASK;
      return null;
    }
    if (n.t === 'bin') {
      const a = constFold(n.l), b = constFold(n.r);
      if (a == null || b == null) return null;
      switch (n.op) {
        case '+': return (a + b) & MASK; case '-': return (a - b) & MASK;
        case '&': return (a & b) & MASK; case '|': return (a | b) & MASK;
        case '^': return (a ^ b) & MASK; case '<<': return (a << (b & 0x1f)) & MASK;
        default: return null;
      }
    }
    return null;
  }
  // |= / &= mit Einzelbit? Liefert Bitnummer oder -1.
  // |= v: gesetzte Bits = v;  &= v: gelöschte Bits = ~v.  Genau ein Bit -> BSF/BCF.
  function singleBit(s) {
    const v = constFold(s.expr);
    if (v == null) return -1;
    let m = (s.op === '&=') ? ((~v) & MASK) : (v & MASK);
    if (m !== 0 && (m & (m - 1)) === 0) { let b = 0; while (m > 1) { m >>>= 1; b++; } return b; }
    return -1;
  }

  // ---- Programm zusammenbauen ----
  emit('GOTO main');
  // Initialisierung globaler Variablen (Top-Level mit Initialwert) am Anfang von main.
  const topInits = ast.globals.filter((g) => g.init != null)
    .map((g) => ({ t: 'assign', target: { kind: 'var', name: g.name }, op: '=', expr: g.init }));

  for (const f of ast.funcs) {
    asm.push('');
    asm.push('; ---- ' + f.name + '() ----');
    emitL(f.name);
    const isMain = f.name === 'main';
    if (isMain) for (const st of topInits) genStmt(st, true);
    genStmt(f.body, isMain);
    emit(isMain ? 'HALT' : 'RET');   // Fallthrough-Absicherung
  }

  // Zellenkonflikt Globale/Temporäre?
  if (numGlobals > lowestTmp) {
    throw err(0, `zu viele Variablen/Ausdruck zu komplex: ${numGlobals} Zellen belegt, Temporäre bis Zelle ${lowestTmp} nötig (max. 16)`);
  }

  return asm.join('\n') + '\n';
}

function compile(src, opts) {
  const bits = (opts && opts.bits) === 16 ? 16 : 8;
  try {
    const toks = lex(src);
    const ast = parse(toks);
    const asm = codegen(ast, bits);
    return { ok: true, asm };
  } catch (e) {
    if (e.compile) return { ok: false, error: e.message };
    return { ok: false, error: 'interner Fehler: ' + e.message };
  }
}

// ---------------------------------------------------------------- Beispiele
const EXAMPLES = [
  {
    id: 'blink', name: 'LED-Zähler (while + Verzögerung)',
    code: `// Zählt hoch und zeigt den Wert auf den LEDs (untere 6 Bit).
int i;
void delay() {
  int d;
  for (d = 0; d < 200; d++) { }
}
void main() {
  i = 0;
  while (1) {
    GPIO_OUT = i;
    i = i + 1;
    delay();
  }
}
`,
  },
  {
    id: 'button', name: 'Taster schaltet LEDs',
    code: `// Taster 1 (GPIO_IN Bit 0) schaltet alle LEDs.
void main() {
  while (1) {
    if (GPIO_IN & 1) {
      GPIO_OUT = 0x3f;
    } else {
      GPIO_OUT = 0;
    }
  }
}
`,
  },
  {
    id: 'timer', name: 'Timer-Blinker',
    code: `// Blinkt die LEDs über das obere Timer-Bit.
void main() {
  while (1) {
    if (TMR & 128) {
      GPIO_OUT = 0x3f;
    } else {
      GPIO_OUT = 0;
    }
  }
}
`,
  },
  {
    id: 'bits', name: 'Einzelne LEDs (|= / &=)',
    code: `// Nur LED0 und LED2 einschalten (wird zu BSF übersetzt).
void main() {
  GPIO_OUT = 0;
  GPIO_OUT |= 1;
  GPIO_OUT |= 4;
  while (1) { }
}
`,
  },
  {
    id: 'knight', name: 'Lauflicht (Schieben per <<)',
    code: `// Ein Bit wandert über die LEDs.
int mask;
void delay() {
  int d;
  for (d = 0; d < 120; d++) { }
}
void main() {
  while (1) {
    mask = 1;
    while (mask < 32) {
      GPIO_OUT = mask;
      delay();
      mask = mask << 1;
    }
  }
}
`,
  },
];

window.Pcc = { compile, EXAMPLES, lex, parse };
})();
