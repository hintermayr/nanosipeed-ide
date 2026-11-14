'use strict';

const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('api', {
  detectToolchain: () => ipcRenderer.invoke('toolchain:detect'),
  setToolchainPath: () => ipcRenderer.invoke('toolchain:setPath'),
  build: (payload) => ipcRenderer.invoke('build:run', payload),
  analyze: (payload) => ipcRenderer.invoke('analyze:run', payload),
  buildFirmware: (payload) => ipcRenderer.invoke('firmware:build', payload),
  buildSoc: (payload) => ipcRenderer.invoke('soc:build', payload),
  simulateSoc: (payload) => ipcRenderer.invoke('soc:sim', payload),
  buildPic8: (payload) => ipcRenderer.invoke('pic8:build', payload),
  simulatePic8: (payload) => ipcRenderer.invoke('pic8:sim', payload),
  buildPic16: (payload) => ipcRenderer.invoke('pic16:build', payload),
  simulatePic16: (payload) => ipcRenderer.invoke('pic16:sim', payload),
  flash: (payload) => ipcRenderer.invoke('flash:run', payload),
  saveProject: (data) => ipcRenderer.invoke('project:save', data),
  openProject: () => ipcRenderer.invoke('project:open'),
  exportFiles: (payload) => ipcRenderer.invoke('export:verilog', payload),
  openBuildFolder: () => ipcRenderer.invoke('build:openFolder'),
  simulate: (payload) => ipcRenderer.invoke('sim:run', payload),
  storeVCD: (vcd) => ipcRenderer.invoke('sim:store', vcd),
  getVCD: () => ipcRenderer.invoke('sim:getVCD'),
  detachSim: () => ipcRenderer.invoke('sim:detach'),
  detectBoard: () => ipcRenderer.invoke('prog:detect'),
  listSerial: () => ipcRenderer.invoke('serial:list'),
  startSerial: (payload) => ipcRenderer.invoke('serial:start', payload),
  stopSerial: () => ipcRenderer.invoke('serial:stop'),
  uploadMcu: (payload) => ipcRenderer.invoke('mcu:upload', payload),
  onLog: (cb) => ipcRenderer.on('log', (_e, line) => cb(line)),
  onSerial: (cb) => ipcRenderer.on('serial', (_e, data) => cb(data)),
  onSerialEnd: (cb) => ipcRenderer.on('serial:end', () => cb()),
});
