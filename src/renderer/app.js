'use strict';

const $ = (sel) => document.querySelector(sel);
const $$ = (sel) => document.querySelectorAll(sel);
const svg = $('#canvas');

let lastGen = { verilog: '', cst: '', warnings: [] };
let serialConnected = false;

// ---------------------------------------------------------------- Editor
const editor = createEditor(svg, {
  onChange: () => regen(),
  onSelect: (block) => { renderProps(block); updateStatus(); },
  onContextMenu: (x, y, onBlock) => showContextMenu(x, y, onBlock),
});

function updateStatus() {
  const st = editor.getState();
  $('#sb-counts').textContent = `Bausteine: ${st.blocks.length} · Drähte: ${st.wires.length}`;
  $('#sb-sel').textContent = `Auswahl: ${editor.getSelectionCount()}`;
  $('#sb-zoom').textContent = `Zoom: ${Math.round(editor.getZoom() * 100)} %`;
}

function regen() {
  const st = editor.getState();
  const r = Codegen.generate(st);
  lastGen = r;
  $('#verilog-out').textContent = r.verilog;
  $('#cst-out').textContent = r.cst;
  renderCheck(st);
  updateStatus();
}

function renderCheck(st) {
  const issues = Check.analyze(st);
  const errs = issues.filter((i) => i.level === 'error').length;
  const warns = issues.filter((i) => i.level === 'warn').length;

  const wb = $('#warn-bar');
  if (errs) { wb.textContent = `✗ ${errs} Fehler, ${warns} Hinweis(e) – Tab „Prüfung“`; wb.className = 'bar-error'; }
  else if (warns) { wb.textContent = `⚠ ${warns} Hinweis(e) – Tab „Prüfung“`; wb.className = 'bar-warn'; }
  else { wb.className = 'hidden'; }

  const el = $('#check-list');
  if (!issues.length) { el.innerHTML = '<p class="muted">Keine Probleme gefunden. ✓</p>'; return; }
  el.innerHTML = '';
  issues.forEach((iss) => {
    const row = document.createElement('div');
    row.className = 'check-item ' + iss.level;
    const icon = iss.level === 'error' ? '✗' : iss.level === 'warn' ? '⚠' : 'ℹ';
    row.innerHTML = `<span class="ci-icon">${icon}</span><span>${iss.message}</span>`;
    if (iss.blockId) {
      row.classList.add('clickable');
      row.title = 'Zum Baustein springen';
      row.onclick = () => editor.selectBlock(iss.blockId);
    }
    el.appendChild(row);
  });
}

// ---------------------------------------------------------------- Kontextmenü
function showContextMenu(x, y, onBlock) {
  const m = $('#ctxmenu');
  m.innerHTML = '';
  const items = onBlock
    ? [['Duplizieren', () => editor.duplicate()], ['Nach vorn', () => editor.bringToFront()], ['Löschen', () => editor.deleteSelection()]]
    : [['Einfügen', () => editor.paste()]];
  items.forEach(([label, fn]) => {
    const it = document.createElement('div');
    it.className = 'ctxitem';
    it.textContent = label;
    it.onclick = () => { fn(); hideCtx(); };
    m.appendChild(it);
  });
  m.style.left = x + 'px';
  m.style.top = y + 'px';
  m.classList.remove('hidden');
}
function hideCtx() { $('#ctxmenu').classList.add('hidden'); }
window.addEventListener('mousedown', (e) => { if (!e.target.closest('#ctxmenu')) hideCtx(); });
window.addEventListener('scroll', hideCtx, true);

// ---------------------------------------------------------------- Schnellhilfe
const helpOverlay = $('#help-overlay');
function toggleHelp() { helpOverlay.classList.toggle('hidden'); }
$('#btn-help').onclick = toggleHelp;
$('#help-close').onclick = () => helpOverlay.classList.add('hidden');
helpOverlay.addEventListener('mousedown', (e) => { if (e.target === helpOverlay) helpOverlay.classList.add('hidden'); });
window.addEventListener('keydown', (e) => {
  const inField = document.activeElement && /INPUT|SELECT|TEXTAREA/.test(document.activeElement.tagName);
  if (e.key === 'F1' || (e.key === '?' && !inField)) { e.preventDefault(); toggleHelp(); }
  else if (e.key === 'Escape') helpOverlay.classList.add('hidden');
});

// ---------------------------------------------------------------- Palette
function buildPalette() {
  const list = $('#palette-list');
  list.innerHTML = '';
  Blocks.CATEGORIES.forEach((cat) => {
    const h = document.createElement('div');
    h.className = 'pal-cat';
    h.textContent = cat;
    list.appendChild(h);
    Object.keys(Blocks.BLOCK_DEFS).forEach((type) => {
      const def = Blocks.BLOCK_DEFS[type];
      if (def.category !== cat) return;
      const btn = document.createElement('button');
      btn.className = 'pal-item';
      btn.textContent = def.label;
      btn.style.borderLeftColor = def.color;
      btn.onclick = () => {
        const n = editor.getState().blocks.length;
        editor.addBlock(type, 140 + (n % 6) * 24, 80 + (n % 6) * 24);
      };
      list.appendChild(btn);
    });
  });
}

// ---------------------------------------------------------------- Properties
function renderProps(block) {
  const body = $('#props-body');
  if (!block) { body.innerHTML = '<p class="muted">Keinen Baustein ausgewählt.</p>'; return; }
  const def = Blocks.getDef(block.type);
  let html = `<p class="muted" style="margin-top:0">${def.label}</p>`;
  def.props.forEach((p) => {
    const val = block[p.key];
    if (p.type === 'text' || p.type === 'number') {
      html += `<div class="field"><label>${p.label}</label>
        <input data-key="${p.key}" type="${p.type}" value="${val ?? ''}"></div>`;
    } else if (p.type === 'select') {
      const opts = p.options.map((o) => `<option ${String(o) === String(val) ? 'selected' : ''}>${o}</option>`).join('');
      html += `<div class="field"><label>${p.label}</label>
        <select data-key="${p.key}">${opts}</select></div>`;
    } else if (p.type === 'bool') {
      html += `<div class="field check"><input data-key="${p.key}" type="checkbox" ${val ? 'checked' : ''}>
        <label>${p.label}</label></div>`;
    }
  });
  if (def.props.length === 0) html += '<p class="muted">Keine Einstellungen.</p>';
  body.innerHTML = html;

  body.querySelectorAll('[data-key]').forEach((inp) => {
    const ev = inp.type === 'checkbox' || inp.tagName === 'SELECT' ? 'change' : 'input';
    inp.addEventListener(ev, () => {
      let v = inp.type === 'checkbox' ? inp.checked : inp.value;
      if (inp.type === 'number') v = v === '' ? '' : Number(v);
      editor.updateSelectedProp(inp.dataset.key, v);
    });
  });
}

// ---------------------------------------------------------------- Dock-Tabs
$('#dock-tabs').addEventListener('click', (e) => {
  const b = e.target.closest('button[data-tab]');
  if (b) showTab(b.dataset.tab);
});
function showTab(name) {
  document.querySelectorAll('#dock-tabs button').forEach((b) => b.classList.toggle('active', b.dataset.tab === name));
  document.querySelectorAll('.tabpane').forEach((p) => p.classList.toggle('active', p.dataset.pane === name));
  // Konsole beim Anzeigen immer ans Ende scrollen (scrollHeight ist erst sichtbar korrekt)
  if (name === 'console') requestAnimationFrame(scrollConsoleToEnd);
}

// ---------------------------------------------------------------- Konsole/Log
const consoleEl = $('#console');
const consolePane = consoleEl.closest('.tabpane') || consoleEl;
function scrollConsoleToEnd() { consolePane.scrollTop = consolePane.scrollHeight; }
function logLine(t) { consoleEl.textContent += t; scrollConsoleToEnd(); }
function clearConsole() { consoleEl.textContent = ''; }
api.onLog(logLine);

