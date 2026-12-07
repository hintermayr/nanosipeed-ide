'use strict';

const { spawn } = require('child_process');
const fs = require('fs');
const path = require('path');

// ---- Tang Nano 20K / GW2AR-18C device parameters ----------------------------
const DEVICE = 'GW2AR-LV18QN88C8/I7'; // nextpnr-himbaechel --device
const FAMILY = 'GW2A-18C';            // nextpnr --vopt family=, gowin_pack -d
const BOARD = 'tangnano20k';          // openFPGALoader -b

// The tools the IDE needs, in pipeline order.
// (Aktuelle Apicula nutzt das Himbächel-Backend statt des alten nextpnr-gowin.)
const TOOLS = ['yosys', 'nextpnr-himbaechel', 'gowin_pack', 'openFPGALoader'];
// Optional tools for simulation.
const SIM_TOOLS = ['iverilog', 'vvp'];

/**
 * Build the list of directories to search for the toolchain binaries:
 * the user-configured folder first, then everything on PATH.
 */
function searchDirs(toolchainPath) {
  const dirs = [];
  if (toolchainPath) {
    dirs.push(toolchainPath);
    // oss-cad-suite stores binaries under /bin
    dirs.push(path.join(toolchainPath, 'bin'));
  }
  (process.env.PATH || '').split(path.delimiter).forEach((d) => {
    if (d) dirs.push(d);
  });
  return dirs;
}

function findTool(name, toolchainPath) {
  for (const dir of searchDirs(toolchainPath)) {
    const candidate = path.join(dir, name);
    try {
      fs.accessSync(candidate, fs.constants.X_OK);
      return candidate;
    } catch (_) {
      /* keep looking */
    }
  }
  return null;
}

/** Returns { yosys: '/path' | null, ... , ok: bool }. */
function detect(toolchainPath) {
  const result = {};
  let ok = true;
  for (const t of TOOLS) {
    const p = findTool(t, toolchainPath);
    result[t] = p;
    if (!p) ok = false;
  }
  const sim = {};
  let simOk = true;
  for (const t of SIM_TOOLS) {
    const p = findTool(t, toolchainPath);
    sim[t] = p;
    if (!p) simOk = false;
  }
  const riscv = detectRiscv(toolchainPath);
  return { tools: result, ok, sim, simOk, riscv, searched: searchDirs(toolchainPath) };
}

// Gängige Präfixe einer RISC-V-GCC-Toolchain.
const RISCV_PREFIXES = [
  'riscv64-unknown-elf-',
  'riscv32-unknown-elf-',
  'riscv-none-elf-',
  'riscv64-elf-',
  'riscv32-elf-',
  'riscv64-linux-gnu-',
];

function detectRiscv(toolchainPath) {
  for (const pre of RISCV_PREFIXES) {
    const gcc = findTool(pre + 'gcc', toolchainPath);
    if (gcc) return { prefix: pre, gcc };
  }
  return null;
}

/** Environment with the configured toolchain folder prepended to PATH. */
function buildEnv(toolchainPath) {
  const env = Object.assign({}, process.env);
  const extra = [];
  if (toolchainPath) {
    extra.push(path.join(toolchainPath, 'bin'));
    extra.push(toolchainPath);
  }
  env.PATH = extra.concat(env.PATH || '').join(path.delimiter);
  return env;
}

/**
 * Spawn a process, stream its output line-wise through `log`, resolve with the
 * exit code. Rejects only on spawn error (e.g. binary not found).
 */
function run(cmd, args, opts, log) {
  return new Promise((resolve, reject) => {
    log(`\n$ ${cmd} ${args.join(' ')}\n`);
    const child = spawn(cmd, args, opts);
    child.stdout.on('data', (d) => log(d.toString()));
    child.stderr.on('data', (d) => log(d.toString()));
    child.on('error', (err) => reject(err));
    child.on('close', (code) => resolve(code));
  });
}

