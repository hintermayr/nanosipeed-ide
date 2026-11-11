'use strict';
/*
 * Wandelt den Schaltplan-Graphen in synthetisierbares Verilog + Gowin-Constraints
 * (.cst) für das Tang Nano 20K um.
 *
 * Modell: Jede Draht-Verbindung geht von EINEM Ausgang zu EINEM Eingang.
 * Ausgänge dürfen fächern (mehrere Drähte), jeder Eingang hat genau eine Quelle.
 */

function sanitize(s, fallback) {
  s = (s || '').trim().replace(/[^A-Za-z0-9_]/g, '_');
  if (!s || /^[0-9]/.test(s)) s = 's_' + (s || fallback || 'x');
  return s;
}

function generate(state) {
  const blocks = state.blocks || [];
  const wires = state.wires || [];
  const byId = {};
  blocks.forEach((b) => (byId[b.id] = b));
  const warnings = [];

  // eindeutige Top-Level-Portnamen
  const used = new Set();
  const topName = {};
  const uniq = (base) => {
    let n = base, i = 1;
    while (used.has(n)) n = base + '_' + i++;
    used.add(n);
    return n;
  };
  blocks.forEach((b) => {
    if (b.type === 'clk27') topName[b.id] = uniq(sanitize(b.signal, 'clk'));
    else if (b.type === 'button') topName[b.id] = uniq(sanitize(b.signal, 'btn'));
    else if (b.type === 'led') topName[b.id] = uniq(sanitize(b.signal, 'led'));
  });

  const outExpr = (b) => {
    switch (b.type) {
      case 'const0': return "1'b0";
      case 'const1': return "1'b1";
      case 'clk27': return topName[b.id];
      case 'button': return b.invert ? 'b_' + b.id : topName[b.id];
      case 'not':
      case 'and2':
      case 'or2':
      case 'xor2': return 'w_' + b.id;
      case 'dff':
      case 'blink': return 'q_' + b.id;
      default: return "1'b0";
    }
  };

  const srcOf = (blockId, port) => {
    const w = wires.find((x) => x.to.block === blockId && x.to.port === port);
    if (!w) return null;
    const sb = byId[w.from.block];
    return sb ? outExpr(sb) : null;
  };
  const srcOrDefault = (blockId, port, label) => {
    const s = srcOf(blockId, port);
    if (s === null) {
      warnings.push(`Eingang „${port}“ von ${label} ist nicht verbunden (nutze 0).`);
      return "1'b0";
    }
    return s;
  };

  const inputs = [], outputs = [], decls = [], logic = [], tail = [];
  const clocks = [], buttons = [], leds = [];

  blocks.forEach((b) => {
    const label = (Blocks.getDef(b.type)?.label || b.type);
    switch (b.type) {
      case 'clk27':
        inputs.push(topName[b.id]);
        clocks.push(topName[b.id]);
        break;
      case 'button':
        inputs.push(topName[b.id]);
        buttons.push(topName[b.id]);
        if (b.invert) {
          decls.push(`wire b_${b.id};`);
          logic.push(`assign b_${b.id} = ~${topName[b.id]};`);
        }
        break;
      case 'led': {
        outputs.push(topName[b.id]);
        leds.push(topName[b.id]);
        const src = srcOrDefault(b.id, 'd', label);
        tail.push(`assign ${topName[b.id]} = ${b.invert ? '~(' + src + ')' : src};`);
        break;
      }
      case 'not':
        decls.push(`wire w_${b.id};`);
        logic.push(`assign w_${b.id} = ~(${srcOrDefault(b.id, 'a', label)});`);
        break;
      case 'and2':
        decls.push(`wire w_${b.id};`);
        logic.push(`assign w_${b.id} = (${srcOrDefault(b.id, 'a', label)}) & (${srcOrDefault(b.id, 'b', label)});`);
        break;
      case 'or2':
        decls.push(`wire w_${b.id};`);
        logic.push(`assign w_${b.id} = (${srcOrDefault(b.id, 'a', label)}) | (${srcOrDefault(b.id, 'b', label)});`);
        break;
      case 'xor2':
        decls.push(`wire w_${b.id};`);
        logic.push(`assign w_${b.id} = (${srcOrDefault(b.id, 'a', label)}) ^ (${srcOrDefault(b.id, 'b', label)});`);
        break;
      case 'dff': {
        const clk = srcOrDefault(b.id, 'clk', label);
        const d = srcOrDefault(b.id, 'd', label);
        decls.push(`reg q_${b.id};`);
        logic.push(`always @(posedge ${clk}) q_${b.id} <= ${d};`);
        break;
      }
      case 'blink': {
        const clk = srcOrDefault(b.id, 'clk', label);
        const bits = Math.max(2, parseInt(b.bits || 23, 10));
        decls.push(`reg [${bits - 1}:0] cnt_${b.id} = 0;`);
        decls.push(`wire q_${b.id} = cnt_${b.id}[${bits - 1}];`);
        logic.push(`always @(posedge ${clk}) cnt_${b.id} <= cnt_${b.id} + 1'b1;`);
        break;
      }
      default:
        break;
    }
  });

  // ---- Verilog zusammensetzen ----
  const ports = inputs
    .map((n) => `input  ${n}`)
    .concat(outputs.map((n) => `output ${n}`));
  const header =
    ports.length > 0
      ? `module top (\n  ${ports.join(',\n  ')}\n);`
      : 'module top ();';

  const L = [];
  L.push('// Automatisch erzeugt von NanoSipeed IDE');
  L.push('// Ziel: Sipeed Tang Nano 20K  (GW2AR-18C)');
  L.push('`default_nettype none');
  L.push('');
  L.push(header);
  if (decls.length) { L.push(''); decls.forEach((d) => L.push('  ' + d)); }
  if (logic.length) { L.push(''); logic.forEach((d) => L.push('  ' + d)); }
  if (tail.length) { L.push(''); tail.forEach((d) => L.push('  ' + d)); }
  L.push('');
  L.push('endmodule');
  const verilog = L.join('\n') + '\n';

  // ---- Constraints (.cst) ----
  const C = [];
  C.push('// Constraints Tang Nano 20K – erzeugt von NanoSipeed IDE');
  blocks.forEach((b) => {
    if (b.type === 'clk27' || b.type === 'button' || b.type === 'led') {
      const name = topName[b.id];
      C.push(`IO_LOC  "${name}" ${b.pin};`);
      C.push(
        `IO_PORT "${name}" IO_TYPE=${Blocks.BOARD.ioType}${b.type === 'led' ? ' DRIVE=8' : ''};`
      );
    }
  });
  const cst = C.join('\n') + '\n';

  return { verilog, cst, warnings, ports: { clocks, buttons, leds, inputs, outputs } };
}