// ---------------------------------------------------------------- Toolbar
$('#btn-new').onclick = () => editor.setState(Project.emptyProject());

// Beispiel-Dropdown befüllen und laden
const exSel = $('#example-select');
Project.EXAMPLES.forEach((ex) => {
  const o = document.createElement('option');
  o.value = ex.id;
  o.textContent = ex.name;
  exSel.appendChild(o);
});
exSel.onchange = () => {
  const ex = Project.EXAMPLES.find((e) => e.id === exSel.value);
  if (ex) editor.setState(ex.build());
  exSel.value = '';
};
$('#btn-undo').onclick = () => editor.undo();
$('#btn-redo').onclick = () => editor.redo();
$('#btn-gen').onclick = () => { regen(); showTab('verilog'); };

$('#btn-save').onclick = async () => {
  const proj = editor.getState();
  // verwendete eigene Makros mitspeichern, damit das Projekt portabel ist
  const usedTypes = new Set(proj.blocks.map((b) => b.type));
  proj.macros = Macros.getList().filter((m) => usedTypes.has(Macros.typeOf(m.name)));
  const res = await api.saveProject(proj);
  if (res && res.ok) logLine(`\nGespeichert: ${res.filePath}\n`);
};
$('#btn-open').onclick = async () => {
  const res = await api.openProject();
  if (res && res.ok) {
    const data = res.data;
    if (Array.isArray(data.macros) && data.macros.length) {
      data.macros.forEach((m) => { if (m && m.verilog) Macros.add(m.verilog); });
      buildPalette();
      renderMacroList();
    }
    editor.setState(data);
  }
};

$('#btn-build').onclick = doBuild;
$('#btn-flash-sram').onclick = () => doFlash('sram');
$('#btn-flash-rom').onclick = () => doFlash('flash');
$('#btn-sim').onclick = doSim;
$('#btn-sim2').onclick = doSim;

async function doBuild() {
  regen();
  showTab('console');
  logLine('\n──────── Bauen gestartet ────────\n');
  const res = await api.build({
    files: [{ name: 'top.v', content: lastGen.verilog }],
    top: 'top',
    cst: lastGen.cst,
  });
  if (!res.ok) logLine(`\nBau fehlgeschlagen: ${res.error}\n`);
}
async function doFlash(mode) {
  showTab('console');
  const res = await api.flash({ mode });
  if (!res.ok) logLine(`\nFlashen fehlgeschlagen: ${res.error}\n`);
}

function renderAnalysis(res) {
  const box = $('#analyze-out');
  if (!res || !res.ok) {
    box.innerHTML = `<p class="bar-error" style="padding:8px;border-radius:6px">Analyse fehlgeschlagen: ${res && res.error ? res.error : 'unbekannt'}</p>`;
    return;
  }
  let html = '';
  // Laufzeitanalyse: maximale Taktfrequenz
  html += '<h4 class="an-h">Laufzeitanalyse – maximale Taktfrequenz</h4>';
  if (res.fmax && res.fmax.length) {
    html += '<table class="an-tbl">';
    res.fmax.forEach((f) => {
      html += `<tr><td>${f.clk}</td><td class="an-num">${f.mhz.toFixed(1)} MHz</td>` +
        `<td class="${f.pass ? 'an-ok' : 'an-bad'}">${f.pass ? '✓ erfüllt' : '✗ verfehlt'} (Ziel ${f.target} MHz)</td></tr>`;
    });
    html += '</table>';
  } else {
    html += '<p class="muted">Keine getakteten Pfade (rein kombinatorisch) oder kein Timing-Report.</p>';
  }
  // Ressourcen-Auslastung
  html += '<h4 class="an-h">Ressourcen-Auslastung (Place & Route)</h4>';
  if (res.util && res.util.length) {
    html += '<table class="an-tbl">';
    res.util.filter((u) => u.used > 0).forEach((u) => {
      html += `<tr><td>${u.name}</td><td class="an-num">${u.used} / ${u.total}</td>` +
        `<td class="an-barcell"><span class="an-bar"><span style="width:${Math.min(100, u.pct)}%"></span></span> ${u.pct}%</td></tr>`;
    });
    html += '</table>';
  }
  // Logikoptimierung: Zellstatistik
  html += '<h4 class="an-h">Logikoptimierung – Zellstatistik (yosys)</h4>';
  const cells = res.cells || {};
  const keys = Object.keys(cells).filter((k) => cells[k] > 0).sort((a, b) => cells[b] - cells[a]);
  if (keys.length) {
    html += '<table class="an-tbl">';
    keys.forEach((k) => { html += `<tr><td>${k}</td><td class="an-num">${cells[k]}</td><td></td></tr>`; });
    html += '</table>';
  } else {
    html += '<p class="muted">Keine Zellstatistik gefunden.</p>';
  }
  box.innerHTML = html;
}

async function doAnalyze() {
  regen();
  showTab('console');
  logLine('\n──────── Analyse gestartet ────────\n');
  const res = await api.analyze({
    files: [{ name: 'top.v', content: lastGen.verilog }],
    top: 'top',
    cst: lastGen.cst,
  });
  renderAnalysis(res);
  showTab('analyze');
}
$('#btn-analyze').onclick = doAnalyze;

// ---------------------------------------------------------------- Simulator / Debugger
async function doSim() {
  regen();
  const st = editor.getState();
  const cycles = Number($('#sim-cycles').value) || 200;
  const tb = Codegen.generateTestbench(st, cycles);
  showTab('console');
  logLine('\n──────── Simulation gestartet ────────\n');
  const res = await api.simulate({ verilog: lastGen.verilog, testbench: tb });
  if (res.ok) {
    lastParsed = Waveform.parseVCD(res.vcd);
    if (api.storeVCD) api.storeVCD(res.vcd); // für „Ablösen"
    showTab('sim');
    drawWaves();
  } else {
    logLine(`\nSimulation fehlgeschlagen: ${res.error}\n`);
  }
}

let lastParsed = null;
let simZoom = 1;
function drawWaves() {
  if (lastParsed) Waveform.renderWaves($('#wave'), lastParsed, { zoom: simZoom, onCursor: updateValTable });
}
function setZoom(z) { simZoom = Math.max(0.25, Math.min(z, 64)); drawWaves(); }
$('#sim-zoom-in').onclick = () => setZoom(simZoom * 1.6);
$('#sim-zoom-out').onclick = () => setZoom(simZoom / 1.6);
$('#sim-zoom-fit').onclick = () => setZoom(1);
$('#wave').addEventListener('wheel', (e) => {
  if (!e.ctrlKey) return;
  e.preventDefault();
  setZoom(e.deltaY < 0 ? simZoom * 1.2 : simZoom / 1.2);
}, { passive: false });
$('#sim-detach').onclick = () => { if (api.detachSim) api.detachSim(); };
function updateValTable(time, vals) {
  const rows = Object.keys(vals).map((name) => {
    let v = vals[name].value;
    const w = vals[name].width;
    if (w > 1 && /^[01]+$/.test(v)) v = parseInt(v, 2) + " (b" + v + ")";
    return `<tr><td class="name">${name}</td><td class="val">${v}</td></tr>`;
  });
  $('#val-table').innerHTML =
    `<tr><td class="name">t</td><td class="val">${Math.round(time)} ns</td></tr>` + rows.join('');
}

// ---------------------------------------------------------------- RISC-V SoC
$('#soc-c').value = Soc.exampleC();