/**
 * Full synthesis pipeline. Writes the Verilog sources + top.cst into `dir`,
 * then runs yosys -> nextpnr-himbaechel -> gowin_pack.
 *
 * files : [{ name, content }]  Verilog-Quellen (werden synthetisiert)
 * extra : [{ name, content }]  Zusatzdateien (z. B. firmware.hex, nur geschrieben)
 * top   : Name des Top-Moduls
 * Returns the path to the .fs bitstream.
 */
async function build({ dir, files, extra = [], top = 'top', cst, toolchainPath }, log) {
  fs.mkdirSync(dir, { recursive: true });
  const srcNames = [];
  files.forEach((f) => {
    fs.writeFileSync(path.join(dir, f.name), f.content);
    srcNames.push(f.name);
  });
  extra.forEach((f) => fs.writeFileSync(path.join(dir, f.name), f.content));

  const cstFile = path.join(dir, 'top.cst');
  const jsonFile = path.join(dir, 'top.json');
  const pnrFile = path.join(dir, 'top_pnr.json');
  const fsFile = path.join(dir, 'top.fs');
  fs.writeFileSync(cstFile, cst);

  const env = buildEnv(toolchainPath);
  const opts = { cwd: dir, env };

  const readCmds = srcNames.map((n) => `read_verilog ${n}`).join('; ');

  log('=== 1/3  Synthese (yosys) ===\n');
  let code = await run(
    'yosys',
    ['-p', `${readCmds}; synth_gowin -top ${top} -json ${jsonFile}`],
    opts,
    log
  );
  if (code !== 0) throw new Error(`yosys endete mit Code ${code}`);

  log('\n=== 2/3  Place & Route (nextpnr-himbaechel) ===\n');
  code = await run(
    'nextpnr-himbaechel',
    [
      '--json', jsonFile,
      '--write', pnrFile,
      '--device', DEVICE,
      '--vopt', `family=${FAMILY}`,
      '--vopt', `cst=${cstFile}`,
    ],
    opts,
    log
  );
  if (code !== 0) throw new Error(`nextpnr-himbaechel endete mit Code ${code}`);

  log('\n=== 3/3  Bitstream packen (gowin_pack) ===\n');
  code = await run(
    'gowin_pack',
    ['-d', FAMILY, '-o', fsFile, pnrFile],
    opts,
    log
  );
  if (code !== 0) throw new Error(`gowin_pack endete mit Code ${code}`);

  log(`\n✓ Bitstream erzeugt: ${fsFile}\n`);
  return fsFile;
}

/** Wie run(), sammelt zusätzlich stdout+stderr und liefert { code, out }. */
function runCapture(cmd, args, opts, log) {
  return new Promise((resolve, reject) => {
    log(`\n$ ${cmd} ${args.join(' ')}\n`);
    const child = spawn(cmd, args, opts);
    let out = '';
    child.stdout.on('data', (d) => { out += d.toString(); log(d.toString()); });
    child.stderr.on('data', (d) => { out += d.toString(); log(d.toString()); });
    child.on('error', (err) => reject(err));
    child.on('close', (code) => resolve({ code, out }));
  });
}

function parseYosysCells(text) {
  // yosys-Zellstatistik. Format: „<Anzahl> cells" leitet den Block ein,
  // danach Zeilen „   <Anzahl>   <Zellname>".
  const cells = {};
  const lines = text.split('\n');
  let inStat = false;
  for (const ln of lines) {
    if (/^\s*\d+\s+cells\s*$/.test(ln)) { inStat = true; continue; }
    if (inStat) {
      const m = ln.match(/^\s+(\d+)\s+([A-Za-z][\w$]*)\s*$/);
      if (m && m[2] !== 'submodules') cells[m[2]] = parseInt(m[1], 10);
      else if (ln.trim() === '') inStat = false;
    }
  }
  return cells;
}

