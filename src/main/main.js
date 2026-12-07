'use strict';

const { app, BrowserWindow, ipcMain, dialog, shell } = require('electron');
const fs = require('fs');
const path = require('path');
const toolchain = require('./toolchain');

let mainWindow = null;

// --- persistent config (toolchain folder) -----------------------------------
function configPath() {
  return path.join(app.getPath('userData'), 'config.json');
}
function loadConfig() {
  try {
    return JSON.parse(fs.readFileSync(configPath(), 'utf8'));
  } catch (_) {
    return { toolchainPath: '' };
  }
}
function saveConfig(cfg) {
  try {
    fs.writeFileSync(configPath(), JSON.stringify(cfg, null, 2));
  } catch (e) {
    console.error('config save failed', e);
  }
}
let config = { toolchainPath: '' };

function buildDir() {
  return path.join(app.getPath('userData'), 'build');
}

// Linux-Baukasten (eigener RV32IMA-Kern) im Repo – Quelle der Build-/Deploy-Skripte.
function linuxDir() {
  return path.join(app.getAppPath(), 'linux-baukasten', '04-eigener-mmu-kern');
}

function createWindow() {
  const b = config.bounds || {};
  mainWindow = new BrowserWindow({
    width: b.width || 1360,
    height: b.height || 860,
    x: b.x,
    y: b.y,
    minWidth: 900,
    minHeight: 600,
    title: 'NanoSipeed IDE – Tang Nano 20K',
    backgroundColor: '#1b1f27',
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
    },
  });
  mainWindow.setMenuBarVisibility(false);
  mainWindow.loadFile(path.join(__dirname, '..', 'renderer', 'index.html'));
  // Fenstergröße/-position beim Schließen merken
  mainWindow.on('close', () => {
    try {
      if (!mainWindow.isMaximized() && !mainWindow.isMinimized()) {
        config.bounds = mainWindow.getBounds();
        saveConfig(config);
      }
    } catch (_) { /* egal */ }
  });
}

app.whenReady().then(() => {
  config = loadConfig();
  createWindow();
  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') app.quit();
});

function send(channel, payload) {
  // An ALLE Fenster senden, damit auch losgelöste Konsolen-Fenster den
  // seriellen Datenstrom und Log-Zeilen empfangen.
  for (const w of BrowserWindow.getAllWindows()) {
    if (w && !w.isDestroyed()) { try { w.webContents.send(channel, payload); } catch (_) {} }
  }
}
const log = (line) => send('log', line);

// --- IPC ---------------------------------------------------------------------
ipcMain.handle('toolchain:detect', () => {
  const info = toolchain.detect(config.toolchainPath);
  info.toolchainPath = config.toolchainPath || '';
  return info;
});

ipcMain.handle('toolchain:setPath', async () => {
  const res = await dialog.showOpenDialog(mainWindow, {
    title: 'Toolchain-Ordner wählen (z. B. oss-cad-suite oder dessen bin/)',
    properties: ['openDirectory'],
  });
  if (res.canceled || !res.filePaths[0]) return null;
  config.toolchainPath = res.filePaths[0];
  saveConfig(config);
  const info = toolchain.detect(config.toolchainPath);
  info.toolchainPath = config.toolchainPath;
  return info;
});