// Firmware-Beispiel-Auswahl
const fwSel = $('#fw-example');
Soc.FIRMWARES.forEach((fw) => {
  const o = document.createElement('option');
  o.value = fw.id;
  o.textContent = fw.name;
  fwSel.appendChild(o);
});
// Liefert die SoC-Variante der aktuell gewählten Firmware (generic/hdmi/gfx).
function currentVariant() {
  const fw = Soc.FIRMWARES.find((f) => f.id === fwSel.value);
  const key = (fw && fw.soc) || 'generic';
  return { key, info: Soc.SOC_VARIANTS[key] };
}
// Effektive RAM-Wörter: feste Größe bei hdmi/gfx, sonst UI-Feld.
function effectiveWords() {
  const v = currentVariant();
  return v.info.words || (Number($('#soc-words').value) || Soc.DEFAULT_WORDS);
}
function updateVariantUI() {
  const v = currentVariant();
  const el = $('#soc-variant');
  if (el) el.textContent = 'SoC: ' + v.info.label;
  const wordsInput = $('#soc-words');
  if (wordsInput) {
    if (v.info.words) { wordsInput.value = v.info.words; wordsInput.disabled = true; }
    else { wordsInput.disabled = false; }
  }
}
fwSel.onchange = () => {
  const fw = Soc.FIRMWARES.find((f) => f.id === fwSel.value);
  if (fw) $('#soc-c').value = fw.code;
  updateVariantUI();
};
updateVariantUI();

// firmware.hex auf die RAM-Größe auffüllen (vermeidet die $readmemh-Warnung)
function padHex(hex, words) {
  const lines = hex.split('\n').map((l) => l.trim()).filter((l) => l.length);
  while (lines.length < words) lines.push('00000000');
  return lines.slice(0, words).join('\n') + '\n';
}

$('#btn-soc-show').onclick = () => {
  const words = Number($('#soc-words').value) || Soc.DEFAULT_WORDS;
  $('#verilog-out').textContent = Soc.socVerilog(words);
  $('#cst-out').textContent = Soc.socCst();
  showTab('verilog');
};

$('#btn-fw-build').onclick = async () => {
  const words = effectiveWords();
  showTab('console');
  logLine('\n──────── Firmware-Build gestartet ────────\n');
  const res = await api.buildFirmware({
    cSource: $('#soc-c').value,
    startS: Soc.startS(),
    linker: Soc.linker(words),
  });
  if (res.ok) {
    $('#soc-hex').value = res.hex;
    showTab('riscv');
    logLine('Firmware-Hex in das Feld übernommen.\n');
  } else {
    logLine(`\nFirmware-Build fehlgeschlagen: ${res.error}\n`);
  }
};

$('#btn-soc-sim').onclick = async () => {
  const hex = $('#soc-hex').value.trim();
  if (!hex) {
    showTab('riscv');
    alert('Kein firmware.hex vorhanden. Erst „Firmware compilieren“ klicken oder Hex einfügen.');
    return;
  }
  if (currentVariant().key !== 'generic') {
    showTab('riscv');
    alert('Die SoC-Simulation ist nur für den generischen SoC vorgesehen. HDMI-/Grafik-Firmwares baust du direkt („SoC bauen“) und flashst sie aufs Board.');
    return;
  }
  const words = effectiveWords();
  const cycles = Number($('#soc-sim-cycles').value) || 20000;
  showTab('console');
  logLine('\n──────── SoC-Simulation gestartet ────────\n');
  const res = await api.simulateSoc({
    socVerilog: Soc.socVerilog(words),
    testbench: Soc.socTestbench(cycles),
    firmwareHex: padHex(hex, words),
  });
  if (res.ok) {
    lastParsed = Waveform.parseVCD(res.vcd);
    if (api.storeVCD) api.storeVCD(res.vcd);
    showTab('sim');
    drawWaves();
  } else {
    logLine(`\nSoC-Simulation fehlgeschlagen: ${res.error}\n`);
  }
};

$('#btn-soc-build').onclick = async () => {
  const v = currentVariant();
  const words = effectiveWords();
  const hex = $('#soc-hex').value.trim();
  if (!hex) {
    showTab('riscv');
    alert('Kein firmware.hex vorhanden. Erst „Firmware compilieren“ klicken oder Hex einfügen.');
    return;
  }
  showTab('console');
  logLine(`\n──────── SoC-Build (${v.info.label}) gestartet ────────\n`);
  const payload = {
    variant: v.key,
    firmwareHex: padHex(hex, words),
  };
  if (v.key === 'generic') {
    payload.socVerilog = Soc.socVerilog(words);
    payload.cst = Soc.socCst();
  }
  const res = await api.buildSoc(payload);
  if (res.ok) logLine('\nBitstream fertig. Jetzt „Flash (SRAM)“ oder „In Flash“ klicken.\n');
  else logLine(`\nSoC-Build fehlgeschlagen: ${res.error}\n`);
};

// ---------------------------------------------------------------- MCU (PIC8)
$('#pic8-src').value = Pic8.EXAMPLES[0].code;
const pic8Sel = $('#pic8-example');
Pic8.EXAMPLES.forEach((ex) => {
  const o = document.createElement('option');
  o.value = ex.id; o.textContent = ex.name;
  pic8Sel.appendChild(o);
});
pic8Sel.onchange = () => {
  const ex = Pic8.EXAMPLES.find((e) => e.id === pic8Sel.value);
  if (ex) { $('#pic8-src').value = ex.code; $('#pic8-hex').value = ''; }
};
function pic8Assemble() {
  const r = Pic8.assemble($('#pic8-src').value);
  const st = $('#pic8-status');
  if (r.ok) { $('#pic8-hex').value = r.hex; st.textContent = `✓ ${r.words} Befehle assembliert`; return r.hex; }
  st.textContent = '✗ ' + r.error;
  return null;
}
$('#btn-pic8-asm').onclick = () => { pic8Assemble(); showTab('mcu'); };
$('#btn-pic8-build').onclick = async () => {
  const hex = $('#pic8-hex').value.trim() || pic8Assemble();
  if (!hex) { showTab('mcu'); return; }
  showTab('console');
  logLine('\n──────── PIC8 bauen ────────\n');
  const res = await api.buildPic8({ cst: Pic8.cst(), programHex: hex });
  if (res.ok) logLine(
    '\n✓ Bitstream fertig (PIC8-Core inkl. Debug-Monitor + Bootloader).\n'
    + 'Jetzt OBEN in der Kopfzeile flashen:  ⚡ Flash (SRAM) (flüchtig)  oder  ⬇ In Flash (dauerhaft).\n'
    + 'Den Core musst du nur EINMAL flashen. Danach das Programm im Tab „PIC-Debugger“ (Modus „Board“)\n'
    + 'per „Laden“ über UART aufspielen und Schritt für Schritt debuggen – ohne erneutes Flashen.\n');
  else logLine(`\nPIC8-Build fehlgeschlagen: ${res.error}\n`);
};
$('#btn-pic8-sim').onclick = async () => {
  const hex = pic8Assemble();
  if (!hex) { showTab('mcu'); return; }
  const cycles = Number($('#pic8-cycles').value) || 8000;
  showTab('console');
  logLine('\n──────── PIC8 simulieren ────────\n');
  const res = await api.simulatePic8({ testbench: Pic8.testbench(cycles), programHex: hex });
  if (res.ok) {
    lastParsed = Waveform.parseVCD(res.vcd);
    if (api.storeVCD) api.storeVCD(res.vcd);
    showTab('sim');
    drawWaves();
  } else {
    logLine(`\nPIC8-Simulation fehlgeschlagen: ${res.error}\n`);
  }
};