function parseNextpnr(text) {
  const util = [];
  const fmax = [];
  for (const ln of text.split('\n')) {
    let m = ln.match(/^\s*(?:Info:)?\s*([A-Z][\w]+):\s+(\d+)\/\s*(\d+)\s+(\d+)%/);
    if (m) util.push({ name: m[1], used: +m[2], total: +m[3], pct: +m[4] });
    m = ln.match(/Max frequency for clock '([^']+)':\s+([\d.]+)\s+MHz\s+\((PASS|FAIL) at ([\d.]+) MHz\)/);
    if (m) {
      const clk = m[1].replace(/_(IBUF|OBUF|BUFG|BUF).*$/, '');
      fmax.push({ clk, mhz: parseFloat(m[2]), pass: m[3] === 'PASS', target: parseFloat(m[4]) });
    }
  }
  // doppelte fmax-Einträge (nextpnr gibt pro Pass einen aus) auf den letzten je Takt reduzieren
  const last = {};
  fmax.forEach((f) => { last[f.clk] = f; });
  return { util, fmax: Object.values(last) };
}

/**
 * Logikoptimierung + Laufzeitanalyse: synthetisiert und platziert das Design,
 * parst yosys-Zellstatistik, Ressourcen-Auslastung und maximale Taktfrequenz.
 * Baut kein Bitstream. Liefert { ok, cells, util, fmax }.
 */
async function analyze({ dir, files, extra = [], top = 'top', cst, toolchainPath }, log) {
  fs.mkdirSync(dir, { recursive: true });
  const srcNames = [];
  files.forEach((f) => { fs.writeFileSync(path.join(dir, f.name), f.content); srcNames.push(f.name); });
  extra.forEach((f) => fs.writeFileSync(path.join(dir, f.name), f.content));
  const cstFile = path.join(dir, 'top.cst');
  const jsonFile = path.join(dir, 'top.json');
  const pnrFile = path.join(dir, 'top_pnr.json');
  fs.writeFileSync(cstFile, cst);
  const env = buildEnv(toolchainPath);
  const opts = { cwd: dir, env };
  const readCmds = srcNames.map((n) => `read_verilog ${n}`).join('; ');

  log('=== Logikoptimierung (yosys synth + stat) ===\n');
  const ys = await runCapture('yosys',
    ['-p', `${readCmds}; synth_gowin -top ${top} -json ${jsonFile}; stat`], opts, log);
  if (ys.code !== 0) throw new Error(`yosys endete mit Code ${ys.code}`);

  log('\n=== Laufzeitanalyse (nextpnr Place & Route, Timing) ===\n');
  const pnr = await runCapture('nextpnr-himbaechel',
    ['--json', jsonFile, '--write', pnrFile, '--device', DEVICE,
     '--vopt', `family=${FAMILY}`, '--vopt', `cst=${cstFile}`], opts, log);
  if (pnr.code !== 0) throw new Error(`nextpnr-himbaechel endete mit Code ${pnr.code}`);

  const cells = parseYosysCells(ys.out);
  const { util, fmax } = parseNextpnr(pnr.out);
  log('\n✓ Analyse abgeschlossen.\n');
  return { ok: true, cells, util, fmax };
}

/**
 * Führt ein Shell-Skript (bash) im angegebenen Arbeitsverzeichnis aus und streamt
 * die Ausgabe live ins Log. Für den Linux-Baukasten (build-kernel.sh,
 * build_sd_linux.sh, deploy.sh). Setzt TC = Verzeichnis mit yosys/openFPGALoader
 * aus dem konfigurierten Toolchain-Pfad, damit die Skripte ihre Werkzeuge finden
 * (sie nutzen intern $TC/yosys usw.; ohne Angabe greift ihr Default ~/oss-cad-suite/bin).
 */
async function runScript({ script, args = [], cwd, toolchainPath }, log) {
  if (!fs.existsSync(script)) {
    throw new Error(`Skript nicht gefunden: ${script}`);
  }
  const env = buildEnv(toolchainPath);
  if (toolchainPath) {
    env.TC = fs.existsSync(path.join(toolchainPath, 'bin', 'yosys'))
      ? path.join(toolchainPath, 'bin')
      : toolchainPath;
  }
  const code = await run('bash', [script, ...args], { cwd, env }, log);
  if (code !== 0) throw new Error(`${path.basename(script)} endete mit Code ${code}`);
  return true;
}