/**
 * Erzeugt eine Testbench für Icarus Verilog. Treibt alle Takte, gibt einen
 * Tastendruck-Impuls auf den ersten Taster und schreibt alle Signale (auch
 * interne Register) nach sim.vcd.
 */
function generateTestbench(state, cycles) {
  const { ports } = generate(state);
  const { clocks, buttons, leds } = ports;
  cycles = Math.max(1, parseInt(cycles || 200, 10));

  const L = [];
  L.push('`timescale 1ns/1ps');
  L.push('module tb;');
  clocks.forEach((c) => L.push(`  reg ${c} = 0;`));
  buttons.forEach((b) => L.push(`  reg ${b} = 1;      // Taster losgelassen (aktiv LOW)`));
  leds.forEach((l) => L.push(`  wire ${l};`));

  const conns = []
    .concat(clocks.map((c) => `.${c}(${c})`))
    .concat(buttons.map((b) => `.${b}(${b})`))
    .concat(leds.map((l) => `.${l}(${l})`));
  L.push('');
  L.push(`  top dut (${conns.join(', ')});`);
  L.push('');
  // 27 MHz -> Periode ~37ns -> Halbperiode ~18.5ns
  clocks.forEach((c) => L.push(`  always #18.5 ${c} = ~${c};`));
  L.push('');
  L.push('  initial begin');
  L.push('    $dumpfile("sim.vcd");');
  L.push('    $dumpvars(0, tb);');
  if (buttons.length) {
    L.push(`    #500  ${buttons[0]} = 0;   // Tastendruck`);
    L.push(`    #800  ${buttons[0]} = 1;   // loslassen`);
  }
  if (clocks.length) {
    L.push(`    repeat (${cycles}) @(posedge ${clocks[0]});`);
  } else {
    L.push(`    #${cycles * 40};`);
  }
  L.push('    $finish;');
  L.push('  end');
  L.push('endmodule');
  return L.join('\n') + '\n';
}

window.Codegen = { generate, generateTestbench };