// ---------------------------------------------------------------- MCU16 (PIC16 + CAN)
$('#pic16-src').value = Pic16.EXAMPLES[0].code;
const pic16Sel = $('#pic16-example');
Pic16.EXAMPLES.forEach((ex) => {
  const o = document.createElement('option');
  o.value = ex.id; o.textContent = ex.name;
  pic16Sel.appendChild(o);
});
pic16Sel.onchange = () => {
  const ex = Pic16.EXAMPLES.find((e) => e.id === pic16Sel.value);
  if (ex) { $('#pic16-src').value = ex.code; $('#pic16-hex').value = ''; }
};
function pic16Assemble() {
  const r = Pic16.assemble($('#pic16-src').value);
  const st = $('#pic16-status');
  if (r.ok) { $('#pic16-hex').value = r.hex; st.textContent = `✓ ${r.words} Befehle assembliert`; return r.hex; }
  st.textContent = '✗ ' + r.error;
  return null;
}
$('#btn-pic16-asm').onclick = () => { pic16Assemble(); showTab('mcu16'); };
if ($('#pic16-dev-refresh')) $('#pic16-dev-refresh').onclick = refreshSerial;
if ($('#btn-pic16-upload')) $('#btn-pic16-upload').onclick = async () => {
  const hex = $('#pic16-hex').value.trim() || pic16Assemble();
  if (!hex) { showTab('mcu16'); return; }
  const device = $('#pic16-dev').value;
  if (!device) { $('#pic16-status').textContent = '✗ keine serielle Schnittstelle'; return; }
  showTab('console');
  logLine('\n──────── PIC16 per UART laden ────────\n');
  logLine('Taster 0 am Board gedrückt halten (Bootloader-Modus, LED5 leuchtet).\n');
  const res = await api.uploadMcu({ device, programHex: hex });
  if (res.ok) logLine('\n✓ Programm geladen – Taster loslassen, es läuft nun.\n');
  else logLine(`\nUpload fehlgeschlagen: ${res.error}\n`);
};
$('#btn-pic16-build').onclick = async () => {
  const hex = $('#pic16-hex').value.trim() || pic16Assemble();
  if (!hex) { showTab('mcu16'); return; }
  showTab('console');
  logLine('\n──────── PIC16 bauen ────────\n');
  const res = await api.buildPic16({ cst: Pic16.cst(), programHex: hex });
  if (res.ok) logLine(
    '\n✓ Bitstream fertig (PIC16-Core inkl. Debug-Monitor + Bootloader).\n'
    + 'Jetzt OBEN in der Kopfzeile flashen:  ⚡ Flash (SRAM) (flüchtig)  oder  ⬇ In Flash (dauerhaft).\n'
    + 'Den Core musst du nur EINMAL flashen. Danach das Programm per „UART laden“ (Taster 0) oder\n'
    + 'im Tab „PIC-Debugger“ (Modus „Board“) über „Laden“ aufspielen – ohne erneutes Flashen.\n');
  else logLine(`\nPIC16-Build fehlgeschlagen: ${res.error}\n`);
};
$('#btn-pic16-sim').onclick = async () => {
  const hex = pic16Assemble();
  if (!hex) { showTab('mcu16'); return; }
  const cycles = Number($('#pic16-cycles').value) || 12000;
  showTab('console');
  logLine('\n──────── PIC16 simulieren ────────\n');
  const res = await api.simulatePic16({ testbench: Pic16.testbench(cycles), programHex: hex });
  if (res.ok) {
    lastParsed = Waveform.parseVCD(res.vcd);
    if (api.storeVCD) api.storeVCD(res.vcd);
    showTab('sim');
    drawWaves();
  } else {
    logLine(`\nPIC16-Simulation fehlgeschlagen: ${res.error}\n`);
  }
};

// ---------------------------------------------------------------- PIC-Debugger (PIC8/PIC16)
const dbg = { sim: null, lines: [], bp: new Set(), running: false, timer: null, bits: 8, hasIrq: false,
  mode: 'sim', mcu: 'pic8', map: null, lineToAddr: null, boardState: null, boardHalted: false,
  boardBusy: false, boardPoll: null };

function dbgCfg() {
  const mcu = ($('#dbg-mcu') && $('#dbg-mcu').value) || 'pic8';
  if (mcu === 'pic16') return { mcu, asm: Pic16, sim: Pic16Sim, srcId: '#pic16-src', bits: 16, hasIrq: true };
  return { mcu, asm: Pic8, sim: Pic8Sim, srcId: '#pic8-src', bits: 8, hasIrq: false };
}

// Liefert Quelltext + Assemblat je nach Quellauswahl (Assembler-Editor oder
// kompilierter C-Code für die gewählte MCU). { ok, src, r } oder { ok:false, error }.
function dbgResolveSource(c) {
  let src;
  if (dbgSrcMode() === 'c') {
    if (!window.Pcc || !$('#cc-src')) return { ok: false, error: 'C-Compiler nicht verfügbar' };
    const cc = Pcc.compile($('#cc-src').value, { bits: c.bits });
    if (!cc.ok) return { ok: false, error: 'C: ' + cc.error };
    src = cc.asm;
  } else {
    src = $(c.srcId).value;
  }
  const r = c.asm.assemble(src);
  if (!r.ok) return { ok: false, error: r.error };
  return { ok: true, src, r };
}

// Aus der Adress->Zeile-Map (map[addr]=zeile) die Umkehrung bauen (zeile->adr).
function dbgBuildLineMap(map) {
  const l2a = {};
  if (map) map.forEach((line, addr) => { if (l2a[line] == null) l2a[line] = addr; });
  return l2a;
}

function dbgRenderCode() {
  const box = $('#dbg-code');
  box.innerHTML = '';
  dbg.lines.forEach((text, i) => {
    const ln = i + 1;
    const row = document.createElement('div');
    row.className = 'dbg-line';
    row.dataset.line = ln;
    if (dbg.bp.has(ln)) row.classList.add('bp');
    const num = document.createElement('span');
    num.className = 'ln'; num.textContent = ln;
    num.onclick = () => {
      if (dbg.bp.has(ln)) dbg.bp.delete(ln); else dbg.bp.add(ln);
      row.classList.toggle('bp');
    };
    const code = document.createElement('span');
    code.className = 'code'; code.textContent = text || ' ';
    row.appendChild(num); row.appendChild(code);
    box.appendChild(row);
  });
}

function dbgHighlight() {
  const cur = dbg.mode === 'board'
    ? (dbg.map && dbg.boardState ? dbg.map[dbg.boardState.pc] : null)
    : (dbg.sim ? dbg.sim.line() : null);
  $$('#dbg-code .dbg-line').forEach((r) => r.classList.remove('cur'));
  if (cur) {
    const row = $(`#dbg-code .dbg-line[data-line="${cur}"]`);
    if (row) { row.classList.add('cur'); row.scrollIntoView({ block: 'nearest' }); }
  }
}

function dbgRenderState() {
  const board = dbg.mode === 'board';
  const s = board ? dbg.boardState : (dbg.sim && dbg.sim.state);
  if (!s) return;
  const w = dbg.bits === 16 ? 4 : 2;
  const hx = (v, n) => '0x' + (v >>> 0).toString(16).toUpperCase().padStart(n, '0');
  $('#dbg-regs').innerHTML =
    `<tr><td class="k">PC</td><td class="v">${hx(s.pc, 2)}</td><td class="k">W</td><td class="v">${hx(s.W, w)}</td></tr>` +
    `<tr><td class="k">Z</td><td class="v">${s.Z}</td><td class="k">C</td><td class="v">${s.C}</td></tr>` +
    `<tr><td class="k">SP</td><td class="v">${s.sp}</td><td class="k">Timer</td><td class="v">${hx(s.timer & (dbg.bits === 16 ? 0xffff : 0xff), w)}</td></tr>` +
    (dbg.hasIrq ? `<tr><td class="k">GIE/T0IE/T0IF</td><td class="v" colspan="3">${s.gie}/${s.t0ie}/${s.t0if}</td></tr>` : '');
  let dm = '';
  for (let i = 0; i < 16; i += 2) {
    const a = s.dmem[i], b = s.dmem[i + 1];
    dm += `<tr><td class="k">${i}</td><td class="v ${a ? 'nz' : ''}">${hx(a, w)}</td>` +
          `<td class="k">${i + 1}</td><td class="v ${b ? 'nz' : ''}">${hx(b, w)}</td></tr>`;
  }
  $('#dbg-dmem').innerHTML = dm;
  if (board) {
    // LEDs/Taster sind am echten Board sichtbar/bedienbar – keine Nachbildung.
    $('#dbg-io').innerHTML = '<div class="hint">LEDs &amp; Taster am Board (physisch). ' +
      (dbg.boardHalted ? '● angehalten' : '▶ läuft') + '</div>';
    $('#dbg-status').textContent = 'Board ' + dbg.mcu.toUpperCase() +
      (dbg.boardHalted ? ' · angehalten' : ' · läuft');
    return;
  }
  let io = '<div class="dbg-leds">LEDs:';
  for (let i = 5; i >= 0; i--) io += `<span class="dbg-led ${(s.leds >> i) & 1 ? 'on' : ''}"></span>`;
  io += `</div><div class="dbg-btns">Taster:` +
    `<span class="dbg-btn ${s.buttons & 1 ? 'pressed' : ''}" data-btn="0">S1</span>` +
    `<span class="dbg-btn ${s.buttons & 2 ? 'pressed' : ''}" data-btn="1">S2</span></div>` +
    (s.halted ? '<div class="hint">● HALT</div>' : '');
  $('#dbg-io').innerHTML = io;
  $$('#dbg-io .dbg-btn').forEach((b) => {
    b.onclick = () => { dbg.sim.state.buttons ^= (1 << Number(b.dataset.btn)); dbgRenderState(); };
  });
  $('#dbg-status').textContent = `${s.steps} Schritte` + (s.halted ? ' · HALT' : dbg.running ? ' · läuft' : '');
}