/**
 * Flash with openFPGALoader. mode 'sram' = volatile (bis zum Ausschalten),
 * mode 'flash' = dauerhaft im SPI-Flash.
 */
async function flash({ fsFile, mode, toolchainPath }, log) {
  if (!fs.existsSync(fsFile)) {
    throw new Error('Kein Bitstream vorhanden – bitte zuerst "Bauen".');
  }
  const env = buildEnv(toolchainPath);
  const args = ['-b', BOARD];
  if (mode === 'flash') args.push('-f');
  args.push(fsFile);
  log(`=== Flashen (${mode === 'flash' ? 'SPI-Flash, dauerhaft' : 'SRAM, flüchtig'}) ===\n`);
  const code = await run('openFPGALoader', args, { env }, log);
  if (code !== 0) throw new Error(`openFPGALoader endete mit Code ${code}`);
  log('\n✓ Board programmiert.\n');
  return true;
}

/**
 * Simulation mit Icarus Verilog: compiliert top.v + tb.v, führt vvp aus und
 * liefert den Inhalt der erzeugten sim.vcd zurück.
 */
async function simulate({ dir, verilog, testbench, toolchainPath }, log) {
  fs.mkdirSync(dir, { recursive: true });
  const vFile = path.join(dir, 'top.v');
  const tbFile = path.join(dir, 'tb.v');
  const outFile = path.join(dir, 'sim.out');
  const vcdFile = path.join(dir, 'sim.vcd');
  fs.writeFileSync(vFile, verilog);
  fs.writeFileSync(tbFile, testbench);
  try { fs.unlinkSync(vcdFile); } catch (_) {}

  const env = buildEnv(toolchainPath);
  const opts = { cwd: dir, env };

  log('=== Simulation: compilieren (iverilog) ===\n');
  let code = await run('iverilog', ['-g2012', '-o', outFile, tbFile, vFile], opts, log);
  if (code !== 0) throw new Error(`iverilog endete mit Code ${code}`);

  log('\n=== Simulation: ausführen (vvp) ===\n');
  code = await run('vvp', [outFile], opts, log);
  if (code !== 0) throw new Error(`vvp endete mit Code ${code}`);

  if (!fs.existsSync(vcdFile)) throw new Error('Keine sim.vcd erzeugt.');
  log('\n✓ Simulation fertig.\n');
  return fs.readFileSync(vcdFile, 'utf8');
}

/**
 * Firmware bauen: start.S + firmware.c + sections.ld -> firmware.elf -> .bin,
 * dann nach wortweisem Hex ($readmemh-Format) wandeln. Gibt den Hex-Text zurück.
 */
async function buildFirmware({ dir, cSource, startS, linker, toolchainPath }, log) {
  const r = detectRiscv(toolchainPath);
  if (!r) {
    throw new Error(
      'Keine RISC-V-GCC-Toolchain gefunden (z. B. riscv64-unknown-elf-gcc). ' +
        'Alternativ fertigen Hex-Code in das Firmware-Feld einfügen.'
    );
  }
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(dir, 'start.S'), startS);
  fs.writeFileSync(path.join(dir, 'firmware.c'), cSource);
  fs.writeFileSync(path.join(dir, 'sections.ld'), linker);

  const env = buildEnv(toolchainPath);
  const opts = { cwd: dir, env };
  const gcc = r.prefix + 'gcc';
  const objcopy = r.prefix + 'objcopy';

  log(`=== Firmware compilieren (${gcc}) ===\n`);
  let code = await run(
    gcc,
    ['-march=rv32i', '-mabi=ilp32', '-Os', '-ffreestanding', '-nostdlib',
     '-nostartfiles', '-ffunction-sections', '-fdata-sections', '-Wl,--gc-sections',
     '-Wl,-T,sections.ld', '-o', 'firmware.elf', 'start.S', 'firmware.c'],
    opts, log
  );
  if (code !== 0) throw new Error(`gcc endete mit Code ${code}`);

  code = await run(objcopy, ['-O', 'binary', 'firmware.elf', 'firmware.bin'], opts, log);
  if (code !== 0) throw new Error(`objcopy endete mit Code ${code}`);

  const buf = fs.readFileSync(path.join(dir, 'firmware.bin'));
  let hex = '';
  for (let i = 0; i < buf.length; i += 4) {
    const w = ((buf[i] || 0) | ((buf[i + 1] || 0) << 8) |
      ((buf[i + 2] || 0) << 16) | ((buf[i + 3] || 0) << 24)) >>> 0;
    hex += w.toString(16).padStart(8, '0') + '\n';
  }
  fs.writeFileSync(path.join(dir, 'firmware.hex'), hex);
  log(`\n✓ Firmware: ${buf.length} Bytes, ${Math.ceil(buf.length / 4)} Wörter.\n`);
  return hex;
}

