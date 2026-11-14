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
    else if (b.type === 'ledbank') topName[b.id] = uniq(sanitize(b.signal, 'leds'));
  });

  const outExpr = (b, port) => {
    const d = Blocks.getDef(b.type);
    if (d && d.isUser) return 'u_' + b.id + '_' + port;
    switch (b.type) {
      case 'const0': return "1'b0";
      case 'const1': return "1'b1";
      case 'clk27': return topName[b.id];
      case 'button': return b.invert ? 'b_' + b.id : topName[b.id];
      case 'not':
      case 'and2':
      case 'or2':
      case 'xor2':
      case 'nand2':
      case 'nor2':
      case 'xnor2':
      case 'and3':
      case 'or3':
      case 'mux2':
      case 'mux4':
      case 'cmpeq':
      case 'bitsel':
      case 'busand':
      case 'busor':
      case 'busxor':
      case 'busmux2':
      case 'buscmpeq':
      case 'busshift': return 'w_' + b.id;
      case 'hadd':
      case 'fadd':
      case 'demux2':
      case 'dec2':
      case 'busadd':
      case 'bussub': return 'w_' + b.id + '_' + port;
      case 'nanomcu': return 'out_' + b.id;
      case 'dff':
      case 'blink':
      case 'tff':
      case 'counter':
      case 'busreg': return 'q_' + b.id;
      case 'busconst': return 'k_' + b.id;
      case 'lut': return 'luty_' + b.id;
      default: return "1'b0";
    }
  };

  const srcOf = (blockId, port) => {
    const w = wires.find((x) => x.to.block === blockId && x.to.port === port);
    if (!w) return null;
    const sb = byId[w.from.block];
    return sb ? outExpr(sb, w.from.port) : null;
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
  const usedUserTypes = new Set();

  blocks.forEach((b) => {
    const def = Blocks.getDef(b.type);
    const label = (def?.label || b.type);

    // Eigenes Makro -> als Modul-Instanz einbinden
    if (def && def.isUser) {
      usedUserTypes.add(b.type);
      const outs = def.ports.filter((p) => p.dir === 'out');
      outs.forEach((p) => decls.push(`wire u_${b.id}_${p.name};`));
      const conns = def.ports
        .filter((p) => p.dir === 'in')
        .map((p) => `.${p.name}(${srcOrDefault(b.id, p.name, label)})`)
        .concat(outs.map((p) => `.${p.name}(u_${b.id}_${p.name})`));
      logic.push(`${def.moduleName} u_${b.id} (${conns.join(', ')});`);
      return;
    }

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
        outputs.push({ name: topName[b.id], width: 1 });
        leds.push({ name: topName[b.id], width: 1 });
        const src = srcOrDefault(b.id, 'd', label);
        tail.push(`assign ${topName[b.id]} = ${b.invert ? '~(' + src + ')' : src};`);
        break;
      }
      case 'ledbank': {
        const name = topName[b.id];
        outputs.push({ name, width: 6 });
        leds.push({ name, width: 6 });
        const src = srcOrDefault(b.id, 'd', label);
        decls.push(`wire [5:0] db_${b.id} = ${src};`);
        tail.push(`assign ${name} = ${b.invert ? '~db_' + b.id : 'db_' + b.id};`);
        break;
      }
      case 'counter': {
        const clk = srcOrDefault(b.id, 'clk', label);
        const W = Math.max(1, parseInt(b.bits || 4, 10));
        const P = Math.max(0, parseInt(b.prescale != null ? b.prescale : 21, 10));
        decls.push(`reg [${P + W - 1}:0] cnt_${b.id} = 0;`);
        decls.push(`wire [${W - 1}:0] q_${b.id};`);
        logic.push(`always @(posedge ${clk}) cnt_${b.id} <= cnt_${b.id} + 1'b1;`);
        logic.push(`assign q_${b.id} = cnt_${b.id}[${P + W - 1}:${P}];`);
        break;
      }
      case 'bitsel': {
        const src = srcOrDefault(b.id, 'in', label);
        const idx = Math.max(0, Math.min(parseInt(b.index || 0, 10), 31));
        decls.push(`wire [31:0] bsin_${b.id} = ${src};`);
        decls.push(`wire w_${b.id};`);
        logic.push(`assign w_${b.id} = bsin_${b.id}[${idx}];`);
        break;
      }
      case 'busreg': {
        const clk = srcOrDefault(b.id, 'clk', label);
        const d = srcOrDefault(b.id, 'd', label);
        const W = Math.max(1, parseInt(b.bits || 6, 10));
        decls.push(`wire [${W - 1}:0] rin_${b.id} = ${d};`);
        decls.push(`reg [${W - 1}:0] q_${b.id} = 0;`);
        logic.push(`always @(posedge ${clk}) q_${b.id} <= rin_${b.id};`);
        break;
      }
      case 'busadd': {
        const W = Math.max(1, parseInt(b.bits || 6, 10));
        const a = srcOrDefault(b.id, 'a', label);
        const bb = srcOrDefault(b.id, 'b', label);
        decls.push(`wire [${W - 1}:0] aa_${b.id} = ${a};`);
        decls.push(`wire [${W - 1}:0] bb_${b.id} = ${bb};`);
        decls.push(`wire [${W}:0] sum_${b.id} = aa_${b.id} + bb_${b.id};`);
        decls.push(`wire [${W - 1}:0] w_${b.id}_s;`);
        decls.push(`wire w_${b.id}_cout;`);
        logic.push(`assign w_${b.id}_s = sum_${b.id}[${W - 1}:0];`);
        logic.push(`assign w_${b.id}_cout = sum_${b.id}[${W}];`);
        break;
      }
      case 'busconst': {
        const W = Math.max(1, parseInt(b.bits || 6, 10));
        const v = Math.max(0, parseInt(b.value || 0, 10));
        decls.push(`wire [${W - 1}:0] k_${b.id} = ${W}'d${v};`);
        break;
      }
      case 'busand':
      case 'busor':
      case 'busxor': {
        const W = Math.max(1, parseInt(b.bits || 6, 10));
        const op = b.type === 'busand' ? '&' : b.type === 'busor' ? '|' : '^';
        decls.push(`wire [${W - 1}:0] aa_${b.id} = ${srcOrDefault(b.id, 'a', label)};`);
        decls.push(`wire [${W - 1}:0] bb_${b.id} = ${srcOrDefault(b.id, 'b', label)};`);
        decls.push(`wire [${W - 1}:0] w_${b.id};`);
        logic.push(`assign w_${b.id} = aa_${b.id} ${op} bb_${b.id};`);
        break;
      }
      case 'busmux2': {
        const W = Math.max(1, parseInt(b.bits || 6, 10));
        const sel = srcOrDefault(b.id, 'sel', label);
        decls.push(`wire [${W - 1}:0] aa_${b.id} = ${srcOrDefault(b.id, 'a', label)};`);
        decls.push(`wire [${W - 1}:0] bb_${b.id} = ${srcOrDefault(b.id, 'b', label)};`);
        decls.push(`wire [${W - 1}:0] w_${b.id};`);
        logic.push(`assign w_${b.id} = (${sel}) ? bb_${b.id} : aa_${b.id};`);
        break;
      }
      case 'buscmpeq': {
        const W = Math.max(1, parseInt(b.bits || 6, 10));
        decls.push(`wire [${W - 1}:0] aa_${b.id} = ${srcOrDefault(b.id, 'a', label)};`);
        decls.push(`wire [${W - 1}:0] bb_${b.id} = ${srcOrDefault(b.id, 'b', label)};`);
        decls.push(`wire w_${b.id};`);
        logic.push(`assign w_${b.id} = (aa_${b.id} == bb_${b.id});`);
        break;
      }
      case 'bussub': {
        const W = Math.max(1, parseInt(b.bits || 6, 10));
        decls.push(`wire [${W - 1}:0] aa_${b.id} = ${srcOrDefault(b.id, 'a', label)};`);
        decls.push(`wire [${W - 1}:0] bb_${b.id} = ${srcOrDefault(b.id, 'b', label)};`);
        decls.push(`wire [${W}:0] diff_${b.id} = {1'b0, aa_${b.id}} - {1'b0, bb_${b.id}};`);
        decls.push(`wire [${W - 1}:0] w_${b.id}_d;`);
        decls.push(`wire w_${b.id}_bout;`);
        logic.push(`assign w_${b.id}_d = diff_${b.id}[${W - 1}:0];`);
        logic.push(`assign w_${b.id}_bout = diff_${b.id}[${W}];`);
        break;
      }
      case 'busshift': {
        const W = Math.max(1, parseInt(b.bits || 6, 10));
        const amt = Math.max(0, parseInt(b.amount != null ? b.amount : 1, 10));
        const op = b.left ? '<<' : '>>';
        decls.push(`wire [${W - 1}:0] sin_${b.id} = ${srcOrDefault(b.id, 'in', label)};`);
        decls.push(`wire [${W - 1}:0] w_${b.id};`);
        logic.push(`assign w_${b.id} = sin_${b.id} ${op} ${amt};`);
        break;
      }
      case 'nanomcu': {
        // Einfacher 8-Bit-Akkumulator-Mikrocontroller (Demo).
        // Befehl = 1 Byte: oberes Nibble = Opcode, unteres Nibble = Operand n.
        //  1=LDI n  2=ADD n  3=SUB n  4=OUT  5=JMP n  6=JZ n  7=SHL  8=IN  9=AND n
        const clk = srcOrDefault(b.id, 'clk', label);
        const inp = srcOrDefault(b.id, 'in', label);
        const P = Math.max(0, Math.min(parseInt(b.prescale != null ? b.prescale : 21, 10), 30));
        let bytes = String(b.prog || '').split(/[\s,]+/).filter((x) => x.length)
          .map((x) => parseInt(x, 16) & 0xff);
        if (!bytes.length) bytes = [0x00];
        if (bytes.length > 16) bytes = bytes.slice(0, 16);
        const N = bytes.length;
        const id = b.id;
        decls.push(`reg [7:0] prog_${id} [0:${N - 1}];`);
        let init = `initial begin `;
        bytes.forEach((v, i) => { init += `prog_${id}[${i}]=8'h${(v & 0xff).toString(16).padStart(2, '0')}; `; });
        init += 'end';
        decls.push(init);
        decls.push(`reg [3:0] pc_${id} = 0;`);
        decls.push(`reg [7:0] acc_${id} = 0;`);
        decls.push(`reg [7:0] out_${id} = 0;`);
        decls.push(`reg [${P}:0] div_${id} = 0;`);
        decls.push(`wire [7:0] inw_${id} = ${inp};`);
        decls.push(`wire [7:0] ir_${id} = prog_${id}[pc_${id}];`);
        logic.push(`always @(posedge ${clk}) begin`);
        logic.push(`  div_${id} <= div_${id} + 1'b1;`);
        logic.push(`  if (div_${id} == 0) begin`);
        logic.push(`    pc_${id} <= (pc_${id} == 4'd${N - 1}) ? 4'd0 : pc_${id} + 4'd1;`);
        logic.push(`    case (ir_${id}[7:4])`);
        logic.push(`      4'h1: acc_${id} <= {4'b0, ir_${id}[3:0]};`);
        logic.push(`      4'h2: acc_${id} <= acc_${id} + {4'b0, ir_${id}[3:0]};`);
        logic.push(`      4'h3: acc_${id} <= acc_${id} - {4'b0, ir_${id}[3:0]};`);
        logic.push(`      4'h4: out_${id} <= acc_${id};`);
        logic.push(`      4'h5: pc_${id} <= ir_${id}[3:0];`);
        logic.push(`      4'h6: if (acc_${id} == 8'd0) pc_${id} <= ir_${id}[3:0];`);
        logic.push(`      4'h7: acc_${id} <= acc_${id} << 1;`);
        logic.push(`      4'h8: acc_${id} <= inw_${id};`);
        logic.push(`      4'h9: acc_${id} <= acc_${id} & {4'b0, ir_${id}[3:0]};`);
        logic.push(`      default: ;`);
        logic.push(`    endcase`);
        logic.push(`  end`);
        logic.push(`end`);
        break;
      }
      case 'lut': {
        const inb = Math.max(1, Math.min(parseInt(b.inbits || 4, 10), 8));
        const outb = Math.max(1, Math.min(parseInt(b.outbits || 6, 10), 32));
        const vals = String(b.table || '').split(/[\s,]+/).filter((x) => x.length).map((x) => Math.max(0, parseInt(x, 10) || 0));
        const addr = srcOrDefault(b.id, 'addr', label);
        decls.push(`wire [${inb - 1}:0] lutad_${b.id} = ${addr};`);
        decls.push(`reg [${outb - 1}:0] luty_${b.id};`);
        const n = Math.min(vals.length, 1 << inb);
        logic.push(`always @(*) case (lutad_${b.id})`);
        for (let i = 0; i < n; i++) logic.push(`  ${inb}'d${i}: luty_${b.id} = ${outb}'d${vals[i]};`);
        logic.push(`  default: luty_${b.id} = ${outb}'d0;`);
        logic.push('endcase');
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
      case 'nand2':
        decls.push(`wire w_${b.id};`);
        logic.push(`assign w_${b.id} = ~((${srcOrDefault(b.id, 'a', label)}) & (${srcOrDefault(b.id, 'b', label)}));`);
        break;
      case 'nor2':
        decls.push(`wire w_${b.id};`);
        logic.push(`assign w_${b.id} = ~((${srcOrDefault(b.id, 'a', label)}) | (${srcOrDefault(b.id, 'b', label)}));`);
        break;
      case 'xnor2':
        decls.push(`wire w_${b.id};`);
        logic.push(`assign w_${b.id} = ~((${srcOrDefault(b.id, 'a', label)}) ^ (${srcOrDefault(b.id, 'b', label)}));`);
        break;
      case 'mux2':
        decls.push(`wire w_${b.id};`);
        logic.push(`assign w_${b.id} = (${srcOrDefault(b.id, 'sel', label)}) ? (${srcOrDefault(b.id, 'b', label)}) : (${srcOrDefault(b.id, 'a', label)});`);
        break;
      case 'cmpeq':
        decls.push(`wire w_${b.id};`);
        logic.push(`assign w_${b.id} = ((${srcOrDefault(b.id, 'a', label)}) == (${srcOrDefault(b.id, 'b', label)}));`);
        break;
      case 'hadd': {
        const a = srcOrDefault(b.id, 'a', label);
        const bb = srcOrDefault(b.id, 'b', label);
        decls.push(`wire w_${b.id}_s;`);
        decls.push(`wire w_${b.id}_c;`);
        logic.push(`assign w_${b.id}_s = (${a}) ^ (${bb});`);
        logic.push(`assign w_${b.id}_c = (${a}) & (${bb});`);
        break;
      }
      case 'fadd': {
        const a = srcOrDefault(b.id, 'a', label);
        const bb = srcOrDefault(b.id, 'b', label);
        const cin = srcOrDefault(b.id, 'cin', label);
        decls.push(`wire w_${b.id}_s;`);
        decls.push(`wire w_${b.id}_cout;`);
        logic.push(`assign w_${b.id}_s = (${a}) ^ (${bb}) ^ (${cin});`);
        logic.push(`assign w_${b.id}_cout = ((${a}) & (${bb})) | ((${cin}) & ((${a}) ^ (${bb})));`);
        break;
      }
      case 'tff': {
        const clk = srcOrDefault(b.id, 'clk', label);
        const t = srcOrDefault(b.id, 't', label);
        decls.push(`reg q_${b.id};`);
        logic.push(`always @(posedge ${clk}) if (${t}) q_${b.id} <= ~q_${b.id};`);
        break;
      }
      case 'and3':
        decls.push(`wire w_${b.id};`);
        logic.push(`assign w_${b.id} = (${srcOrDefault(b.id, 'a', label)}) & (${srcOrDefault(b.id, 'b', label)}) & (${srcOrDefault(b.id, 'c', label)});`);
        break;
      case 'or3':
        decls.push(`wire w_${b.id};`);
        logic.push(`assign w_${b.id} = (${srcOrDefault(b.id, 'a', label)}) | (${srcOrDefault(b.id, 'b', label)}) | (${srcOrDefault(b.id, 'c', label)});`);
        break;
      case 'mux4': {
        const a = srcOrDefault(b.id, 'a', label);
        const bb = srcOrDefault(b.id, 'b', label);
        const c = srcOrDefault(b.id, 'c', label);
        const dd = srcOrDefault(b.id, 'd', label);
        const s0 = srcOrDefault(b.id, 's0', label);
        const s1 = srcOrDefault(b.id, 's1', label);
        decls.push(`wire w_${b.id};`);
        logic.push(`assign w_${b.id} = (${s1}) ? ((${s0}) ? (${dd}) : (${c})) : ((${s0}) ? (${bb}) : (${a}));`);
        break;
      }
      case 'demux2': {
        const d = srcOrDefault(b.id, 'd', label);
        const sel = srcOrDefault(b.id, 'sel', label);
        decls.push(`wire w_${b.id}_y0;`);
        decls.push(`wire w_${b.id}_y1;`);
        logic.push(`assign w_${b.id}_y0 = (${sel}) ? 1'b0 : (${d});`);
        logic.push(`assign w_${b.id}_y1 = (${sel}) ? (${d}) : 1'b0;`);
        break;
      }
      case 'dec2': {
        const a0 = srcOrDefault(b.id, 'a0', label);
        const a1 = srcOrDefault(b.id, 'a1', label);
        decls.push(`wire w_${b.id}_y0;`);
        decls.push(`wire w_${b.id}_y1;`);
        decls.push(`wire w_${b.id}_y2;`);
        decls.push(`wire w_${b.id}_y3;`);
        logic.push(`assign w_${b.id}_y0 = ~(${a1}) & ~(${a0});`);
        logic.push(`assign w_${b.id}_y1 = ~(${a1}) &  (${a0});`);
        logic.push(`assign w_${b.id}_y2 =  (${a1}) & ~(${a0});`);
        logic.push(`assign w_${b.id}_y3 =  (${a1}) &  (${a0});`);
        break;
      }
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
    .concat(outputs.map((o) => (o.width > 1 ? `output [${o.width - 1}:0] ${o.name}` : `output ${o.name}`)));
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
  let verilog = L.join('\n') + '\n';

  // Quelltexte der verwendeten eigenen Makros anhängen (ohne default_nettype none)
  if (usedUserTypes.size) {
    verilog += '\n`default_nettype wire\n\n// ==== Eigene Makros ====\n';
    usedUserTypes.forEach((t) => {
      const d = Blocks.getDef(t);
      if (d && d.verilog) verilog += '\n' + d.verilog.trim() + '\n';
    });
  }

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
    } else if (b.type === 'ledbank') {
      const name = topName[b.id];
      Blocks.BOARD.ledPins.forEach((pin, i) => {
        C.push(`IO_LOC  "${name}[${i}]" ${pin};`);
        C.push(`IO_PORT "${name}[${i}]" IO_TYPE=${Blocks.BOARD.ioType} DRIVE=8;`);
      });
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
  leds.forEach((o) => L.push(o.width > 1 ? `  wire [${o.width - 1}:0] ${o.name};` : `  wire ${o.name};`));

  const conns = []
    .concat(clocks.map((c) => `.${c}(${c})`))
    .concat(buttons.map((b) => `.${b}(${b})`))
    .concat(leds.map((o) => `.${o.name}(${o.name})`));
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