function dbgLoad() {
  if (dbg.mode === 'board') return dbgBoardLoad();
  const c = dbgCfg();
  const rs = dbgResolveSource(c);
  if (!rs.ok) { $('#dbg-status').textContent = '✗ ' + rs.error; return; }
  dbgPause();
  dbg.lines = rs.src.split(/\r?\n/);
  dbg.bits = c.bits; dbg.hasIrq = c.hasIrq; dbg.mcu = c.mcu;
  dbg.map = rs.r.map; dbg.lineToAddr = dbgBuildLineMap(rs.r.map);
  dbg.sim = c.sim.create();
  dbg.sim.load(rs.r.prog, rs.r.map);
  dbgRenderCode(); dbgHighlight(); dbgRenderState();
  $('#dbg-status').textContent = `${rs.r.words} Befehle geladen (${c.mcu.toUpperCase()}${dbgSrcMode() === 'c' ? ' · aus C' : ''})`;
}
function dbgStep() {
  if (dbg.mode === 'board') return dbgBoardStep();
  if (!dbg.sim) { dbgLoad(); return; }
  dbg.sim.step(); dbgHighlight(); dbgRenderState();
}
function dbgPause() {
  if (dbg.mode === 'board') return dbgBoardPause();
  dbg.running = false;
  if (dbg.timer) { clearInterval(dbg.timer); dbg.timer = null; }
  dbgRenderState();
}
function dbgRun() {
  if (dbg.mode === 'board') return dbgBoardRun();
  if (!dbg.sim) { dbgLoad(); if (!dbg.sim) return; }
  if (dbg.running) return;
  dbg.running = true;
  dbg.timer = setInterval(() => {
    for (let i = 0; i < 2000; i++) {
      dbg.sim.step();
      if (dbg.sim.state.halted) { dbgPause(); break; }
      const ln = dbg.sim.line();
      if (ln && dbg.bp.has(ln)) { dbgPause(); break; }
    }
    dbgHighlight(); dbgRenderState();
  }, 16);
}

// ---- On-Chip-Debug (echte Hardware über UART) ----
const DBG_CMD = { HALT: 0x01, RUN: 0x02, STEP: 0x03, DUMP: 0x04, LOAD: 0x05, RESET: 0x06, BPCLR: 0x07, BPSET: 0x08 };
function dbgDev() { return ($('#dbg-dev') && $('#dbg-dev').value.trim()) || '/dev/ttyUSB1'; }
function dbgSrcMode() { return ($('#dbg-src') && $('#dbg-src').value) || 'asm'; }

// STATUS-Byte: Bit0=Z, Bit1=C, Bit2=halted (vom Core gemeldet).
function dbgParseDump(b, bits) {
  if (!b || b.length < (bits === 16 ? 37 : 20)) return null;
  const dmem = [];
  if (bits === 16) {
    for (let i = 0; i < 16; i++) dmem.push((b[5 + i * 2] << 8) | b[6 + i * 2]);
    const st = b[3];
    return { W: (b[0] << 8) | b[1], pc: b[2], Z: st & 1, C: (st >> 1) & 1, sp: b[4], timer: 0, dmem, leds: 0, buttons: 0, gie: 0, t0ie: 0, t0if: 0, halted: !!(st & 4), steps: '—' };
  }
  for (let i = 0; i < 16; i++) dmem.push(b[4 + i]);
  const st = b[2];
  return { W: b[0], pc: b[1], Z: st & 1, C: (st >> 1) & 1, sp: b[3], timer: 0, dmem, leds: 0, buttons: 0, gie: 0, t0ie: 0, t0if: 0, halted: !!(st & 4), steps: '—' };
}

async function dbgBoardDump() {
  const readLen = dbg.bits === 16 ? 37 : 20;
  const res = await api.mcuDebug({ device: dbgDev(), cmd: DBG_CMD.DUMP, readLen });
  if (!res.ok) { $('#dbg-status').textContent = '✗ ' + res.error; return false; }
  const st = dbgParseDump(res.data, dbg.bits);
  if (!st) { $('#dbg-status').textContent = `✗ Dump unvollständig (${res.data ? res.data.length : 0} Byte)`; return false; }
  dbg.boardState = st;
  dbg.boardHalted = st.halted;   // Halt-Zustand kommt jetzt direkt vom Core
  dbgHighlight(); dbgRenderState();
  return true;
}

async function dbgBoardLoad() {
  if (dbg.boardBusy) return;
  dbgStopPoll();
  const c = dbgCfg();
  const rs = dbgResolveSource(c);
  if (!rs.ok) { $('#dbg-status').textContent = '✗ ' + rs.error; return; }
  dbg.boardBusy = true;
  try {
    dbg.lines = rs.src.split(/\r?\n/);
    dbg.bits = c.bits; dbg.hasIrq = c.hasIrq; dbg.mcu = c.mcu;
    dbg.map = rs.r.map; dbg.lineToAddr = dbgBuildLineMap(rs.r.map);
    dbgRenderCode();
    $('#dbg-status').textContent = 'lade Programm aufs Board …';
    const up = await api.uploadMcu({ device: dbgDev(), programHex: rs.r.hex, mcu: c.mcu, arm: true });
    if (!up.ok) { $('#dbg-status').textContent = '✗ Upload: ' + up.error; return; }
    dbg.boardHalted = true;
    await new Promise((res) => setTimeout(res, 300));
    await dbgBoardDump();
    $('#dbg-status').textContent = `Board ${c.mcu.toUpperCase()} · geladen, angehalten${dbgSrcMode() === 'c' ? ' · aus C' : ''}`;
  } finally { dbg.boardBusy = false; }
}

async function dbgBoardCmd(cmd) {
  const res = await api.mcuDebug({ device: dbgDev(), cmd });
  if (!res.ok) $('#dbg-status').textContent = '✗ ' + res.error;
  return res.ok;
}

async function dbgBoardStep() {
  await dbgEndPoll();
  if (dbg.boardBusy) return;
  dbg.boardBusy = true;
  try {
    if (!await dbgBoardCmd(DBG_CMD.STEP)) return;
    dbg.boardHalted = true;
    await dbgBoardDump();
  } finally { dbg.boardBusy = false; }
}