/**
 * Simulation mehrerer Verilog-Quellen (z. B. SoC = picorv32.v + soc.v + tb.v).
 * sources/extra: [{name, content}]. Liefert den VCD-Inhalt zurück.
 */
async function simulateFiles({ dir, sources, extra = [], toolchainPath }, log) {
  fs.mkdirSync(dir, { recursive: true });
  const names = [];
  sources.forEach((f) => { fs.writeFileSync(path.join(dir, f.name), f.content); names.push(f.name); });
  extra.forEach((f) => fs.writeFileSync(path.join(dir, f.name), f.content));
  const vcdFile = path.join(dir, 'sim.vcd');
  try { fs.unlinkSync(vcdFile); } catch (_) {}

  const env = buildEnv(toolchainPath);
  const opts = { cwd: dir, env };

  log('=== SoC-Simulation: compilieren (iverilog) ===\n');
  let code = await run('iverilog', ['-g2012', '-o', 'sim.out'].concat(names), opts, log);
  if (code !== 0) throw new Error(`iverilog endete mit Code ${code}`);

  log('\n=== SoC-Simulation: ausführen (vvp) ===\n');
  code = await run('vvp', ['sim.out'], opts, log);
  if (code !== 0) throw new Error(`vvp endete mit Code ${code}`);

  if (!fs.existsSync(vcdFile)) throw new Error('Keine sim.vcd erzeugt.');
  log('\n✓ SoC-Simulation fertig.\n');
  return fs.readFileSync(vcdFile, 'utf8');
}

/** Board über openFPGALoader erkennen. */
async function detectBoard({ toolchainPath }, log) {
  const env = buildEnv(toolchainPath);
  log('=== Board-Erkennung (openFPGALoader --detect) ===\n');
  const code = await run('openFPGALoader', ['-b', BOARD, '--detect'], { env }, log);
  return code === 0;
}

// ---- Seriell-Monitor (Linux, ohne native Abhängigkeiten) --------------------
let serialChild = null;

function listSerial() {
  const devs = [];
  try {
    for (const f of fs.readdirSync('/dev')) {
      if (/^ttyUSB\d+$/.test(f) || /^ttyACM\d+$/.test(f)) devs.push('/dev/' + f);
    }
  } catch (_) {}
  return devs.sort();
}

function startSerial({ device, baud }, onData, onEnd) {
  stopSerial();
  baud = baud || 115200;
  // stty konfiguriert die Schnittstelle. Ein cat liest das Gerät (RX -> stdout),
  // ein zweiter cat schreibt stdin (TX -> Gerät) – so wird die Konsole interaktiv.
  // detached:true legt eine eigene Prozessgruppe an (sauberes Beenden beider cats).
  serialChild = spawn('bash', ['-c',
    `stty -F ${device} ${baud} raw -echo -ixon -ixoff\n` +
    `cat ${device} & RXPID=$!\n` +
    `cat > ${device}\n` +
    `kill $RXPID 2>/dev/null`,
  ], { detached: true });
  serialChild.stdout.on('data', (d) => onData(d.toString()));
  serialChild.stderr.on('data', (d) => onData(d.toString()));
  serialChild.on('close', () => { serialChild = null; onEnd && onEnd(); });
  serialChild.on('error', (e) => { onData('Fehler: ' + e.message + '\n'); });
  return true;
}

