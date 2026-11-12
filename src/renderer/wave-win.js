'use strict';
/* Abgelöstes Wellenform-Fenster: holt die letzte VCD aus dem Hauptprozess. */

(async function () {
  const waveEl = document.getElementById('wave');
  let parsed = null;
  let zoom = 1;

  function updateVals(time, vals) {
    const rows = Object.keys(vals).map((name) => {
      let v = vals[name].value;
      const w = vals[name].width;
      if (w > 1 && /^[01]+$/.test(v)) v = parseInt(v, 2) + ' (b' + v + ')';
      return `<tr><td class="name">${name}</td><td class="val">${v}</td></tr>`;
    });
    document.getElementById('val-table').innerHTML =
      `<tr><td class="name">t</td><td class="val">${Math.round(time)} ns</td></tr>` + rows.join('');
  }

  function draw() {
    if (parsed) window.Waveform.renderWaves(waveEl, parsed, { zoom, onCursor: updateVals });
  }
  function setZoom(z) { zoom = Math.max(0.25, Math.min(z, 64)); draw(); }

  document.getElementById('zi').onclick = () => setZoom(zoom * 1.6);
  document.getElementById('zo').onclick = () => setZoom(zoom / 1.6);
  document.getElementById('zf').onclick = () => setZoom(1);
  waveEl.addEventListener('wheel', (e) => {
    if (!e.ctrlKey) return;
    e.preventDefault();
    setZoom(e.deltaY < 0 ? zoom * 1.2 : zoom / 1.2);
  }, { passive: false });
  window.addEventListener('resize', draw);

  try {
    const vcd = await window.api.getVCD();
    parsed = window.Waveform.parseVCD(vcd || '');
    if (!parsed.signals.length) {
      waveEl.innerHTML = '<p style="color:#7c899a;padding:12px">Noch keine Simulation gelaufen.</p>';
      return;
    }
    draw();
  } catch (e) {
    waveEl.innerHTML = '<p style="color:#ec8a8a;padding:12px">Fehler: ' + e.message + '</p>';
  }
})();
