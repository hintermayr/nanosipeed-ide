'use strict';
// Losgelöstes serielles Konsolenfenster. Nutzt dasselbe preload-`api` wie die
// Haupt-IDE; der Main-Prozess sendet den seriellen Datenstrom an ALLE Fenster.
const params = new URLSearchParams(location.search);
const port = params.get('port') || '/dev/ttyUSB1';
const baud = Number(params.get('baud')) || 1000000;
const out = document.getElementById('out');
const inEl = document.getElementById('in');
const connectBtn = document.getElementById('connect');
let connected = false;

document.getElementById('info').textContent = `${port} @ ${baud} Baud`;
function setBtn() { connectBtn.textContent = connected ? 'Trennen' : 'Verbinden'; }

async function toggle() {
  if (connected) { await api.stopSerial(); return; }
  await api.startSerial({ device: port, baud });
  connected = true; setBtn();
}
function send() {
  const cr = document.getElementById('cr').checked ? '\r' : '';
  api.serialSend(inEl.value + cr);
  inEl.value = '';
}

api.onSerial((d) => { out.textContent += d; out.scrollTop = out.scrollHeight; });
api.onSerialEnd(() => { connected = false; setBtn(); });
connectBtn.onclick = toggle;
document.getElementById('clear').onclick = () => { out.textContent = ''; };
document.getElementById('send').onclick = send;
inEl.addEventListener('keydown', (e) => { if (e.key === 'Enter') { e.preventDefault(); send(); } });

setBtn();
toggle();   // beim Öffnen automatisch verbinden
inEl.focus();