async function dbgBoardRun() {
  await dbgEndPoll();
  if (dbg.boardBusy) return;
  dbg.boardBusy = true;
  try {
    // Breakpoints in die Hardware laden: alle löschen, dann die gesetzten (max. 8).
    await api.mcuDebug({ device: dbgDev(), cmd: DBG_CMD.BPCLR });
    const addrs = [];
    dbg.bp.forEach((line) => {
      const a = dbg.lineToAddr ? dbg.lineToAddr[line] : null;
      if (a != null && addrs.indexOf(a) < 0) addrs.push(a);
    });
    for (const a of addrs.slice(0, 8)) {
      await api.mcuDebug({ device: dbgDev(), cmd: DBG_CMD.BPSET, arg: a });
    }
    if (!await dbgBoardCmd(DBG_CMD.RUN)) return;
    dbg.boardHalted = false;
    dbgRenderState();
    $('#dbg-status').textContent = `Board ${dbg.mcu.toUpperCase()} · läuft` +
      (addrs.length ? ` · ${addrs.length} Breakpoint(s)` : '');
  } finally { dbg.boardBusy = false; }
  // Mit Breakpoints: zyklisch pollen, bis der Core selbst anhält.
  if (dbg.bp.size > 0) dbgStartPoll();
}

async function dbgBoardPause() {
  await dbgEndPoll();
  if (dbg.boardBusy) return;
  dbg.boardBusy = true;
  try {
    if (!await dbgBoardCmd(DBG_CMD.HALT)) return;
    dbg.boardHalted = true;
    await dbgBoardDump();
  } finally { dbg.boardBusy = false; }
}

// ---- Breakpoint-Polling im Board-Modus ----
// Der Core hält bei PC==Breakpoint selbst an; der Host erkennt das über das
// halted-Bit im DUMP. boardBusy dient als gemeinsame Sperre, damit nie zwei
// cat-Leser gleichzeitig auf dem Port liegen.
function dbgStartPoll() {
  dbgStopPoll();
  dbg.boardPoll = setInterval(async () => {
    if (dbg.boardBusy) return;
    dbg.boardBusy = true;
    try {
      const readLen = dbg.bits === 16 ? 37 : 20;
      const res = await api.mcuDebug({ device: dbgDev(), cmd: DBG_CMD.DUMP, readLen, timeoutMs: 400 });
      if (res.ok) {
        const st = dbgParseDump(res.data, dbg.bits);
        if (st) {
          dbg.boardState = st; dbg.boardHalted = st.halted;
          dbgHighlight(); dbgRenderState();
          if (st.halted) {
            dbgStopPoll();
            $('#dbg-status').textContent = `Board ${dbg.mcu.toUpperCase()} · Breakpoint erreicht (PC ${st.pc})`;
          }
        }
      }
    } finally { dbg.boardBusy = false; }
  }, 300);
}
function dbgStopPoll() {
  if (dbg.boardPoll) { clearInterval(dbg.boardPoll); dbg.boardPoll = null; }
}
// Polling beenden und auf einen evtl. laufenden Poll-Dump warten (Port freigeben).
async function dbgEndPoll() {
  dbgStopPoll();
  for (let i = 0; i < 12 && dbg.boardBusy; i++) await new Promise((r) => setTimeout(r, 40));
}

if ($('#dbg-load')) {
  $('#dbg-load').onclick = dbgLoad;
  $('#dbg-step').onclick = dbgStep;
  $('#dbg-run').onclick = dbgRun;
  $('#dbg-pause').onclick = dbgPause;
  const dbgResetView = (msg) => {
    dbg.sim = null; dbg.boardState = null; $('#dbg-code').innerHTML = '';
    $('#dbg-regs').innerHTML = ''; $('#dbg-dmem').innerHTML = ''; $('#dbg-io').innerHTML = '';
    $('#dbg-status').textContent = msg;
  };
  if ($('#dbg-mcu')) $('#dbg-mcu').onchange = () => {
    dbgStopPoll(); dbgPause(); dbgResetView('MCU gewechselt – „Laden/Reset" klicken');
  };
  if ($('#dbg-src')) $('#dbg-src').onchange = () => {
    dbgStopPoll(); dbgPause();
    dbgResetView((dbgSrcMode() === 'c' ? 'C-Code' : 'Assembler') + ' gewählt – „Laden/Reset" klicken');
  };
  if ($('#dbg-mode')) $('#dbg-mode').onchange = () => {
    dbgStopPoll();
    dbg.mode = $('#dbg-mode').value;
    const board = dbg.mode === 'board';
    if ($('#dbg-devwrap')) $('#dbg-devwrap').style.display = board ? '' : 'none';
    if ($('#dbg-hint')) $('#dbg-hint').textContent = board
      ? 'Board-Modus: Programm per UART laden, echter Chip Schritt für Schritt. Breakpoints (Klick auf Zeilennummer) werden in die Hardware geladen – „Laufen" hält am Breakpoint an.'
      : 'Klick auf eine Zeilennummer = Breakpoint. Taster unten umschaltbar.';
    dbg.running = false; if (dbg.timer) { clearInterval(dbg.timer); dbg.timer = null; }
    dbgResetView(board ? 'Board-Modus – „Laden/Reset" lädt das Programm auf den Chip' : 'Simulator – „Laden/Reset" klicken');
  };
}

// ---------------------------------------------------------------- C-Compiler
if ($('#cc-src')) {
  $('#cc-src').value = Pcc.EXAMPLES[0].code;
  const ccSel = $('#cc-example');
  Pcc.EXAMPLES.forEach((ex) => {
    const o = document.createElement('option');
    o.value = ex.id; o.textContent = ex.name; ccSel.appendChild(o);
  });
  ccSel.onchange = () => {
    const ex = Pcc.EXAMPLES.find((e) => e.id === ccSel.value);
    if (ex) { $('#cc-src').value = ex.code; $('#cc-asm-out').value = ''; }
  };
  const ccBits = () => (Number($('#cc-target').value) === 16 ? 16 : 8);
  const ccCompile = () => {
    const r = Pcc.compile($('#cc-src').value, { bits: ccBits() });
    const st = $('#cc-status');
    if (r.ok) { $('#cc-asm-out').value = r.asm; st.textContent = `✓ übersetzt (${ccBits()}-Bit)`; return r.asm; }
    st.textContent = '✗ ' + r.error; return null;
  };
  $('#btn-cc-compile').onclick = ccCompile;
  $('#btn-cc-dbg').onclick = () => {
    const asm = $('#cc-asm-out').value.trim() || ccCompile();
    if (!asm) return;
    if (ccBits() === 16) { $('#pic16-src').value = asm; if ($('#dbg-mcu')) $('#dbg-mcu').value = 'pic16'; }
    else { $('#pic8-src').value = asm; if ($('#dbg-mcu')) $('#dbg-mcu').value = 'pic8'; }
    showTab('pdbg'); dbgLoad();
  };
  $('#btn-cc-asm').onclick = () => {
    const asm = $('#cc-asm-out').value.trim() || ccCompile();
    if (!asm) return;
    if (ccBits() === 16) { $('#pic16-src').value = asm; $('#pic16-hex').value = ''; showTab('mcu16'); }
    else { $('#pic8-src').value = asm; $('#pic8-hex').value = ''; showTab('mcu'); }
  };
}