// Bytes/Text an das offene serielle Gerät senden (interaktive Konsole).
function writeSerial(data) {
  if (serialChild && serialChild.stdin && serialChild.stdin.writable) {
    try { serialChild.stdin.write(data); return true; } catch (_) {}
  }
  return false;
}

function stopSerial() {
  if (serialChild) {
    try { process.kill(-serialChild.pid, 'SIGTERM'); }
    catch (_) { try { serialChild.kill('SIGTERM'); } catch (__) {} }
    serialChild = null;
  }
}

// ---- UART-Bootloader: Programm hochladen ------------------------------------
// Erwartet programHex (256 Wörter à 8 Hex-Ziffern). Sendet 0xA5,0x5A + 1024 Byte
// (je Wort 4 Byte, MSB zuerst) über die serielle Schnittstelle an den Bootloader.
// bytesPerWord: PIC16 = 4 (32-bit-Wörter), PIC8 = 2 (16-bit-Wörter). MSB zuerst.
// arm: stellt dem Datenstrom den Debug-Befehl 0xB7,0x05 (LOAD) voran, der den
//      Bootloader ohne Taster0 scharfschaltet und die CPU danach anhält.
function buildUploadBuffer(programHex, bytesPerWord = 4, arm = false) {
  const words = String(programHex || '')
    .split(/\s+/)
    .filter(Boolean)
    .map((w) => parseInt(w, 16) >>> 0);
  const bytes = [];
  if (arm) bytes.push(0xb7, 0x05);
  bytes.push(0xa5, 0x5a);
  for (let i = 0; i < 256; i++) {
    const w = i < words.length ? words[i] : 0;
    for (let b = bytesPerWord - 1; b >= 0; b--) bytes.push((w >>> (b * 8)) & 0xff);
  }
  return Buffer.from(bytes);
}

function uploadProgram({ device, programHex, mcu, arm }, log) {
  return new Promise((resolve, reject) => {
    if (!device) return reject(new Error('Keine serielle Schnittstelle gewählt.'));
    const bpw = mcu === 'pic8' ? 2 : 4;
    const buf = buildUploadBuffer(programHex, bpw, !!arm);
    log && log(`Upload: ${buf.length} Byte an ${device} (115200 Baud, ${mcu || 'pic16'})\n`);
    // stty konfiguriert 8N1 roh ohne Flusskontrolle; cat schreibt den Datenstrom.
    const child = spawn('bash', [
      '-c',
      `stty -F ${device} 115200 cs8 -cstopb -parenb -crtscts raw -echo -ixon -ixoff && cat > ${device}`,
    ]);
    let err = '';
    child.stderr.on('data', (d) => { err += d.toString(); });
    child.on('error', (e) => reject(e));
    child.on('close', (code) => {
      if (code === 0) { log && log('Upload fertig.\n'); resolve(true); }
      else reject(new Error(err.trim() || `Upload fehlgeschlagen (Code ${code}).`));
    });
    child.stdin.write(buf);
    child.stdin.end();
  });
}

