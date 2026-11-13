'use strict';
/*
 * Design-Check: analysiert den Schaltplan und meldet Probleme.
 * level: 'error' (bricht den Bau/führt zu Pin-Konflikt), 'warn', 'info'.
 */

function analyze(state) {
  const blocks = state.blocks || [];
  const wires = state.wires || [];
  const issues = [];
  const hasDriver = (id, port) => wires.some((w) => w.to.block === id && w.to.port === port);
  const BOARD_TYPES = ['led', 'button', 'clk27'];

  // 1) Nicht verbundene Eingänge
  blocks.forEach((b) => {
    const def = Blocks.getDef(b.type);
    if (!def) return;
    def.ports.filter((p) => p.dir === 'in').forEach((p) => {
      if (!hasDriver(b.id, p.name)) {
        issues.push({ level: 'warn', blockId: b.id, message: `Eingang „${p.name}“ von ${def.label} nicht verbunden (wird 0)` });
      }
    });
  });

  // 2) Mehrfach belegte Pins (echter CST-Konflikt)
  const LEDBANK_PINS = ['15', '16', '17', '18', '19', '20'];
  const byPin = {};
  const addPin = (pin, b) => { (byPin[pin] = byPin[pin] || []).push(b); };
  blocks.forEach((b) => {
    if (BOARD_TYPES.includes(b.type) && b.pin != null) addPin(b.pin, b);
    else if (b.type === 'ledbank') LEDBANK_PINS.forEach((p) => addPin(p, b));
  });
  Object.keys(byPin).forEach((pin) => {
    if (byPin[pin].length > 1) {
      const who = byPin[pin].map((b) => b.signal || b.type).join(', ');
      issues.push({ level: 'error', blockId: byPin[pin][0].id, message: `Pin ${pin} mehrfach belegt: ${who}` });
    }
  });

  // 3) Doppelte Signalnamen (werden automatisch umbenannt)
  const bySig = {};
  blocks.filter((b) => BOARD_TYPES.includes(b.type) || b.type === 'ledbank').forEach((b) => {
    const s = (b.signal || '').trim();
    if (!s) return;
    (bySig[s] = bySig[s] || []).push(b);
  });
  Object.keys(bySig).forEach((s) => {
    if (bySig[s].length > 1) {
      issues.push({ level: 'warn', blockId: bySig[s][1].id, message: `Signalname „${s}“ mehrfach – wird beim Bauen eindeutig umbenannt` });
    }
  });

  // 4) Kein Ausgang
  if (blocks.length && !blocks.some((b) => b.type === 'led')) {
    issues.push({ level: 'info', message: 'Kein LED-/Ausgang im Entwurf – nichts wird am Board sichtbar' });
  }

  return issues;
}

window.Check = { analyze };