ipcMain.handle('build:run', async (_e, { files, top, cst }) => {
  try {
    const fsFile = await toolchain.build(
      { dir: buildDir(), files, top, cst, toolchainPath: config.toolchainPath },
      log
    );
    return { ok: true, fsFile };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('analyze:run', async (_e, { files, top, cst }) => {
  try {
    const res = await toolchain.analyze(
      { dir: buildDir(), files, top, cst, toolchainPath: config.toolchainPath },
      log
    );
    return res;
  } catch (err) {
    log(`\n✗ Analyse-Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('firmware:build', async (_e, { cSource, startS, linker }) => {
  try {
    const hex = await toolchain.buildFirmware(
      { dir: buildDir(), cSource, startS, linker, toolchainPath: config.toolchainPath },
      log
    );
    return { ok: true, hex };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

// Liest eine Core-Datei aus src/cores.
function coreFile(name) {
  return { name, content: fs.readFileSync(path.join(__dirname, '..', 'cores', name), 'utf8') };
}
// Dateibündel, Top-Modul, CST und Init-Hex je SoC-Variante.
function socBundle(variant, firmwareHex) {
  if (variant === 'hdmi') {
    const core = ['picorv32.v', 'soc_hdmi.v', 'soc_hdmi_core.v', 'text_gen.v',
      'tmds_encoder.v', 'oser10x.v', 'uart_tx.v', 'uart_rx.v', 'ps2_rx.v'].map(coreFile);
    const font = fs.readFileSync(path.join(__dirname, '..', 'cores', 'font.hex'), 'utf8');
    const screen = fs.readFileSync(path.join(__dirname, '..', 'cores', 'screen.hex'), 'utf8');
    return {
      files: core, top: 'soc_hdmi',
      cst: fs.readFileSync(path.join(__dirname, '..', 'cores', 'soc_hdmi.cst'), 'utf8'),
      extra: [
        { name: 'firmware.hex', content: firmwareHex || '' },
        { name: 'font.hex', content: font },
        { name: 'screen.hex', content: screen },
      ],
    };
  }
  if (variant === 'gfx') {
    const core = ['picorv32.v', 'soc_gfx.v', 'soc_gfx_core.v', 'gfx_gen.v', 'sd_spi.v',
      'ps2_host.v', 'ps2_rx.v', 'uart_tx.v', 'uart_rx.v', 'tmds_encoder.v', 'oser10x.v'].map(coreFile);
    // leerer Framebuffer (16384 Byte als $readmemh-Hex)
    const fb = Array(16384).fill('00').join('\n') + '\n';
    return {
      files: core, top: 'soc_gfx',
      cst: fs.readFileSync(path.join(__dirname, '..', 'cores', 'soc_gfx.cst'), 'utf8'),
      extra: [
        { name: 'firmware.hex', content: firmwareHex || '' },
        { name: 'fb.hex', content: fb },
      ],
    };
  }
  return null; // generic wird separat behandelt
}

ipcMain.handle('soc:build', async (_e, { variant, socVerilog, cst, firmwareHex }) => {
  try {
    let bundle;
    if (variant === 'hdmi' || variant === 'gfx') {
      bundle = socBundle(variant, firmwareHex);
    } else {
      bundle = {
        files: [
          coreFile('picorv32.v'),
          { name: 'soc.v', content: socVerilog },
          coreFile('sd_spi.v'),
          coreFile('uart_rx.v'),
        ],
        top: 'soc_top',
        cst,
        extra: [{ name: 'firmware.hex', content: firmwareHex || '' }],
      };
    }
    const fsFile = await toolchain.build(
      { dir: buildDir(), ...bundle, toolchainPath: config.toolchainPath },
      log
    );
    return { ok: true, fsFile };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('flash:run', async (_e, { mode }) => {
  try {
    const fsFile = path.join(buildDir(), 'top.fs');
    await toolchain.flash(
      { fsFile, mode, toolchainPath: config.toolchainPath },
      log
    );
    return { ok: true };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('project:save', async (_e, data) => {
  const res = await dialog.showSaveDialog(mainWindow, {
    title: 'Projekt speichern',
    defaultPath: 'schaltplan.nsproj',
    filters: [{ name: 'NanoSipeed-Projekt', extensions: ['nsproj'] }],
  });
  if (res.canceled || !res.filePath) return { ok: false };
  fs.writeFileSync(res.filePath, JSON.stringify(data, null, 2));
  return { ok: true, filePath: res.filePath };
});

ipcMain.handle('project:open', async () => {
  const res = await dialog.showOpenDialog(mainWindow, {
    title: 'Projekt öffnen',
    filters: [{ name: 'NanoSipeed-Projekt', extensions: ['nsproj'] }],
    properties: ['openFile'],
  });
  if (res.canceled || !res.filePaths[0]) return { ok: false };
  try {
    const data = JSON.parse(fs.readFileSync(res.filePaths[0], 'utf8'));
    return { ok: true, data, filePath: res.filePaths[0] };
  } catch (e) {
    return { ok: false, error: e.message };
  }
});

let lastVCD = '';
ipcMain.handle('sim:store', (_e, vcd) => { lastVCD = vcd || ''; return true; });
ipcMain.handle('sim:getVCD', () => lastVCD);
ipcMain.handle('sim:detach', () => {
  const win = new BrowserWindow({
    width: 1040,
    height: 620,
    title: 'Wellenform – NanoSipeed IDE',
    backgroundColor: '#141922',
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
    },
  });
  win.setMenuBarVisibility(false);
  win.loadFile(path.join(__dirname, '..', 'renderer', 'wave.html'));
  return true;
});

ipcMain.handle('sim:run', async (_e, { verilog, testbench }) => {
  try {
    const vcd = await toolchain.simulate(
      { dir: buildDir(), verilog, testbench, toolchainPath: config.toolchainPath },
      log
    );
    return { ok: true, vcd };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('pic16:build', async (_e, { cst, programHex }) => {
  try {
    const core = fs.readFileSync(path.join(__dirname, '..', 'cores', 'pic16.v'), 'utf8');
    const can = fs.readFileSync(path.join(__dirname, '..', 'cores', 'can_tx.v'), 'utf8');
    const canr = fs.readFileSync(path.join(__dirname, '..', 'cores', 'can_rx.v'), 'utf8');
    const urx = fs.readFileSync(path.join(__dirname, '..', 'cores', 'uart_rx.v'), 'utf8');
    const spi = fs.readFileSync(path.join(__dirname, '..', 'cores', 'spi_master.v'), 'utf8');
    const i2c = fs.readFileSync(path.join(__dirname, '..', 'cores', 'i2c_master.v'), 'utf8');
    const pwmc = fs.readFileSync(path.join(__dirname, '..', 'cores', 'pwm.v'), 'utf8');
    const sd = fs.readFileSync(path.join(__dirname, '..', 'cores', 'sd_spi.v'), 'utf8');
    const fsFile = await toolchain.build(
      {
        dir: buildDir(),
        files: [{ name: 'pic16.v', content: core }, { name: 'can_tx.v', content: can }, { name: 'can_rx.v', content: canr }, { name: 'uart_rx.v', content: urx }, { name: 'spi_master.v', content: spi }, { name: 'i2c_master.v', content: i2c }, { name: 'pwm.v', content: pwmc }, { name: 'sd_spi.v', content: sd }],
        extra: [{ name: 'program.hex', content: programHex || '' }],
        top: 'pic16_top',
        cst,
        toolchainPath: config.toolchainPath,
      },
      log
    );
    return { ok: true, fsFile };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('pic16:sim', async (_e, { testbench, programHex }) => {
  try {
    const core = fs.readFileSync(path.join(__dirname, '..', 'cores', 'pic16.v'), 'utf8');
    const can = fs.readFileSync(path.join(__dirname, '..', 'cores', 'can_tx.v'), 'utf8');
    const canr = fs.readFileSync(path.join(__dirname, '..', 'cores', 'can_rx.v'), 'utf8');
    const urx = fs.readFileSync(path.join(__dirname, '..', 'cores', 'uart_rx.v'), 'utf8');
    const spi = fs.readFileSync(path.join(__dirname, '..', 'cores', 'spi_master.v'), 'utf8');
    const i2c = fs.readFileSync(path.join(__dirname, '..', 'cores', 'i2c_master.v'), 'utf8');
    const pwmc = fs.readFileSync(path.join(__dirname, '..', 'cores', 'pwm.v'), 'utf8');
    const sd = fs.readFileSync(path.join(__dirname, '..', 'cores', 'sd_spi.v'), 'utf8');
    const sdm = fs.readFileSync(path.join(__dirname, '..', 'cores', 'sd_model.v'), 'utf8');
    const vcd = await toolchain.simulateFiles(
      {
        dir: buildDir(),
        sources: [{ name: 'pic16.v', content: core }, { name: 'can_tx.v', content: can }, { name: 'can_rx.v', content: canr }, { name: 'uart_rx.v', content: urx }, { name: 'spi_master.v', content: spi }, { name: 'i2c_master.v', content: i2c }, { name: 'pwm.v', content: pwmc }, { name: 'sd_spi.v', content: sd }, { name: 'sd_model.v', content: sdm }, { name: 'tb.v', content: testbench }],
        extra: [{ name: 'program.hex', content: programHex || '' }],
        toolchainPath: config.toolchainPath,
      },
      log
    );
    lastVCD = vcd;
    return { ok: true, vcd };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('pic8:build', async (_e, { cst, programHex }) => {
  try {
    const core = fs.readFileSync(path.join(__dirname, '..', 'cores', 'pic8.v'), 'utf8');
    const utx = fs.readFileSync(path.join(__dirname, '..', 'cores', 'uart_tx.v'), 'utf8');
    const urx = fs.readFileSync(path.join(__dirname, '..', 'cores', 'uart_rx.v'), 'utf8');
    const fsFile = await toolchain.build(
      {
        dir: buildDir(),
        files: [{ name: 'pic8.v', content: core }, { name: 'uart_tx.v', content: utx }, { name: 'uart_rx.v', content: urx }],
        extra: [{ name: 'program.hex', content: programHex || '' }],
        top: 'pic8_top',
        cst,
        toolchainPath: config.toolchainPath,
      },
      log
    );
    return { ok: true, fsFile };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('pic8:sim', async (_e, { testbench, programHex }) => {
  try {
    const core = fs.readFileSync(path.join(__dirname, '..', 'cores', 'pic8.v'), 'utf8');
    const utx = fs.readFileSync(path.join(__dirname, '..', 'cores', 'uart_tx.v'), 'utf8');
    const urx = fs.readFileSync(path.join(__dirname, '..', 'cores', 'uart_rx.v'), 'utf8');
    const vcd = await toolchain.simulateFiles(
      {
        dir: buildDir(),
        sources: [{ name: 'pic8.v', content: core }, { name: 'uart_tx.v', content: utx }, { name: 'uart_rx.v', content: urx }, { name: 'tb.v', content: testbench }],
        extra: [{ name: 'program.hex', content: programHex || '' }],
        toolchainPath: config.toolchainPath,
      },
      log
    );
    lastVCD = vcd;
    return { ok: true, vcd };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('soc:sim', async (_e, { socVerilog, testbench, firmwareHex }) => {
  try {
    const corePath = path.join(__dirname, '..', 'cores', 'picorv32.v');
    const core = fs.readFileSync(corePath, 'utf8');
    const sdSoc = fs.readFileSync(path.join(__dirname, '..', 'cores', 'sd_spi.v'), 'utf8');
    const sdmSoc = fs.readFileSync(path.join(__dirname, '..', 'cores', 'sd_model.v'), 'utf8');
    const urxSoc = fs.readFileSync(path.join(__dirname, '..', 'cores', 'uart_rx.v'), 'utf8');
    const vcd = await toolchain.simulateFiles(
      {
        dir: buildDir(),
        sources: [
          { name: 'picorv32.v', content: core },
          { name: 'soc.v', content: socVerilog },
          { name: 'sd_spi.v', content: sdSoc },
          { name: 'sd_model.v', content: sdmSoc },
          { name: 'uart_rx.v', content: urxSoc },
          { name: 'tb.v', content: testbench },
        ],
        extra: [{ name: 'firmware.hex', content: firmwareHex || '' }],
        toolchainPath: config.toolchainPath,
      },
      log
    );
    lastVCD = vcd;
    return { ok: true, vcd };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('prog:detect', async () => {
  try {
    const found = await toolchain.detectBoard({ toolchainPath: config.toolchainPath }, log);
    return { ok: found };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

// --- Linux-Baukasten: Kernel bauen, Bitstream bauen, flashen, kartenfrei deployen ---
ipcMain.handle('linux:buildKernel', async () => {
  try {
    const dir = path.join(linuxDir(), 'linux');
    await toolchain.runScript(
      { script: path.join(dir, 'build-kernel.sh'), cwd: dir, toolchainPath: config.toolchainPath },
      log
    );
    return { ok: true };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('linux:buildBitstream', async () => {
  try {
    const dir = linuxDir();
    await toolchain.runScript(
      { script: path.join(dir, 'build_sd_linux.sh'), cwd: dir, toolchainPath: config.toolchainPath },
      log
    );
    return { ok: true };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('linux:flash', async (_e, { mode }) => {
  try {
    const fsFile = path.join(linuxDir(), 'sd_linux.fs');
    await toolchain.flash({ fsFile, mode, toolchainPath: config.toolchainPath }, log);
    return { ok: true };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('linux:deploy', async (_e, { port }) => {
  try {
    // Der Seriell-Monitor haelt die Konsolen-UART (cat ${device}) offen -> deploy.sh
    // (pyserial) wuerde sich mit ihm um dieselben Bytes streiten ("kein Shell-Prompt
    // nach Login"). Darum vor dem Deploy pausieren und dem Port kurz Zeit zum Freigeben.
    toolchain.stopSerial();
    log('\n(Seriell-Monitor pausiert – deploy.sh nutzt die Konsole exklusiv.)\n');
    await new Promise((r) => setTimeout(r, 400));
    const dir = path.join(linuxDir(), 'linux');
    // deploy.sh [image] [port]; Port nur mit explizitem Image-Arg ueberschreibbar.
    const args = (port && port.trim())
      ? ['linux-6.6.52/arch/riscv/boot/Image', port.trim()]
      : [];
    await toolchain.runScript(
      { script: path.join(dir, 'deploy.sh'), args, cwd: dir, toolchainPath: config.toolchainPath },
      log
    );
    return { ok: true };
  } catch (err) {
    log(`\n✗ Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('build:openFolder', async () => {
  const dir = buildDir();
  fs.mkdirSync(dir, { recursive: true });
  await shell.openPath(dir);
  return { ok: true, dir };
});

ipcMain.handle('serial:list', () => toolchain.listSerial());
ipcMain.handle('serial:start', (_e, { device, baud }) => {
  toolchain.startSerial(
    { device, baud },
    (data) => send('serial', data),
    () => send('serial:end')
  );
  return { ok: true };
});
ipcMain.handle('serial:stop', () => { toolchain.stopSerial(); return { ok: true }; });
ipcMain.handle('serial:send', (_e, data) => { return { ok: toolchain.writeSerial(String(data == null ? '' : data)) }; });

// IDE-Softwareversion (aus package.json)
ipcMain.handle('app:version', () => app.getVersion());

// Serielle Konsole in ein eigenes Fenster loslösen
let consoleWindow = null;
ipcMain.handle('console:detach', (_e, { port, baud } = {}) => {
  if (consoleWindow && !consoleWindow.isDestroyed()) { consoleWindow.focus(); return { ok: true }; }
  consoleWindow = new BrowserWindow({
    width: 760, height: 560, minWidth: 420, minHeight: 320,
    title: 'Serielle Konsole – NanoSipeed IDE',
    backgroundColor: '#0f141c',
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
    },
  });
  consoleWindow.setMenuBarVisibility(false);
  const q = `?port=${encodeURIComponent(port || '/dev/ttyUSB1')}&baud=${encodeURIComponent(baud || 1000000)}`;
  consoleWindow.loadFile(path.join(__dirname, '..', 'renderer', 'console.html'), { search: q });
  consoleWindow.on('closed', () => { consoleWindow = null; });
  return { ok: true };
});

// MCU-Firmware separat vom IDE-Projekt speichern/laden (eigene .nsfw-Datei)
ipcMain.handle('firmware:save', async (_e, payload) => {
  try {
    const mcu = (payload && payload.mcu) || 'pic8';
    const res = await dialog.showSaveDialog(mainWindow, {
      title: 'MCU-Firmware speichern',
      defaultPath: `firmware-${mcu}.nsfw`,
      filters: [{ name: 'NanoSipeed-Firmware', extensions: ['nsfw'] }, { name: 'Alle Dateien', extensions: ['*'] }],
    });
    if (res.canceled || !res.filePath) return { canceled: true };
    const data = {
      type: 'nanosipeed-firmware', version: (payload && payload.version) || '1.0.0',
      mcu, source: (payload && payload.source) || '', hex: (payload && payload.hex) || '',
      savedAt: new Date().toISOString(),
    };
    fs.writeFileSync(res.filePath, JSON.stringify(data, null, 2), 'utf8');
    return { ok: true, path: res.filePath };
  } catch (err) { return { error: err.message }; }
});
ipcMain.handle('firmware:load', async () => {
  try {
    const res = await dialog.showOpenDialog(mainWindow, {
      title: 'MCU-Firmware laden', properties: ['openFile'],
      filters: [{ name: 'NanoSipeed-Firmware', extensions: ['nsfw'] }, { name: 'Alle Dateien', extensions: ['*'] }],
    });
    if (res.canceled || !res.filePaths || !res.filePaths[0]) return { canceled: true };
    const raw = fs.readFileSync(res.filePaths[0], 'utf8');
    const data = JSON.parse(raw);
    if (data.type !== 'nanosipeed-firmware') return { error: 'keine NanoSipeed-Firmware-Datei' };
    return { ok: true, data };
  } catch (err) { return { error: err.message }; }
});

ipcMain.handle('mcu:upload', async (_e, { device, programHex, mcu, arm }) => {
  try {
    await toolchain.uploadProgram({ device, programHex, mcu, arm }, log);
    return { ok: true };
  } catch (err) {
    log(`\n✗ Upload-Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

// On-Chip-Debug: Einzelbefehl an den MCU-Monitor senden, optional Dump lesen.
ipcMain.handle('mcu:debug', async (_e, { device, cmd, arg, readLen }) => {
  try {
    const data = await toolchain.mcuDebug({ device, cmd, arg, readLen });
    return { ok: true, data };
  } catch (err) {
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('storage:pickFile', async () => {
  const res = await dialog.showOpenDialog(mainWindow, {
    title: 'Programm für den Emulator-Speicher wählen',
    properties: ['openFile'],
    filters: [
      { name: 'Emulator-Programme', extensions: ['bin', 'rom', 'prg', 'z80', 'com', 'dat'] },
      { name: 'Alle Dateien', extensions: ['*'] },
    ],
  });
  if (res.canceled || !res.filePaths[0]) return { ok: false };
  const p = res.filePaths[0];
  let size = 0;
  try { size = fs.statSync(p).size; } catch (_) {}
  return { ok: true, path: p, name: path.basename(p), size };
});

ipcMain.handle('storage:upload', async (_e, payload) => {
  try {
    const r = await toolchain.storageUpload(payload, log);
    log(`\n✓ Emulator-Speicher: ${r.bytes} Byte übertragen.\n`);
    return { ok: true, bytes: r.bytes };
  } catch (err) {
    log(`\n✗ Speicher-Upload-Fehler: ${err.message}\n`);
    return { ok: false, error: err.message };
  }
});

ipcMain.handle('export:verilog', async (_e, { verilog, cst }) => {
  const res = await dialog.showOpenDialog(mainWindow, {
    title: 'Zielordner für top.v und top.cst wählen',
    properties: ['openDirectory', 'createDirectory'],
  });
  if (res.canceled || !res.filePaths[0]) return { ok: false };
  const dir = res.filePaths[0];
  fs.writeFileSync(path.join(dir, 'top.v'), verilog);
  fs.writeFileSync(path.join(dir, 'top.cst'), cst);
  return { ok: true, dir };
});