// ---- On-Chip-Debug: 2-Byte-Befehl 0xB7,<cmd> senden, optional Antwort lesen -----
// cmd: Byte (0x01 HALT .. 0x06 RESET). readLen: erwartete Antwortbytes (DUMP=20/37).
// Öffnet den Port roh, liest den Rückkanal als Buffer und gibt die Bytes als Array
// zurück. Pro Aufruf eine kurze Verbindung – der Chip hält seinen Zustand selbst.
function mcuDebug({ device, cmd, arg = null, readLen = 0, timeoutMs = 1500 }) {
  return new Promise((resolve, reject) => {
    if (!device) return reject(new Error('Keine serielle Schnittstelle gewählt.'));
    const chunks = [];
    let done = false;
    const finish = (err) => {
      if (done) return; done = true;
      // Ganze Prozessgruppe beenden (Bash + Hintergrund-cat), sonst bleibt der
      // cat als verwaister Leser auf dem Port liegen und stiehlt künftige Antworten.
      try { process.kill(-child.pid, 'SIGTERM'); }
      catch (e) { try { child.kill('SIGTERM'); } catch (__) { /* egal */ } }
      if (err) reject(err);
      else resolve(Array.from(Buffer.concat(chunks)).slice(0, readLen || undefined));
    };
    // Leser zuerst starten, dann Befehl schreiben, damit keine Antwortbytes verloren gehen.
    // trap sichert das Aufräumen des cat auch bei SIGTERM der Gruppe ab.
    const script =
      `trap 'kill $RXPID 2>/dev/null' EXIT TERM INT\n` +
      `stty -F ${device} 115200 cs8 -cstopb -parenb -crtscts raw -echo -ixon -ixoff\n` +
      `cat ${device} & RXPID=$!\n` +
      `printf '\\xB7\\x${cmd.toString(16).padStart(2, '0')}` +
        (arg != null ? `\\x${(arg & 0xff).toString(16).padStart(2, '0')}` : '') +
        `' > ${device}\n` +
      `sleep ${Math.max(0.1, timeoutMs / 1000)}\n` +
      `kill $RXPID 2>/dev/null`;
    // detached:true -> eigene Prozessgruppe, damit process.kill(-pid) beide cats trifft.
    const child = spawn('bash', ['-c', script], { detached: true });
    child.stdout.on('data', (d) => {
      chunks.push(d);
      if (readLen && Buffer.concat(chunks).length >= readLen) finish(null);
    });
    child.on('error', (e) => finish(e));
    child.on('close', () => finish(null));
    setTimeout(() => finish(null), timeoutMs + 500);
  });
}