// ---------------------------------------------------------------- MCU-Firmware (separat vom IDE-Projekt)
function wireFirmware(mcu, srcId, hexId, verId, assembleFn) {
  const saveBtn = $(`#btn-${mcu}-fw-save`), loadBtn = $(`#btn-${mcu}-fw-load`);
  if (!saveBtn || !api.firmwareSave) return;
  const status = (msg) => { const s = $(`#${mcu}-status`); if (s) s.textContent = msg; };
  saveBtn.onclick = async () => {
    const hex = $(hexId).value.trim() || assembleFn() || '';
    const payload = { mcu, version: $(verId).value.trim() || '1.0.0', source: $(srcId).value, hex };
    const r = await api.firmwareSave(payload);
    if (r && r.ok) status(`✓ Firmware gespeichert: ${r.path}`);
    else if (r && r.canceled) status('Speichern abgebrochen.');
    else status('✗ ' + ((r && r.error) || 'Fehler beim Speichern'));
  };
  loadBtn.onclick = async () => {
    const r = await api.firmwareLoad();
    if (!r || r.canceled) return;
    if (!r.ok) { status('✗ ' + (r.error || 'Fehler beim Laden')); return; }
    const d = r.data || {};
    if (d.mcu && d.mcu !== mcu) { status(`✗ Firmware ist für ${String(d.mcu).toUpperCase()}, dieser Tab ist ${mcu.toUpperCase()}.`); return; }
    if (d.source != null) $(srcId).value = d.source;
    if (d.hex != null) $(hexId).value = d.hex;
    if (d.version != null) $(verId).value = d.version;
    status(`✓ Firmware geladen (v${d.version || '?'}).`);
  };
}
wireFirmware('pic8', '#pic8-src', '#pic8-hex', '#pic8-fwver', () => pic8Assemble());
wireFirmware('pic16', '#pic16-src', '#pic16-hex', '#pic16-fwver', () => pic16Assemble());

// ---------------------------------------------------------------- Programmer
$('#btn-detect').onclick = async () => { showTab('console'); await api.detectBoard(); };
$('#btn-open-build').onclick = () => { if (api.openBuildFolder) api.openBuildFolder(); };
$('#btn-prog-sram').onclick = () => doFlash('sram');
$('#btn-prog-rom').onclick = () => doFlash('flash');

// ---------------------------------------------------------------- Linux
if ($('#btn-linux-kernel')) {
  const linuxRun = async (label, fn, okMsg) => {
    showTab('console');
    logLine(`\n──────── ${label} ────────\n`);
    const r = await fn();
    logLine(r && r.ok ? `\n✓ ${okMsg}\n` : `\n✗ Fehlgeschlagen: ${(r && r.error) || 'unbekannt'}\n`);
  };
  $('#btn-linux-kernel').onclick = () =>
    linuxRun('Linux-Kernel bauen (Image)', () => api.linuxBuildKernel(), 'Kernel-Image gebaut.');
  $('#btn-linux-bitstream').onclick = () =>
    linuxRun('Linux-Bitstream bauen (sd_linux.fs)', () => api.linuxBuildBitstream(), 'sd_linux.fs gebaut.');
  $('#btn-linux-flash-sram').onclick = () =>
    linuxRun('Linux-Bitstream → SRAM', () => api.linuxFlash({ mode: 'sram' }), 'Board programmiert (SRAM).');
  $('#btn-linux-flash-rom').onclick = () =>
    linuxRun('Linux-Bitstream → SPI-Flash', () => api.linuxFlash({ mode: 'flash' }), 'Board programmiert (SPI-Flash).');
  $('#btn-linux-deploy').onclick = () =>
    linuxRun('Kartenfrei deployen (Image → Board)', () => api.linuxDeploy({ port: $('#linux-port').value }), 'Deploy fertig, Board bootet das neue Image.');
}

// ---------------------------------------------------------------- Seriell-Monitor
const serialOut = $('#serial-out');
async function refreshSerial() {
  const devs = await api.listSerial();
  const opts = devs.length
    ? devs.map((d) => `<option>${d}</option>`).join('')
    : '<option value="">(kein Gerät gefunden)</option>';
  $('#serial-dev').innerHTML = opts;
  const pdev = $('#pic16-dev');
  if (pdev) pdev.innerHTML = opts;
}
$('#serial-refresh').onclick = refreshSerial;
$('#serial-clear').onclick = () => { serialOut.textContent = ''; };
$('#serial-connect').onclick = async () => {
  if (serialConnected) {
    await api.stopSerial();
    return;
  }
  const device = $('#serial-dev').value;
  if (!device) return;
  const baud = Number($('#serial-baud').value) || 115200;
  await api.startSerial({ device, baud });
  serialConnected = true;
  $('#serial-connect').textContent = 'Trennen';
};
const lxconOut = $('#lxcon-out');
let lxconConnected = false;
api.onSerial((d) => {
  serialOut.textContent += d; serialOut.scrollTop = serialOut.scrollHeight;
  if (lxconOut) { lxconOut.textContent += d; lxconOut.scrollTop = lxconOut.scrollHeight; }
});
api.onSerialEnd(() => {
  serialConnected = false; $('#serial-connect').textContent = 'Verbinden';
  lxconConnected = false; if ($('#lxcon-connect')) $('#lxcon-connect').textContent = 'Verbinden';
});

// ----------------------------------------------- Serielle Linux-Konsole (interaktiv + loslösbar)
if ($('#lxcon-connect')) {
  const lxSend = () => {
    const tail = $('#lxcon-cr').checked ? '\r' : '';
    api.serialSend($('#lxcon-in').value + tail);
    $('#lxcon-in').value = '';
  };
  $('#lxcon-connect').onclick = async () => {
    if (lxconConnected || serialConnected) { await api.stopSerial(); return; }
    const device = $('#lxcon-port').value.trim();
    if (!device) return;
    const baud = Number($('#lxcon-baud').value) || 1000000;
    await api.startSerial({ device, baud });
    lxconConnected = true;
    $('#lxcon-connect').textContent = 'Trennen';
  };
  $('#lxcon-clear').onclick = () => { if (lxconOut) lxconOut.textContent = ''; };
  $('#lxcon-send').onclick = lxSend;
  $('#lxcon-in').addEventListener('keydown', (e) => { if (e.key === 'Enter') { e.preventDefault(); lxSend(); } });
  $('#lxcon-detach').onclick = () => {
    if (!api.detachConsole) return;
    api.detachConsole({ port: $('#lxcon-port').value.trim(), baud: Number($('#lxcon-baud').value) || 1000000 });
  };
}

// ----------------------------------------------- Emulator-Datenspeicher (seriell)
let storageFile = null; // { path, name, size }
const storageStatus = $('#storage-status');
if ($('#storage-file')) {
  $('#storage-file').onclick = async () => {
    const r = await api.pickStorageFile();
    if (!r || !r.ok) return;
    storageFile = r;
    $('#storage-filename').textContent = `${r.name} (${r.size} Byte)`;
    $('#storage-filename').className = '';
  };
  const storageTarget = $('#storage-target');
  storageTarget.onchange = () => {
    $('#storage-namewrap').style.display = storageTarget.value === 'sd' ? '' : 'none';
  };
  $('#storage-send').onclick = async () => {
    if (!storageFile) { storageStatus.textContent = 'Erst eine Datei wählen.'; return; }
    const device = $('#serial-dev').value;
    if (!device) { storageStatus.textContent = 'Keine serielle Schnittstelle gewählt.'; return; }
    const baud = Number($('#serial-baud').value) || 115200;
    const waitReady = $('#storage-wait').checked;
    const mode = storageTarget.value;
    const sdName = $('#storage-sdname').value;
    // Monitor belegt den Port – vor dem Upload trennen.
    if (serialConnected) { await api.stopSerial(); }
    storageStatus.textContent = 'Sende …';
    showTab('console');
    const res = await api.storageUpload({ device, baud, filePath: storageFile.path, waitReady, mode, sdName });
    storageStatus.textContent = res.ok
      ? `✓ ${res.bytes} Byte ${mode === 'sd' ? 'auf SD-Karte' : 'übertragen'}.`
      : `✗ ${res.error}`;
  };
}