// ---- Serieller Datenspeicher-Upload (Emulator-RAM ODER SD-Karte) -----------
// Beide Protokolle starten mit dem Bereit-Byte 0x06 vom Board. Danach sendet
// der Host je nach Ziel:
//   mode 'emu' (STORAGE_SER_C): 0x7E + 2-Byte-Länge(LE) + Daten. Keine Antwort.
//   mode 'sd'  (fwSer2Sd):      0x7E + 1-Byte-Namenslänge + Name(8.3) +
//                               4-Byte-Länge(LE) + Daten. Antwort: 0x06 ok / 0x15 Fehler.
// Liest die Datei im Hauptprozess, wartet (optional) auf 0x06 und schreibt den
// Rahmen. Hält den laufenden Monitor nicht selbst an – der Renderer trennt ihn.
function storageUpload({ device, baud, filePath, data, waitReady, timeoutMs, mode, sdName }, log) {
  return new Promise((resolve, reject) => {
    if (!device) return reject(new Error('Keine serielle Schnittstelle gewählt.'));
    baud = baud || 115200;
    mode = mode === 'sd' ? 'sd' : 'emu';
    let payload;
    try {
      payload = filePath ? fs.readFileSync(filePath)
                         : Buffer.from(data || []);
    } catch (e) {
      return reject(new Error('Datei konnte nicht gelesen werden: ' + e.message));
    }
    if (payload.length === 0) return reject(new Error('Datei ist leer.'));

    let header, maxBytes;
    if (mode === 'sd') {
      maxBytes = 16 * 1024;                        // MAXF in fwSer2Sd
      let name = String(sdName || 'DATEI.BIN').trim().toUpperCase();
      if (!/^[A-Z0-9_.\-]{1,12}$/.test(name)) {
        return reject(new Error(`Ungültiger SD-Dateiname „${name}" (nur 8.3, z. B. PROG.BIN).`));
      }
      if (payload.length > maxBytes) {
        return reject(new Error(`Datei zu groß für SD-Übertragung (${payload.length} Byte, max. ${maxBytes}). RAM der Firmware erhöhen.`));
      }
      const nameBuf = Buffer.from(name, 'ascii');
      const len = payload.length;
      header = Buffer.concat([
        Buffer.from([0x7e, nameBuf.length]),
        nameBuf,
        Buffer.from([len & 0xff, (len >> 8) & 0xff, (len >> 16) & 0xff, (len >> 24) & 0xff]),
      ]);
      log && log(`SD-Upload: ${name}, ${len} Byte an ${device} (${baud} Baud)\n`);
    } else {
      maxBytes = 0xffff;
      if (payload.length > maxBytes) {
        return reject(new Error(`Datei zu groß (${payload.length} Byte, max. 65535).`));
      }
      const len = payload.length;
      header = Buffer.from([0x7e, len & 0xff, (len >> 8) & 0xff]);
      log && log(`Emulator-Speicher: ${len} Byte an ${device} (${baud} Baud)\n`);
    }
    const len = payload.length;
    const frame = Buffer.concat([header, payload]);

    // 8N1 roh, keine Flusskontrolle.
    const stty = spawn('bash', ['-c',
      `stty -F ${device} ${baud} cs8 -cstopb -parenb -crtscts raw -echo -ixon -ixoff`]);
    let sttyErr = '';
    stty.stderr.on('data', (d) => { sttyErr += d.toString(); });
    stty.on('error', (e) => reject(e));
    stty.on('close', (code) => {
      if (code !== 0) return reject(new Error(sttyErr.trim() || 'stty fehlgeschlagen.'));

      const rs = fs.createReadStream(device);
      let done = false;
      let sent = false;        // Rahmen schon gesendet? (Status-Phase)
      const fail = (msg) => { if (done) return; done = true; try { rs.destroy(); } catch (_) {} reject(msg instanceof Error ? msg : new Error(msg)); };
      const ok = () => { if (done) return; done = true; try { rs.destroy(); } catch (_) {} resolve({ ok: true, bytes: len }); };

      const sendFrame = () => {
        const ws = fs.createWriteStream(device);
        ws.on('error', (e) => fail(e));
        ws.write(frame, (err) => {
          if (err) return fail(err);
          sent = true;
          log && log(`Rahmen gesendet (${frame.length} Byte).\n`);
          ws.end();
          if (mode === 'sd') {
            // Auf Status-Byte des Boards warten (0x06 ok / 0x15 Fehler).
            log && log('Warte auf Bestätigung der SD-Karte …\n');
            setTimeout(() => fail('Timeout: keine Bestätigung der SD-Karte. Läuft die Firmware „Seriell → SD"?'),
                       timeoutMs || 20000);
          } else {
            setTimeout(() => {
              log && log('Übertragung abgeschlossen.\n');
              ok();
            }, 400);
          }
        });
      };

      rs.on('error', (e) => fail(e));
      rs.on('data', (chunk) => {
        if (done) return;
        if (!sent) {
          // Phase 1: auf Bereit-Byte 0x06 warten.
          if (chunk.includes(0x06)) {
            log && log('Bereit-Byte 0x06 empfangen – sende Rahmen.\n');
            sendFrame();
          }
        } else if (mode === 'sd') {
          // Phase 2: Status-Byte.
          if (chunk.includes(0x06)) { log && log('SD-Karte: OK (0x06).\n'); ok(); }
          else if (chunk.includes(0x15)) { fail('SD-Karte meldet Fehler (0x15) beim Schreiben.'); }
        }
      });

      if (!waitReady) {
        log && log('Sende sofort (ohne auf Bereit-Byte zu warten).\n');
        setTimeout(() => { if (!sent && !done) sendFrame(); }, 150);
        return;
      }
      log && log('Warte auf Bereit-Byte 0x06 vom Board …\n');
      setTimeout(() => { if (!sent) fail('Timeout: kein Bereit-Byte (0x06) empfangen. Firmware/Emulator neu starten und erneut senden.'); },
                 timeoutMs || 15000);
    });
  });
}

module.exports = {
  detect, detectRiscv, build, buildFirmware, flash, runScript, simulate, simulateFiles, detectBoard,
  listSerial, startSerial, stopSerial, writeSerial, uploadProgram, mcuDebug, storageUpload, analyze,
  DEVICE, FAMILY, BOARD, TOOLS, SIM_TOOLS,
};