// ---------------------------------------------------------------- Toolchain-Status
async function detectToolchain() {
  const info = await api.detectToolchain();
  const el = $('#toolchain-status');
  const miss = Object.keys(info.tools).filter((t) => !info.tools[t]);
  if (info.ok) {
    el.textContent = 'Toolchain: OK' + (info.simOk ? ' + Sim' : ' (ohne Sim)');
    el.className = 'tc ok';
  } else {
    el.textContent = 'Toolchain: fehlt (' + miss.join(', ') + ')';
    el.className = 'tc bad';
  }
  el.title = 'Gesucht in:\n' + (info.searched || []).join('\n');

  const sbtc = $('#sb-tc');
  sbtc.textContent = info.ok ? 'Toolchain: OK' : 'Toolchain: fehlt';
  sbtc.className = info.ok ? 'ok' : 'bad';

  const rv = $('#riscv-status');
  if (info.riscv) rv.textContent = '✓ riscv-gcc: ' + info.riscv.prefix + 'gcc';
  else rv.textContent = '⚠ keine riscv-gcc Toolchain – Firmware-Hex kann eingefügt werden';
}
$('#btn-toolchain').onclick = async () => {
  const info = await api.setToolchainPath();
  if (info) await detectToolchain();
};

// ---------------------------------------------------------------- Board-Info
$('#board-info').innerHTML =
  `${Blocks.BOARD.name}<br>Takt-Pin: ${Blocks.BOARD.clockPin}<br>` +
  `LEDs: ${Blocks.BOARD.ledPins.join(', ')}<br>Taster: ${Blocks.BOARD.buttonPins.join(', ')}`;

// ---------------------------------------------------------------- Dock-Höhe per Splitter
(function initDockResizer() {
  const resizer = $('#dock-resizer');
  const dock = $('#dock');
  const center = $('#center');
  if (!resizer || !dock || !center) return;
  let startY = 0, startH = 0, dragging = false;
  resizer.addEventListener('mousedown', (e) => {
    dragging = true;
    startY = e.clientY;
    startH = dock.offsetHeight;
    resizer.classList.add('active');
    document.body.style.userSelect = 'none';
    e.preventDefault();
  });
  window.addEventListener('mousemove', (e) => {
    if (!dragging) return;
    let h = startH - (e.clientY - startY);          // nach oben ziehen = höher
    const max = Math.max(80, center.clientHeight - 140);
    h = Math.max(60, Math.min(h, max));
    dock.style.height = h + 'px';
  });
  window.addEventListener('mouseup', () => {
    if (!dragging) return;
    dragging = false;
    resizer.classList.remove('active');
    document.body.style.userSelect = '';
    saveUI();
  });
})();

// ---------------------------------------------------------------- UI-Zustand merken
function saveUI() {
  try {
    localStorage.setItem('nanosipeed_ui', JSON.stringify({
      dockHeight: $('#dock').offsetHeight,
      zoom: editor.getZoom(),
    }));
  } catch (_) { /* egal */ }
}
function loadUI() {
  try {
    const ui = JSON.parse(localStorage.getItem('nanosipeed_ui') || '{}');
    if (ui.dockHeight) $('#dock').style.height = ui.dockHeight + 'px';
    if (ui.zoom) { editor.setZoom(ui.zoom); updateZoomLabel(); }
  } catch (_) { /* egal */ }
}

// ---------------------------------------------------------------- Eigene Makros
function renderMacroList() {
  const el = $('#macro-list');
  const items = Macros.getList();
  if (!items.length) { el.innerHTML = '<p class="muted">Noch keine eigenen Makros.</p>'; return; }
  el.innerHTML = '';
  items.forEach((m) => {
    const row = document.createElement('div');
    row.className = 'macro-item';
    const ports = m.ports.map((p) => p.name + (p.dir === 'out' ? '→' : '')).join(', ');
    const span = document.createElement('span');
    span.innerHTML = `<b>${m.name}</b> <span class="muted">(${ports})</span>`;
    const del = document.createElement('button');
    del.textContent = '×';
    del.title = 'Makro löschen';
    del.onclick = () => {
      const type = Macros.typeOf(m.name);
      Macros.remove(m.name);
      const st = editor.getState();
      st.blocks = st.blocks.filter((b) => b.type !== type);
      st.wires = st.wires.filter((wr) =>
        st.blocks.find((b) => b.id === wr.from.block) && st.blocks.find((b) => b.id === wr.to.block));
      editor.setState(st);
      buildPalette();
      renderMacroList();
    };
    row.appendChild(span);
    row.appendChild(del);
    el.appendChild(row);
  });
}
$('#macro-template').onclick = () => { $('#macro-src').value = Macros.template(); };
$('#macro-save').onclick = () => {
  const res = Macros.add($('#macro-src').value);
  const st = $('#macro-status');
  if (res.ok) {
    st.textContent = `✓ „${res.name}“ gespeichert – Ports: ${res.ports.map((p) => p.name + '(' + p.dir + ')').join(', ')}`;
    buildPalette();
    renderMacroList();
  } else {
    st.textContent = '✗ ' + res.error;
  }
};

// ---------------------------------------------------------------- Board / Pinout
Pinout.renderPinout($('#pinout'));

// ---------------------------------------------------------------- Canvas-Zoom & Schwenken
const canvasWrap = $('#canvas-wrap');
function updateZoomLabel() { $('#cz-label').textContent = Math.round(editor.getZoom() * 100) + ' %'; updateStatus(); saveUI(); }
// Zoom um einen festen Punkt (px,py = Pixel relativ zum Canvas-Fenster): der
// Punkt unter dem Cursor bleibt an Ort und Stelle (Zoommittelpunkt = Cursor).
function zoomAtPoint(factor, px, py) {
  const old = editor.getZoom();
  const cx = canvasWrap.scrollLeft + px, cy = canvasWrap.scrollTop + py;
  const nz = editor.zoomBy(factor);
  const k = nz / old;
  if (k !== 1) {
    canvasWrap.scrollLeft = cx * k - px;
    canvasWrap.scrollTop = cy * k - py;
  }
  updateZoomLabel();
}
function zoomAtCenter(factor) { zoomAtPoint(factor, canvasWrap.clientWidth / 2, canvasWrap.clientHeight / 2); }
$('#cz-in').onclick = () => zoomAtCenter(1.2);
$('#cz-out').onclick = () => zoomAtCenter(1 / 1.2);
$('#cz-fit').onclick = () => { editor.setZoom(1); updateZoomLabel(); canvasWrap.scrollTo(0, 0); };
// Mausrad über der Zeichenfläche zoomt auf den Mauszeiger.
// Umschalt (Shift) + Mausrad bzw. die Scrollleisten/mittlere Maustaste zum Schwenken.
canvasWrap.addEventListener('wheel', (e) => {
  if (e.shiftKey) return;              // Shift+Rad = normal scrollen
  e.preventDefault();
  const rect = canvasWrap.getBoundingClientRect();
  zoomAtPoint(e.deltaY < 0 ? 1.1 : 1 / 1.1, e.clientX - rect.left, e.clientY - rect.top);
}, { passive: false });
// Schwenken mit mittlerer Maustaste
let panning = null;
canvasWrap.addEventListener('mousedown', (e) => {
  if (e.button !== 1) return;
  e.preventDefault();
  panning = { x: e.clientX, y: e.clientY, sl: canvasWrap.scrollLeft, st: canvasWrap.scrollTop };
});
window.addEventListener('mousemove', (e) => {
  if (!panning) return;
  canvasWrap.scrollLeft = panning.sl - (e.clientX - panning.x);
  canvasWrap.scrollTop = panning.st - (e.clientY - panning.y);
});
window.addEventListener('mouseup', () => { panning = null; });

// ---------------------------------------------------------------- Start
Macros.loadAll();      // eigene Makros registrieren, bevor die Palette gebaut wird
renderMacroList();
buildPalette();
editor.setState(Project.exampleBlinky());
loadUI();               // Dock-Höhe & Zoom aus letzter Sitzung wiederherstellen
refreshSerial();
detectToolchain();

// IDE-Softwareversion in der Kopfzeile anzeigen
if (api.appVersion) {
  api.appVersion().then((v) => { const el = $('#app-version'); if (el && v) el.textContent = 'v' + v; }).catch(() => {});
}
