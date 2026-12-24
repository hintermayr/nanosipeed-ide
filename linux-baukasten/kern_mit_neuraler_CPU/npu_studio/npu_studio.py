#!/usr/bin/env python3
# npu_studio.py – NPU Studio: eine kleine IDE fuer den INT8-NPU auf dem Tang Nano 20K.
#
# Fuenf Bereiche:
#   1) Modell          – TensorFlow/TFLite-INT8-Modell -> NPU-Parameter -> C-Header (quantize.py)
#   2) Flashen         – Bitstream per openFPGALoader; Firmware/Kernel per Seriell->SD (sdput.py)
#   3) MicroPython-IDE – Editor + Projektverwaltung + REPL-Terminal; fuehrt .py ueber den
#                        Paste-Modus direkt auf dem Board aus (Modul `npu` spricht die NPU an)
#   4) Konsole         – serielles Terminal zum Board (pyserial)
#   5) NPU-Info        – Registerkarte + live aus dem seriellen Strom geparste NPU-/Inferenzzeilen
#
# Laeuft bewusst auch OHNE TensorFlow, ohne openFPGALoader und ohne angeschlossenes Board:
# nicht verfuegbare Funktionen sind deaktiviert und sagen, was fehlt. Nur tkinter (stdlib)
# wird hart gebraucht; pyserial ist fuer Konsole/Deploy noetig.

import os
import sys
import re
import time
import zlib
import queue
import struct
import threading
import subprocess
import tkinter as tk
from tkinter import ttk, filedialog, messagebox

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import quantize  # bit-genaue Quant-/Export-Logik (reines numpy)

try:
    import serial
    from serial.tools import list_ports
    HAVE_SERIAL = True
except Exception:
    HAVE_SERIAL = False

# npu.h-Registerkarte (Basis 0x0200E000) fuer die Info-Ansicht
NPU_REGS = [
    ("0x00", "CTRL",      "W: bit0 = start"),
    ("0x04", "STATUS",    "R: bit0 busy, bit1 done"),
    ("0x08", "NCHUNK",    "RW: Vektorlaenge / 4"),
    ("0x0C", "CFG",       "RW: [4:0] shift, [8] relu"),
    ("0x10", "RESULT",    "R: INT8 (einfacher Shift-Pfad)"),
    ("0x14", "ACC",       "R: voller INT32-Akkumulator"),
    ("0x18", "IRQACK",    "W: loescht done/irq"),
    ("0x1C", "RESULT_RQ", "R: INT8 aus TFLite/gemmlowp-Requant"),
    ("0x20", "M0",        "RW: quantized multiplier [2^30,2^31)"),
    ("0x24", "BIAS",      "RW: INT32-Bias (vor Requant zu ACC)"),
    ("0x28", "OUT_ZP",    "RW: Output-Zero-Point"),
    ("0x2C", "RQSHIFT",   "RW: signed Exponent (>0 links, <=0 rechts)"),
    ("0x30", "NBATCH",    "RW: Zellen pro start (Default 1)"),
    ("0x100", "A",        "A-Scratchpad (Woerter, je 4 INT8)"),
    ("0x200", "W",        "W-Scratchpad (Gewichte)"),
    ("0x300", "R",        "R-Scratchpad (Batch-Ergebnisse)"),
]

# Zeilen aus dem seriellen Strom, die in die NPU-Info-Ansicht gespiegelt werden
NPU_LINE_RE = re.compile(r"(logits=|argmax=|\[NPU\]|\[PROF\]|packed=|checksum=|NPU)", re.I)

DEFAULT_BAUD = 1000000      # Konsole: CON_DIV=27 -> ~1 Mbaud @27 MHz (siehe sdput.py)
DEFAULT_BOARD = "tangnano20k"

# --- Plattform (Linux/Windows/macOS) --------------------------------------
# Die IDE laeuft auf allen drei Systemen (Tkinter + pyserial). Nur drei Dinge
# sind plattformabhaengig: der Pfad zu openFPGALoader, der voreingestellte
# serielle Port und die Schriftfamilien. Der Port-Picker selbst
# (serial.tools.list_ports) ist bereits ueberall identisch.
IS_WIN = sys.platform.startswith("win")
IS_MAC = sys.platform == "darwin"
MONO = "Consolas" if IS_WIN else ("Menlo" if IS_MAC else "monospace")
SANS = "Segoe UI" if IS_WIN else ("Helvetica" if IS_MAC else "sans-serif")

def _default_loader():
    """openFPGALoader finden. Windows: .exe aus PATH oder oss-cad-suite."""
    if IS_WIN:
        import shutil
        for c in (shutil.which("openFPGALoader"),
                  shutil.which("openFPGALoader.exe"),
                  r"C:\oss-cad-suite\bin\openFPGALoader.exe",
                  os.path.expanduser(r"~\oss-cad-suite\bin\openFPGALoader.exe")):
            if c and os.path.exists(c):
                return c
        return "openFPGALoader.exe"        # Fallback: ueber PATH aufloesen
    return os.path.expanduser("~/oss-cad-suite/bin/openFPGALoader")

def _default_console_port():
    """Voreingestellter Konsolen-Port. Linux: /dev/ttyUSB1 (BL702-Kanal 2).
    Windows/macOS: zweiter der beiden vom Board angebotenen Ports (Kanal 1 ist
    JTAG). Zur Not der erste oder ein neutraler Platzhalter – der Port laesst
    sich in der IDE jederzeit aus der Liste waehlen."""
    if IS_WIN or IS_MAC:
        if HAVE_SERIAL:
            ports = [p.device for p in list_ports.comports()]
            if len(ports) >= 2:
                return sorted(ports)[1]    # Kanal 2 = UART-Konsole
            if ports:
                return ports[0]
        return "COM3" if IS_WIN else "/dev/tty.usbserial"
    return "/dev/ttyUSB1"

DEFAULT_LOADER = _default_loader()
DEFAULT_CONSOLE_PORT = _default_console_port()

# --- Linux-NPU-Variante (eigener Kern + NPU, Bitstream sd_linux_npu.fs) --------
# Hier laeuft MicroPython NICHT bare-metal, sondern als Userspace-Programm unter
# dem eigenen Linux-Kern (NPU-Zugriff ueber /dev/mem). Die Konsole laeuft mit
# 48 MHz/27 Baud; MicroPython steckt bereits im Kernel-Image. Ein Programm wird
# per nsh-Builtin 'rx' nach LINUX_PROG geladen und mit `run /micropython <pfad>`
# nicht-interaktiv gestartet (kein geteiltes-tty-Problem zwischen nsh und MP).
LINUX_BAUD = 1777778        # NPU-Bitstream: clk_cpu 48 MHz / 27
LINUX_USER = "root"
LINUX_PW   = "mammut"
LINUX_PROG = "/prog.py"     # Ziel des hochgeladenen Editor-Programms (ramfs-Wurzel)
SD_LINUX_NPU_FS = os.path.abspath(os.path.join(
    HERE, "..", "..", "04-eigener-mmu-kern", "sd_linux_npu.fs"))

# --- Syntax-Highlighting fuer den Editor (leichtgewichtig, zeilenweise) --------
PY_KEYWORDS = (
    "False None True and as assert async await break class continue def del elif "
    "else except finally for from global if import in is lambda nonlocal not or "
    "pass raise return try while with yield").split()
PY_BUILTINS = (
    "print len range int float str bool list dict tuple set abs min max sum "
    "enumerate zip map filter sorted reversed bytes bytearray hex bin ord chr "
    "isinstance type open round pow divmod repr").split()
# Ein Token pro Fund; die Reihenfolge der Gruppen legt die Prioritaet fest
# (Kommentar/String vor Schluesselwort, damit 'def' in einem String nicht faerbt).
HL_RE = re.compile(
    r"(?P<com>\#[^\n]*)"
    r"|(?P<str>'(?:\\.|[^'\\])*'|\"(?:\\.|[^\"\\])*\")"
    r"|(?P<deco>@\w+)"
    r"|(?P<num>\b0[xX][0-9a-fA-F]+\b|\b\d+\.?\d*\b)"
    r"|(?P<name>\b[A-Za-z_]\w*\b)")
HL_COLORS = {          # Tag -> Vordergrundfarbe (dunkles Editor-Theme #1d1f21)
    "kw":      "#c678dd",   # Schluesselwoerter  (lila)
    "str":     "#98c379",   # Zeichenketten      (gruen)
    "com":     "#7f848e",   # Kommentare         (grau)
    "num":     "#d19a66",   # Zahlen             (orange)
    "builtin": "#61afef",   # Builtins/print     (blau)
    "deco":    "#e5c07b",   # Dekoratoren        (gelb)
}


class NpuStudio(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title("NPU Studio – Tang Nano 20K INT8-Beschleuniger")
        self.geometry("1040x720")
        self.ui_q = queue.Queue()        # ("target", text) aus Threads -> Main
        self.ser = None
        self.ser_reader = None
        self.ser_stop = threading.Event()
        self._rx_pause = threading.Event()   # pausiert den Reader waehrend 'rx'-Upload
        self.layers = []                 # zuletzt extrahierte NpuLayer
        self.ide_dir = None              # aktuelles MicroPython-Projektverzeichnis
        self.ide_path = None             # aktuell geoeffnete .py-Datei

        self.nb = nb = ttk.Notebook(self)
        self.f_model = ttk.Frame(nb)
        self.f_flash = ttk.Frame(nb)
        self.f_ide = ttk.Frame(nb)
        self.f_con = ttk.Frame(nb)
        self.f_npu = ttk.Frame(nb)
        self.f_help = ttk.Frame(nb)
        nb.add(self.f_model, text="  Modell  ")
        nb.add(self.f_flash, text="  Flashen & Deploy  ")
        nb.add(self.f_ide, text="  MicroPython-IDE  ")
        nb.add(self.f_con, text="  Konsole  ")
        nb.add(self.f_npu, text="  NPU-Info  ")
        nb.add(self.f_help, text="  Hilfe  ")
        nb.pack(fill="both", expand=True)

        self._build_model(self.f_model)
        self._build_flash(self.f_flash)
        self._build_console(self.f_con)
        self._build_npu(self.f_npu)
        self._build_ide(self.f_ide)
        self._build_help(self.f_help)

        self.status = tk.StringVar(value=self._env_line())
        ttk.Label(self, textvariable=self.status, relief="sunken",
                  anchor="w").pack(fill="x", side="bottom")

        self.after(50, self._pump)
        self.protocol("WM_DELETE_WINDOW", self._on_close)

    # ---- Umgebungs-Status -------------------------------------------------
    def _env_line(self):
        tfl = quantize.tflite_available() or "—"
        return (f"TFLite-Backend: {tfl}   |   pyserial: {'ja' if HAVE_SERIAL else 'NEIN'}"
                f"   |   openFPGALoader: {'gefunden' if os.path.exists(DEFAULT_LOADER) else 'Pfad pruefen'}")

    # ---- Querthread -> UI Pumpe ------------------------------------------
    def _pump(self):
        try:
            while True:
                target, text = self.ui_q.get_nowait()
                self._append(target, text)
                if target == "console":
                    self._append("mpy_term", text)      # Terminal der IDE spiegelt die Konsole
                    for line in text.splitlines():
                        if NPU_LINE_RE.search(line):
                            self._append("npu_live", line + "\n")
        except queue.Empty:
            pass
        self.after(50, self._pump)

    def _append(self, target, text):
        w = getattr(self, "_w_" + target, None)
        if w is None:
            return
        w.configure(state="normal")
        w.insert("end", text)
        w.see("end")
        w.configure(state="disabled")

    def post(self, target, text):
        self.ui_q.put((target, text))

    # ---- generischer Subprozess-Runner (Thread) --------------------------
    def run_cmd(self, cmd, target, cwd=None):
        def worker():
            self.post(target, f"\n$ {' '.join(cmd)}\n")
            try:
                p = subprocess.Popen(cmd, cwd=cwd, stdout=subprocess.PIPE,
                                     stderr=subprocess.STDOUT, text=True, bufsize=1)
            except FileNotFoundError:
                self.post(target, f"[Fehler] nicht gefunden: {cmd[0]}\n")
                return
            except Exception as e:
                self.post(target, f"[Fehler] {e}\n")
                return
            for line in p.stdout:
                self.post(target, line)
            p.wait()
            self.post(target, f"[fertig, Exit {p.returncode}]\n")
        threading.Thread(target=worker, daemon=True).start()

    # ======================================================================
    # Tab 1: Modell
    # ======================================================================
    def _build_model(self, f):
        top = ttk.Frame(f); top.pack(fill="x", padx=8, pady=6)
        ttk.Label(top, text="TFLite-Modell (INT8, full-integer):").grid(row=0, column=0, sticky="w")
        self.var_tflite = tk.StringVar()
        ttk.Entry(top, textvariable=self.var_tflite, width=70).grid(row=0, column=1, padx=4)
        ttk.Button(top, text="…", width=3,
                   command=lambda: self._pick(self.var_tflite,
                        [("TFLite", "*.tflite"), ("Alle", "*.*")])).grid(row=0, column=2)
        btn = ttk.Frame(f); btn.pack(fill="x", padx=8)
        ttk.Button(btn, text="Extrahieren → NPU-Parameter",
                   command=self._do_extract).pack(side="left")
        ttk.Button(btn, text="Als C-Header exportieren…",
                   command=self._do_export).pack(side="left", padx=6)
        self.btn_train = ttk.Button(btn, text="Mini-CNN trainieren (MNIST)",
                                    command=self._do_train)
        self.btn_train.pack(side="left", padx=6)
        if quantize.tflite_available() != "tensorflow":
            self.btn_train.state(["disabled"])
        self._w_modellog = self._logbox(f)
        self._append("modellog",
            "NPU Studio – Modell-Bereich.\n"
            "Ablauf: TFLite-INT8-Modell waehlen → Extrahieren → C-Header exportieren.\n"
            f"TFLite-Backend: {quantize.tflite_available() or 'KEINS'}"
            " (ohne TensorFlow/tflite-runtime kann kein .tflite gelesen werden;\n"
            " der Quant-/Export-Teil selbst laeuft mit reinem numpy).\n"
            "QuantizeMultiplier + Requant sind bit-genau zur Hardware (npu_requant.v).\n\n")

    def _do_extract(self):
        path = self.var_tflite.get().strip()
        if not path or not os.path.exists(path):
            messagebox.showwarning("NPU Studio", "Bitte ein vorhandenes .tflite waehlen.")
            return
        def worker():
            self.post("modellog", f"Extrahiere aus {os.path.basename(path)} …\n")
            try:
                lys = quantize.extract_from_tflite(path)
                self.layers = lys
                self.post("modellog", quantize.summary(lys) + "\n\n")
            except Exception as e:
                self.post("modellog", f"[Fehler] {e}\n\n")
        threading.Thread(target=worker, daemon=True).start()

    def _do_export(self):
        if not self.layers:
            messagebox.showinfo("NPU Studio", "Erst ein Modell extrahieren.")
            return
        out = filedialog.asksaveasfilename(defaultextension=".h",
                initialfile="npu_model.h", filetypes=[("C-Header", "*.h")])
        if not out:
            return
        try:
            quantize.write_c_header(out, self.layers)
            self.post("modellog", f"→ {out} geschrieben ({len(self.layers)} Schichten).\n")
        except Exception as e:
            self.post("modellog", f"[Fehler] {e}\n")

    def _do_train(self):
        # Nur wenn TensorFlow vorhanden (Button sonst deaktiviert). Trainiert ein
        # winziges MNIST-CNN, quantisiert es INT8 und legt ein .tflite an.
        def worker():
            self.post("modellog", "Trainiere Mini-CNN auf MNIST (das dauert kurz)…\n")
            try:
                import tensorflow as tf
                import numpy as np
                (x, y), _ = tf.keras.datasets.mnist.load_data()
                x = (x.astype("float32") / 255.0)[..., None]
                m = tf.keras.Sequential([
                    tf.keras.layers.Input((28, 28, 1)),
                    tf.keras.layers.Conv2D(4, 3, strides=2, activation="relu"),
                    tf.keras.layers.Conv2D(8, 3, strides=2, activation="relu"),
                    tf.keras.layers.Flatten(),
                    tf.keras.layers.Dense(10)])
                m.compile(optimizer="adam",
                          loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
                          metrics=["accuracy"])
                m.fit(x, y, epochs=1, batch_size=128, verbose=0)
                def rep():
                    for i in range(100):
                        yield [x[i:i+1]]
                conv = tf.lite.TFLiteConverter.from_keras_model(m)
                conv.optimizations = [tf.lite.Optimize.DEFAULT]
                conv.representative_dataset = rep
                conv.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
                conv.inference_input_type = tf.int8
                conv.inference_output_type = tf.int8
                out = os.path.join(HERE, "mnist_int8.tflite")
                open(out, "wb").write(conv.convert())
                self.post("modellog", f"→ {out} erzeugt. Jetzt 'Extrahieren'.\n")
                self.var_tflite.set(out)
            except Exception as e:
                self.post("modellog", f"[Fehler Training] {e}\n")
        threading.Thread(target=worker, daemon=True).start()

    # ======================================================================
    # Tab 2: Flashen & Deploy
    # ======================================================================
    def _build_flash(self, f):
        g = ttk.LabelFrame(f, text="Bitstream flashen (openFPGALoader)")
        g.pack(fill="x", padx=8, pady=6)
        self.var_loader = tk.StringVar(value=DEFAULT_LOADER)
        self.var_board = tk.StringVar(value=DEFAULT_BOARD)
        self.var_fs = tk.StringVar()
        ttk.Label(g, text="openFPGALoader:").grid(row=0, column=0, sticky="w")
        ttk.Entry(g, textvariable=self.var_loader, width=60).grid(row=0, column=1, padx=4)
        ttk.Button(g, text="…", width=3,
                   command=lambda: self._pick(self.var_loader, [("Alle", "*.*")])).grid(row=0, column=2)
        ttk.Label(g, text="Board:").grid(row=1, column=0, sticky="w")
        ttk.Entry(g, textvariable=self.var_board, width=20).grid(row=1, column=1, sticky="w", padx=4)
        ttk.Label(g, text="Bitstream (.fs):").grid(row=2, column=0, sticky="w")
        ttk.Entry(g, textvariable=self.var_fs, width=60).grid(row=2, column=1, padx=4)
        ttk.Button(g, text="…", width=3,
                   command=lambda: self._pick(self.var_fs,
                        [("Gowin-Bitstream", "*.fs"), ("Alle", "*.*")])).grid(row=2, column=2)
        bb = ttk.Frame(g); bb.grid(row=3, column=1, sticky="w", pady=4)
        ttk.Button(bb, text="In SRAM laden (fluechtig)",
                   command=lambda: self._flash(False)).pack(side="left")
        ttk.Button(bb, text="In Flash brennen (-f)",
                   command=lambda: self._flash(True)).pack(side="left", padx=6)

        g2 = ttk.LabelFrame(f, text="Firmware/Kernel per Seriell→SD deployen (sdput.py)")
        g2.pack(fill="x", padx=8, pady=6)
        self.var_dport = tk.StringVar(value=DEFAULT_CONSOLE_PORT)
        self.var_dbaud = tk.StringVar(value=str(DEFAULT_BAUD))
        self.var_spec = tk.StringVar(value="IMAGE=../linux/Image")
        ttk.Label(g2, text="Port / Baud:").grid(row=0, column=0, sticky="w")
        ttk.Entry(g2, textvariable=self.var_dport, width=16).grid(row=0, column=1, sticky="w", padx=4)
        ttk.Entry(g2, textvariable=self.var_dbaud, width=10).grid(row=0, column=2, sticky="w")
        ttk.Label(g2, text="SPEC (FATNAME=pfad):").grid(row=1, column=0, sticky="w")
        ttk.Entry(g2, textvariable=self.var_spec, width=50).grid(row=1, column=1, columnspan=2, sticky="w", padx=4)
        ttk.Button(g2, text="Deploy (sdput.py)",
                   command=self._deploy).grid(row=2, column=1, sticky="w", pady=4)
        ttk.Label(g2, text="(setzt den Seriell→SD-Writer-Bitstream auf dem Board voraus)",
                  foreground="#666").grid(row=3, column=0, columnspan=3, sticky="w")

        self._w_flashlog = self._logbox(f)

    def _flash(self, to_flash):
        loader = self.var_loader.get().strip()
        fs = self.var_fs.get().strip()
        if not fs or not os.path.exists(fs):
            messagebox.showwarning("NPU Studio", "Bitte eine vorhandene .fs-Datei waehlen.")
            return
        cmd = [loader, "-b", self.var_board.get().strip()]
        if to_flash:
            cmd.append("-f")
        cmd.append(fs)
        self.run_cmd(cmd, "flashlog")

    def _deploy(self):
        sdput = None
        for cand in (os.path.join(HERE, "..", "..", "06_eigener_kern_doppelter_takt", "sdput.py"),
                     os.path.join(HERE, "..", "..", "04-eigener-mmu-kern", "sdput.py")):
            if os.path.exists(cand):
                sdput = os.path.abspath(cand); break
        if not sdput:
            messagebox.showwarning("NPU Studio", "sdput.py nicht gefunden.")
            return
        spec = self.var_spec.get().strip()
        if not spec:
            return
        cmd = [sys.executable, sdput, self.var_dport.get().strip(),
               self.var_dbaud.get().strip()] + spec.split()
        self.run_cmd(cmd, "flashlog", cwd=os.path.dirname(sdput))

    # ======================================================================
    # Tab 3: Konsole (serielles Terminal)
    # ======================================================================
    def _build_console(self, f):
        top = ttk.Frame(f); top.pack(fill="x", padx=8, pady=6)
        ttk.Label(top, text="Port:").pack(side="left")
        self.cmb_port = ttk.Combobox(top, width=22, values=self._ports())
        self.cmb_port.pack(side="left", padx=4)
        if self.cmb_port["values"]:
            self.cmb_port.current(0)
        ttk.Button(top, text="⟳", width=3, command=self._refresh_ports).pack(side="left")
        ttk.Label(top, text="Baud:").pack(side="left", padx=(8, 0))
        self.var_baud = tk.StringVar(value=str(DEFAULT_BAUD))
        ttk.Entry(top, textvariable=self.var_baud, width=10).pack(side="left", padx=4)
        self.btn_conn = ttk.Button(top, text="Verbinden", command=self._toggle_serial)
        self.btn_conn.pack(side="left", padx=8)
        if not HAVE_SERIAL:
            self.btn_conn.state(["disabled"])
            ttk.Label(top, text="pyserial fehlt (pip install pyserial)",
                      foreground="#a00").pack(side="left")
        self._w_console = self._logbox(f, height=24)
        bot = ttk.Frame(f); bot.pack(fill="x", padx=8, pady=4)
        self.var_tx = tk.StringVar()
        e = ttk.Entry(bot, textvariable=self.var_tx)
        e.pack(side="left", fill="x", expand=True)
        e.bind("<Return>", lambda _e: self._send())
        self.var_eol = tk.StringVar(value="\\n")
        ttk.Combobox(bot, textvariable=self.var_eol, width=6,
                     values=["\\n", "\\r\\n", "(kein)"]).pack(side="left", padx=4)
        ttk.Button(bot, text="Senden", command=self._send).pack(side="left")

    def _ports(self):
        if not HAVE_SERIAL:
            return []
        return [p.device for p in list_ports.comports()]

    def _refresh_ports(self):
        self.cmb_port["values"] = self._ports()

    def _toggle_serial(self):
        if self.ser:
            self._close_serial(); return
        self._serial_open(self.cmb_port.get().strip(),
                          self.var_baud.get().strip(), log="console")

    def _serial_open(self, port, baud, log="console"):
        """Oeffnet den Port und startet den Lese-Thread. Gemeinsam genutzt von
        Konsole- und IDE-Tab (die IDE spricht ttyUSB1 @ 115200, die Konsole frei)."""
        if not port:
            messagebox.showwarning("NPU Studio", "Keinen Port gewaehlt."); return False
        try:
            ser = serial.Serial(port, int(baud), timeout=0.1)
        except Exception as e:
            messagebox.showerror("NPU Studio", f"Oeffnen fehlgeschlagen:\n{e}"); return False
        self._serial_attach(ser, port, baud, log); return True

    def _serial_attach(self, ser, port, baud, log="console"):
        """Uebernimmt einen bereits geoeffneten Port (z.B. nach dem MicroPython-
        Upload, wo der Deploy-Thread den Port exklusiv brauchte) und startet den
        Lese-Thread. Muss im Hauptthread laufen (aktualisiert die Buttons)."""
        ser.timeout = 0.1
        self.ser = ser
        self.ser_stop.clear()
        self.ser_reader = threading.Thread(target=self._serial_worker, daemon=True)
        self.ser_reader.start()
        self._sync_conn(True)
        self.post(log, f"[verbunden: {port} @ {baud}]\n")

    def _sync_conn(self, connected):
        txt = "Trennen" if connected else "Verbinden"
        for name in ("btn_conn", "btn_ide_conn"):
            w = getattr(self, name, None)
            if w is not None:
                w.configure(text=txt)

    def _close_serial(self):
        self.ser_stop.set()
        try:
            if self.ser:
                self.ser.close()
        except Exception:
            pass
        self.ser = None
        self._sync_conn(False)
        self.post("console", "[getrennt]\n")

    def _serial_worker(self):
        buf = b""
        while not self.ser_stop.is_set() and self.ser:
            if self._rx_pause.is_set():
                # Ein 'rx'-Upload laeuft und liest die ACK-Bytes selbst vom Port
                # (sonst wuerde dieser Reader sie wegschnappen). Kurz schlafen.
                time.sleep(0.01); continue
            try:
                data = self.ser.read(256)
            except Exception:
                break
            if data:
                buf += data
                try:
                    text = buf.decode("utf-8", "replace")
                    buf = b""
                except Exception:
                    text = ""
                if text:
                    self.post("console", text)

    def _send(self):
        if not self.ser:
            messagebox.showinfo("NPU Studio", "Nicht verbunden."); return
        eol = {"\\n": "\n", "\\r\\n": "\r\n", "(kein)": ""}.get(self.var_eol.get(), "\n")
        s = self.var_tx.get() + eol
        try:
            self.ser.write(s.encode("utf-8"))
            self.post("console", s)
            self.var_tx.set("")
        except Exception as e:
            self.post("console", f"[TX-Fehler] {e}\n")

    # ======================================================================
    # Tab 4: NPU-Info
    # ======================================================================
    def _build_npu(self, f):
        left = ttk.LabelFrame(f, text="Registerkarte (Basis 0x0200E000)")
        left.pack(side="left", fill="y", padx=8, pady=6)
        tv = ttk.Treeview(left, columns=("off", "name", "desc"),
                          show="headings", height=18)
        for c, t, w in (("off", "Offset", 70), ("name", "Register", 100),
                        ("desc", "Bedeutung", 260)):
            tv.heading(c, text=t); tv.column(c, width=w, anchor="w")
        for off, name, desc in NPU_REGS:
            tv.insert("", "end", values=(off, name, desc))
        tv.pack(fill="y", expand=False)

        right = ttk.Frame(f); right.pack(side="left", fill="both", expand=True, padx=8, pady=6)
        bar = ttk.Frame(right); bar.pack(fill="x")
        ttk.Label(bar, text="Debug-Kommando:").pack(side="left")
        self.var_cmd = tk.StringVar(value="npu?")
        ttk.Entry(bar, textvariable=self.var_cmd, width=16).pack(side="left", padx=4)
        ttk.Button(bar, text="An Board senden", command=self._npu_query).pack(side="left")
        ttk.Label(right, text="Live aus dem seriellen Strom (logits/argmax/[NPU]/[PROF]):",
                  foreground="#444").pack(anchor="w", pady=(6, 0))
        self._w_npu_live = self._logbox(right, height=18)
        self._append("npu_live",
            "Diese Ansicht spiegelt NPU-/Inferenzzeilen aus der Konsole.\n"
            "Verbinde im Tab 'Konsole'. 'npu?' liest die NPU-Register, 'npu!' macht\n"
            "einen HW-Selbsttest – beides beantwortet die Monitor-Firmware npu_mon.c\n"
            "(Bitstream: build_npu_mon.sh -> soc_npu_board, Konsole 115200 Baud).\n"
            "Ohne diese Firmware erscheinen nur die ohnehin ausgegebenen Zeilen.\n\n")

    def _npu_query(self):
        if not self.ser:
            messagebox.showinfo("NPU Studio", "Erst im Tab 'Konsole' verbinden."); return
        try:
            self.ser.write((self.var_cmd.get() + "\n").encode())
            self.post("npu_live", f"> {self.var_cmd.get()}\n")
        except Exception as e:
            self.post("npu_live", f"[TX-Fehler] {e}\n")

    # ======================================================================
    # Tab: MicroPython-IDE (Editor + Projektverwaltung + REPL-Terminal)
    # ======================================================================
    def _build_ide(self, f):
        # --- obere Werkzeugleiste -----------------------------------------
        bar = ttk.Frame(f); bar.pack(fill="x", padx=6, pady=4)
        ttk.Button(bar, text="Projekt…", command=self._ide_open_project).pack(side="left")
        ttk.Button(bar, text="Beispiele", command=self._ide_open_examples).pack(side="left", padx=2)
        ttk.Button(bar, text="Neu", command=self._ide_new).pack(side="left", padx=2)
        ttk.Button(bar, text="Speichern", command=self._ide_save).pack(side="left", padx=2)
        ttk.Button(bar, text="Speichern unter…", command=self._ide_saveas).pack(side="left", padx=2)
        ttk.Separator(bar, orient="vertical").pack(side="left", fill="y", padx=6)
        ttk.Button(bar, text="Prüfen", command=lambda: self._ide_check(announce=True)).pack(side="left", padx=2)
        ttk.Button(bar, text="▶ Ausführen (F5)", command=self._ide_run).pack(side="left", padx=2)
        ttk.Button(bar, text="Stop (Ctrl-C)", command=lambda: self._ide_ctrl(b"\x03")).pack(side="left", padx=2)
        ttk.Button(bar, text="Soft-Reset (Ctrl-D)", command=lambda: self._ide_ctrl(b"\x04")).pack(side="left", padx=2)
        ttk.Button(bar, text="NPU-Demo einfügen", command=self._ide_demo).pack(side="left", padx=8)
        ttk.Button(bar, text="? Hilfe", command=self._show_help).pack(side="right")

        # --- zweite Leiste: Prozessor-Verbindung -------------------------------
        # Wichtig: MicroPython (mp_board.fs) spricht ueber /dev/ttyUSB1 @ 115200.
        # /dev/ttyUSB0 ist der JTAG-Kanal und laesst sich NICHT als UART oeffnen
        # ("Could not configure port: Input/output error").
        bar2 = ttk.Frame(f); bar2.pack(fill="x", padx=6, pady=(0, 4))
        # Modus: Bare-Metal (mp_board.fs, REPL) ODER Linux-NPU (sd_linux_npu.fs,
        # MicroPython als Userspace-Programm; Download nach /prog.py + run).
        ttk.Label(bar2, text="Modus:").pack(side="left")
        self.var_ide_mode = tk.StringVar(value="Bare-Metal")
        cmb_mode = ttk.Combobox(bar2, textvariable=self.var_ide_mode, width=11,
                                state="readonly", values=["Bare-Metal", "Linux-NPU"])
        cmb_mode.pack(side="left", padx=(2, 8))
        cmb_mode.bind("<<ComboboxSelected>>", self._ide_mode_changed)
        ttk.Label(bar2, text="Port:").pack(side="left")
        self.var_ide_port = tk.StringVar(value=DEFAULT_CONSOLE_PORT)
        ttk.Entry(bar2, textvariable=self.var_ide_port, width=14).pack(side="left", padx=2)
        ttk.Label(bar2, text="Baud:").pack(side="left")
        self.var_ide_baud = tk.StringVar(value="115200")
        ttk.Entry(bar2, textvariable=self.var_ide_baud, width=8).pack(side="left", padx=2)
        self.btn_ide_conn = ttk.Button(bar2, text="Verbinden", command=self._ide_connect)
        self.btn_ide_conn.pack(side="left", padx=4)
        self.btn_ide_deploy = ttk.Button(bar2, text="MicroPython laden",
                                          command=self._ide_deploy_mp)
        self.btn_ide_deploy.pack(side="left", padx=2)
        # Linux-NPU-spezifisch: Bitstream flashen + Login (anfangs ausgeblendet)
        self.btn_ide_flash_linux = ttk.Button(bar2, text="NPU-Linux flashen",
                                               command=self._ide_flash_linux)
        self.btn_ide_login = ttk.Button(bar2, text="Anmelden (root)",
                                         command=self._ide_login)
        self.lbl_ide_hint = ttk.Label(bar2, foreground="#666",
            text="(lädt mp_board.fs + firmware.bin, dann verbunden)")
        self.lbl_ide_hint.pack(side="left", padx=6)
        if not HAVE_SERIAL:
            self.btn_ide_conn.state(["disabled"])
            self.btn_ide_deploy.state(["disabled"])

        # --- Hauptbereich: links Projektdateien, rechts Editor+Terminal ----
        main = ttk.Panedwindow(f, orient="horizontal"); main.pack(fill="both", expand=True, padx=6, pady=4)

        left = ttk.Labelframe(main, text="Projekt (.py)")
        self.lbl_ide_dir = ttk.Label(left, text="(kein Ordner)", foreground="#555", wraplength=180)
        self.lbl_ide_dir.pack(fill="x", padx=4, pady=2)
        self.ide_files = tk.Listbox(left, width=26, height=20, exportselection=False)
        self.ide_files.pack(fill="both", expand=True, padx=4, pady=2)
        self.ide_files.bind("<<ListboxSelect>>", self._ide_load_selected)
        main.add(left, weight=0)

        right = ttk.Panedwindow(main, orient="vertical"); main.add(right, weight=1)
        edframe = ttk.Labelframe(right, text="Editor")
        # Statuszeile des Syntax-Checkers (oben im Editor-Rahmen)
        self.lbl_ide_status = tk.Label(edframe, anchor="w", font=(MONO, 9),
                                       background="#1d1f21", foreground="#7f848e",
                                       text="(Syntaxpruefung: tippen oder 'Pruefen')")
        self.lbl_ide_status.pack(side="bottom", fill="x")
        self.ide_editor = tk.Text(edframe, wrap="none", font=(MONO, 10), undo=True,
                                  background="#1d1f21", foreground="#e6e6e6",
                                  insertbackground="#e6e6e6", tabs=("1c",))
        esb = ttk.Scrollbar(edframe, command=self.ide_editor.yview)
        self.ide_editor.configure(yscrollcommand=esb.set)
        esb.pack(side="right", fill="y"); self.ide_editor.pack(side="left", fill="both", expand=True)
        right.add(edframe, weight=3)
        # Farb-Tags fuers Highlighting + Markierung der Fehlerzeile
        for tag, col in HL_COLORS.items():
            self.ide_editor.tag_configure(tag, foreground=col)
        self.ide_editor.tag_configure("errline", background="#4b1f22")
        self._ide_hl_job = None
        self.ide_editor.bind("<KeyRelease>", self._ide_on_edit)

        tframe = ttk.Labelframe(right, text="Terminal (REPL / serieller Strom)")
        self._w_mpy_term = self._logbox(tframe, height=10)
        trow = ttk.Frame(tframe); trow.pack(fill="x", padx=6, pady=(0, 6))
        self.var_mpy_tx = tk.StringVar()
        ent = ttk.Entry(trow, textvariable=self.var_mpy_tx)
        ent.pack(side="left", fill="x", expand=True)
        ent.bind("<Return>", lambda _e: self._ide_send_line())
        ttk.Button(trow, text="Senden", command=self._ide_send_line).pack(side="left", padx=4)
        right.add(tframe, weight=2)

        self.bind_all("<F5>", lambda _e: self._ide_run())
        self._ide_demo()                         # mit einem Beispiel im Editor starten
        self._ide_refresh_syntax()               # erstes Einfaerben + Pruefen
        ex = os.path.join(HERE, "examples")      # Beispielordner gleich anzeigen
        if os.path.isdir(ex):
            self.ide_dir = ex
            self.lbl_ide_dir.configure(text=ex)
            self._ide_refresh_files()

    # ---- Projektverwaltung ----
    def _ide_open_examples(self):
        d = os.path.join(HERE, "examples")
        if not os.path.isdir(d):
            messagebox.showinfo("NPU Studio", f"Beispielordner fehlt:\n{d}"); return
        self.ide_dir = d
        self.lbl_ide_dir.configure(text=d)
        self._ide_refresh_files()
        self.post("mpy_term", "[Beispiele geladen – links eine Datei anklicken, dann 'Ausfuehren']\n")

    def _ide_open_project(self):
        d = filedialog.askdirectory(title="MicroPython-Projektordner wählen")
        if not d:
            return
        self.ide_dir = d
        self.lbl_ide_dir.configure(text=d)
        self._ide_refresh_files()

    def _ide_refresh_files(self):
        self.ide_files.delete(0, "end")
        if not self.ide_dir:
            return
        try:
            for name in sorted(os.listdir(self.ide_dir)):
                if name.endswith(".py"):
                    self.ide_files.insert("end", name)
        except OSError as e:
            messagebox.showerror("NPU Studio", f"Ordner nicht lesbar:\n{e}")

    def _ide_load_selected(self, _evt):
        sel = self.ide_files.curselection()
        if not sel or not self.ide_dir:
            return
        path = os.path.join(self.ide_dir, self.ide_files.get(sel[0]))
        try:
            with open(path, "r", encoding="utf-8") as fh:
                data = fh.read()
        except OSError as e:
            messagebox.showerror("NPU Studio", f"Datei nicht lesbar:\n{e}"); return
        self.ide_editor.delete("1.0", "end")
        self.ide_editor.insert("1.0", data)
        self.ide_path = path
        self._ide_refresh_syntax()

    def _ide_new(self):
        self.ide_editor.delete("1.0", "end")
        self.ide_path = None
        self._ide_refresh_syntax()

    def _ide_save(self):
        if not self.ide_path:
            return self._ide_saveas()
        self._ide_write(self.ide_path)

    def _ide_saveas(self):
        path = filedialog.asksaveasfilename(
            title="Speichern unter", defaultextension=".py",
            initialdir=self.ide_dir or HERE, filetypes=[("Python", "*.py")])
        if not path:
            return
        self._ide_write(path)
        self.ide_path = path
        if not self.ide_dir:
            self.ide_dir = os.path.dirname(path)
            self.lbl_ide_dir.configure(text=self.ide_dir)
        self._ide_refresh_files()

    def _ide_write(self, path):
        try:
            with open(path, "w", encoding="utf-8") as fh:
                fh.write(self.ide_editor.get("1.0", "end-1c"))
            self.post("mpy_term", f"[gespeichert: {os.path.basename(path)}]\n")
        except OSError as e:
            messagebox.showerror("NPU Studio", f"Speichern fehlgeschlagen:\n{e}")

    # ---- Prozessor-Schnittstelle (geteilte serielle Verbindung) ----
    def _ide_connect(self):
        # eigener Port/Baud (ttyUSB1 @ 115200) – teilt sich self.ser mit der Konsole
        if self.ser:
            self._close_serial(); return
        self._serial_open(self.var_ide_port.get().strip(),
                          self.var_ide_baud.get().strip(), log="mpy_term")

    def _ide_deploy_mp(self):
        """Bringt MicroPython aufs Board: laedt mp_board.fs fluechtig ins SRAM,
        schickt firmware.bin ueber den boot_mp-Loader (SENDPY-Handshake) und
        laesst den Port danach verbunden, sodass 'Ausfuehren' sofort geht.
        (Der Upload-Thread braucht den Port exklusiv – darum erst nach dem
        Senden via _serial_attach an die GUI uebergeben.)"""
        if not HAVE_SERIAL:
            return
        if self.ser:
            messagebox.showinfo("NPU Studio",
                "Erst trennen – der Upload nutzt den Port exklusiv."); return
        fs = os.path.abspath(os.path.join(
            HERE, "..", "..", "06_eigener_kern_doppelter_takt", "mp_board.fs"))
        fw = os.path.abspath(os.path.join(
            HERE, "..", "..", "04-eigener-mmu-kern", "python", "micropython",
            "ports", "nanosipeed", "build", "firmware.bin"))
        missing = [p for p in (fs, fw) if not os.path.isfile(p)]
        if missing:
            messagebox.showwarning("NPU Studio",
                "Datei fehlt (erst bauen):\n" + "\n".join(missing)); return
        port = self.var_ide_port.get().strip()
        try:
            baud = int(self.var_ide_baud.get())
        except ValueError:
            messagebox.showwarning("NPU Studio", "Baud ungueltig."); return
        loader = getattr(self, "var_loader", None)
        loader = loader.get().strip() if loader else DEFAULT_LOADER
        if not messagebox.askyesno("MicroPython laden",
                f"mp_board.fs fluechtig ins SRAM laden und MicroPython ueber\n"
                f"{port} @ {baud} hochladen? (dauert ~45 s)"):
            return
        self.btn_ide_deploy.state(["disabled"])

        def worker():
            try:
                self.post("mpy_term",
                          f"\n[1/3] Bitstream ins SRAM: {os.path.basename(fs)}\n")
                try:
                    p = subprocess.run([loader, "-b", DEFAULT_BOARD, fs],
                                       capture_output=True, text=True)
                except FileNotFoundError:
                    self.post("mpy_term", f"[Fehler] openFPGALoader nicht gefunden: {loader}\n")
                    return
                if p.returncode != 0:
                    self.post("mpy_term",
                              f"[Fehler] openFPGALoader Exit {p.returncode}\n{p.stderr}\n")
                    return
                time.sleep(1.0)

                try:
                    ser = serial.Serial(port, baud, timeout=0.3)
                except Exception as e:
                    self.post("mpy_term", f"[Fehler] Port {port}: {e}\n")
                    return
                app = open(fw, "rb").read()
                self.post("mpy_term",
                          f"[2/3] warte auf SENDPY ({os.path.basename(fw)}, {len(app)} B) ...\n")
                line = b""; deadline = time.time() + 8; got = False
                while time.time() < deadline:
                    c = ser.read(1)
                    if not c:
                        continue
                    line = (line + c)[-40:]
                    if b"SENDPY" in line:
                        got = True; break
                self.post("mpy_term",
                          "[SENDPY erkannt]\n" if got else "[kein SENDPY – sende trotzdem]\n")
                ser.write(struct.pack("<I", len(app))); ser.flush()
                for i in range(0, len(app), 4096):
                    ser.write(app[i:i + 4096]); ser.flush()
                self.post("mpy_term",
                          "[3/3] gesendet – warte auf MicroPython-Banner ...\n")
                time.sleep(2.0)
                # Port an die GUI uebergeben (Hauptthread) – ab jetzt liest der Reader
                self.after(0, lambda: self._serial_attach(ser, port, baud, "mpy_term"))
            finally:
                self.after(0, lambda: self.btn_ide_deploy.state(["!disabled"]))
        threading.Thread(target=worker, daemon=True).start()

    def _ide_ctrl(self, b):
        if not self.ser:
            messagebox.showinfo("NPU Studio", "Nicht verbunden (Verbinden drücken)."); return
        try:
            self.ser.write(b)
        except Exception as e:
            self.post("mpy_term", f"[TX-Fehler] {e}\n")

    def _ide_send_line(self):
        if not self.ser:
            messagebox.showinfo("NPU Studio", "Nicht verbunden."); return
        try:
            self.ser.write((self.var_mpy_tx.get() + "\r\n").encode("utf-8"))
            self.var_mpy_tx.set("")
        except Exception as e:
            self.post("mpy_term", f"[TX-Fehler] {e}\n")

    def _ide_run(self):
        """Editor-Inhalt im REPL ausfuehren – ueber den Paste-Modus (Ctrl-E/Ctrl-D),
        damit mehrzeiliger/eingerueckter Code zuverlaessig laeuft. Gesendet wird
        GEDROSSELT in kleinen Haeppchen (der RX-FIFO des Boards ist nur 16 Byte tief;
        ein ungebremster Block-Paste bei 115200 wuerde ihn ueberlaufen und den Code
        verstuemmeln). Laeuft im Thread, damit die GUI nicht einfriert.
        Im Linux-NPU-Modus geht es stattdessen ueber Datei-Download (_ide_run_linux)."""
        if self.var_ide_mode.get().startswith("Linux"):
            return self._ide_run_linux()
        if not self.ser:
            messagebox.showinfo("NPU Studio", "Nicht verbunden (Verbinden drücken)."); return
        code = self.ide_editor.get("1.0", "end-1c")
        if not code.strip():
            return
        if not self._ide_check():                # Syntax zuerst pruefen
            if not messagebox.askyesno("NPU Studio",
                    "Der Code hat einen Syntaxfehler (siehe Statuszeile).\n"
                    "Trotzdem ans Board senden?"):
                return
        data = (code.replace("\r\n", "\n").replace("\n", "\r\n")).encode("utf-8")

        def worker():
            try:
                self.ser.write(b"\r\x05"); self.ser.flush()        # Ctrl-E: Paste-Modus
                time.sleep(0.1)
                for i in range(0, len(data), 8):                   # 8-Byte-Haeppchen < FIFO-Tiefe
                    self.ser.write(data[i:i + 8]); self.ser.flush()
                    time.sleep(0.003)
                self.ser.write(b"\r\x04"); self.ser.flush()        # Ctrl-D: ausfuehren
                self.post("mpy_term", "\n[Skript an REPL gesendet]\n")
            except Exception as e:
                self.post("mpy_term", f"[TX-Fehler] {e}\n")
        threading.Thread(target=worker, daemon=True).start()

    # ---- Linux-NPU-Modus (MicroPython als Userspace-Programm) ------------
    def _ide_mode_changed(self, _evt=None):
        """Schaltet die Verbindungsleiste zwischen Bare-Metal und Linux-NPU um."""
        linux = self.var_ide_mode.get().startswith("Linux")
        self.var_ide_port.set(DEFAULT_CONSOLE_PORT)
        self.var_ide_baud.set(str(LINUX_BAUD) if linux else "115200")
        if linux:
            self.btn_ide_deploy.pack_forget()
            self.lbl_ide_hint.pack_forget()
            self.btn_ide_flash_linux.pack(side="left", padx=2)
            self.btn_ide_login.pack(side="left", padx=2)
            self.lbl_ide_hint.configure(
                text="(Editor → /prog.py, dann 'run /micropython /prog.py')")
            self.lbl_ide_hint.pack(side="left", padx=6)
            self.post("mpy_term",
                "\n[Modus: Linux-NPU – Bitstream sd_linux_npu.fs, Konsole "
                f"{LINUX_BAUD} Baud, Login {LINUX_USER}/{LINUX_PW}.\n"
                " 'NPU-Linux flashen' → 'Verbinden' → 'Anmelden' → '▶ Ausfuehren'\n"
                " laedt den Editor nach /prog.py und startet ihn nicht-interaktiv.]\n")
        else:
            self.btn_ide_flash_linux.pack_forget()
            self.btn_ide_login.pack_forget()
            self.lbl_ide_hint.pack_forget()
            self.btn_ide_deploy.pack(side="left", padx=2)
            self.lbl_ide_hint.configure(
                text="(lädt mp_board.fs + firmware.bin, dann verbunden)")
            self.lbl_ide_hint.pack(side="left", padx=6)
            self.post("mpy_term",
                "\n[Modus: Bare-Metal – mp_board.fs + firmware.bin, REPL 115200 Baud.]\n")

    def _ide_flash_linux(self):
        """Laedt sd_linux_npu.fs fluechtig ins SRAM (kein -f, NICHT ins Flash)."""
        if not os.path.isfile(SD_LINUX_NPU_FS):
            messagebox.showwarning("NPU Studio",
                "Bitstream fehlt – erst bauen mit build_sd_linux_npu.sh:\n"
                + SD_LINUX_NPU_FS); return
        if self.ser:
            messagebox.showinfo("NPU Studio",
                "Erst trennen – openFPGALoader braucht den USB-Kanal exklusiv."); return
        loader = getattr(self, "var_loader", None)
        loader = loader.get().strip() if loader else DEFAULT_LOADER
        if not messagebox.askyesno("NPU-Linux flashen",
                "sd_linux_npu.fs fluechtig ins SRAM laden?\n"
                "(ohne -f, also NICHT dauerhaft ins Flash gebrannt)"):
            return
        self.run_cmd([loader, "-b", DEFAULT_BOARD, SD_LINUX_NPU_FS], "mpy_term")
        self.post("mpy_term",
            "[Danach: Reset abwarten, dann 'Verbinden' + 'Anmelden'. "
            "Die SD-Karte muss das passende IMAGE/BOARD.DTB enthalten.]\n")

    def _ide_login(self):
        """Loggt per root/mammut an der Linux-Konsole ein (blind mit Pausen)."""
        if not self.ser:
            messagebox.showinfo("NPU Studio", "Nicht verbunden."); return
        def worker():
            try:
                self.ser.write(b"\n"); time.sleep(0.6)
                self.ser.write(LINUX_USER.encode() + b"\n"); time.sleep(0.8)
                self.ser.write(LINUX_PW.encode() + b"\n")
                self.post("mpy_term", f"[Login {LINUX_USER}/{LINUX_PW} gesendet]\n")
            except Exception as e:
                self.post("mpy_term", f"[TX-Fehler] {e}\n")
        threading.Thread(target=worker, daemon=True).start()

    def _ide_run_linux(self):
        """Linux-NPU: Editor-Inhalt per nsh 'rx' nach /prog.py laden und mit
        `run /micropython /prog.py` nicht-interaktiv starten. Der Upload pausiert
        kurz den Konsolen-Reader (er liest sonst die ACK-Bytes weg)."""
        if not self.ser:
            messagebox.showinfo("NPU Studio",
                "Nicht verbunden (erst 'NPU-Linux flashen' + 'Verbinden')."); return
        code = self.ide_editor.get("1.0", "end-1c")
        if not code.strip():
            return
        if not self._ide_check():
            if not messagebox.askyesno("NPU Studio",
                    "Der Code hat einen Syntaxfehler (siehe Statuszeile).\n"
                    "Trotzdem ans Board laden?"):
                return
        data = code.replace("\r\n", "\n").encode("utf-8")

        def worker():
            # Datei hochladen (pausiert kurz den Reader), dann starten – in DERSELBEN
            # Sitzung. Das funktioniert, weil `nsh` nach dem rx den tty-Nachlauf selbst
            # absaugt (cmd_rx in nsh.c): sonst landete die vom Kernel gepufferte Kopie
            # der empfangenen Bytes als "Eingabe" in der Zeilenbearbeitung und zerhackte
            # das run-Kommando. _linux_rx_file wartet bereits auf den sauberen Prompt.
            if not self._linux_rx_file(data, LINUX_PROG):
                return
            time.sleep(0.4)                     # Reader wieder aktiv -> kurz settlen
            try:
                self.ser.write(b"run /micropython " + LINUX_PROG.encode() + b"\r")
                self.post("mpy_term",
                          f"\n[run /micropython {LINUX_PROG}]  ({len(data)} B)\n")
            except Exception as e:
                self.post("mpy_term", f"[TX-Fehler] {e}\n")
        threading.Thread(target=worker, daemon=True).start()

    # --- rx-Protokoll (Gegenstelle zum nsh-Builtin 'rx', siehe nsh_rx.py) ---
    def _rx_read_for(self, tok, secs):
        buf = b""; end = time.time() + secs
        while time.time() < end:
            d = self.ser.read(4096)
            if d:
                buf += d
                if tok in buf:
                    return buf
        return None

    def _rx_ack(self, timeout=90.0):
        end = time.time() + timeout
        while time.time() < end:
            b = self.ser.read(1)
            if not b:
                continue
            if b[0] == 0x06:
                return True       # ACK
            if b[0] == 0x15:
                return False      # NAK
        return None               # Timeout

    def _rx_send(self, payload, label, tries=60):
        for _ in range(tries):
            self.ser.write(payload); self.ser.flush()
            ack = self._rx_ack()
            if ack is True:
                return True
            if ack is None:
                self.post("mpy_term", f"[Fehler] kein ACK ({label})\n"); return False
            time.sleep(0.02)      # NAK -> kurz warten, neu senden
        self.post("mpy_term", f"[Fehler] zu viele NAK ({label})\n"); return False

    def _linux_rx_file(self, data, dest):
        """Datei per 'rx' aufs Board schieben. Meldet sich zuvor an, falls noetig."""
        size = len(data); fcrc = zlib.crc32(data) & 0xFFFFFFFF
        self._rx_pause.set(); time.sleep(0.05)
        try:
            ser = self.ser
            ser.reset_input_buffer()
            # an die Shell kommen (Login nur falls noetig)
            ser.write(b"\r"); time.sleep(0.4)
            pre = ser.read(4096)
            if b"login:" in pre or b"nanosipeed:/#" not in pre:
                self.post("mpy_term", "[melde an ...]\n")
                if b"login:" not in pre:
                    self._rx_read_for(b"login:", 20)
                ser.write(LINUX_USER.encode() + b"\r"); self._rx_read_for(b"Password", 5)
                ser.write(LINUX_PW.encode() + b"\r")
                if not self._rx_read_for(b"nanosipeed:/#", 12):
                    ser.write(b"\r")
                    if not self._rx_read_for(b"nanosipeed:/#", 6):
                        self.post("mpy_term",
                            "[Fehler] kein Shell-Prompt (angemeldet? Board gebootet?)\n")
                        return False
            # rx ausloesen
            ser.write(b"rx " + dest.encode() + b"\r")
            if not self._rx_read_for(b"NSH-RX-READY", 10):
                self.post("mpy_term", "[Fehler] keine NSH-RX-READY-Marke vom Board\n")
                return False
            time.sleep(0.2); ser.reset_input_buffer()
            ser.timeout = 0.2
            # Header [size:4][fcrc:4][hcrc:4]
            hbase = struct.pack("<II", size, fcrc)
            header = hbase + struct.pack("<I", zlib.crc32(hbase) & 0xFFFFFFFF)
            if not self._rx_send(header, "Header"):
                return False
            off = 0
            while off < size:
                chunk = data[off:off + 4096]
                frame = (struct.pack("<H", len(chunk)) + chunk
                         + struct.pack("<I", zlib.crc32(chunk) & 0xFFFFFFFF))
                if not self._rx_send(frame, f"Offset {off}"):
                    return False
                off += len(chunk)
            ser.timeout = 0.3
            res = self._rx_read_for(b"NSH-RX-OK", 30) or self._rx_read_for(b"NSH-RX-FAIL", 2)
            ok = bool(res) and b"NSH-RX-OK" in res
            if ok:
                # Auf den zurueckkehrenden Shell-Prompt warten, BEVOR _ide_run_linux
                # `run ...` schickt – sonst verschlingt die nsh-Zeilenbearbeitung die
                # noch fliegende RX-OK-Meldung und zerhackt das Kommando.
                self._rx_read_for(b"nanosipeed:/#", 5)
                time.sleep(0.3)
            self.post("mpy_term",
                      f"[Upload {dest}: {'OK' if ok else 'FEHLER'}, {size} B]\n")
            return ok
        except Exception as e:
            self.post("mpy_term", f"[rx-Fehler] {e}\n"); return False
        finally:
            try:
                self.ser.timeout = 0.1
            except Exception:
                pass
            self._rx_pause.clear()

    def _ide_demo(self):
        self.ide_editor.delete("1.0", "end")
        self.ide_editor.insert("1.0",
            "# NPU-Demo – laeuft im MicroPython-REPL auf dem Board.\n"
            "# Voraussetzung: MicroPython mit modnpu geladen (build_mp_board.sh + firmware.bin).\n"
            "import npu\n"
            "print('selftest:', npu.selftest())\n"
            "print('acc     :', npu.acc([1,2,3,4],[1,1,1,1]))\n"
            "print('dot >>2 :', npu.dot([10,10,10,10],[1,1,1,1],2))\n"
            "print('cell x.5:', npu.cell([1,2,3,4],[1,1,1,1],0x40000000,0))\n")
        self._ide_refresh_syntax()

    # ---- Syntax-Highlighting + Checker -----------------------------------
    def _ide_on_edit(self, _evt=None):
        # entprellt: erst 250 ms nach der letzten Taste neu einfaerben/pruefen
        if self._ide_hl_job is not None:
            self.after_cancel(self._ide_hl_job)
        self._ide_hl_job = self.after(250, self._ide_refresh_syntax)

    def _ide_refresh_syntax(self):
        self._ide_hl_job = None
        self._ide_highlight()
        self._ide_check()

    def _ide_highlight(self):
        ed = self.ide_editor
        for tag in HL_COLORS:
            ed.tag_remove(tag, "1.0", "end")
        text = ed.get("1.0", "end-1c")
        for ln, line in enumerate(text.split("\n"), start=1):
            for m in HL_RE.finditer(line):
                grp = m.lastgroup
                if grp == "name":                       # Woerter: nur echte Keywords/Builtins
                    w = m.group()
                    if w in PY_KEYWORDS:
                        grp = "kw"
                    elif w in PY_BUILTINS:
                        grp = "builtin"
                    else:
                        continue
                ed.tag_add(grp, f"{ln}.{m.start()}", f"{ln}.{m.end()}")

    def _ide_check(self, announce=False):
        """Prueft den Editor-Inhalt mit dem CPython-Parser (compile(..., 'exec')).
        Das deckt Syntaxfehler zuverlaessig ab; MicroPython teilt dieselbe
        Grammatik. Markiert die Fehlerzeile und schreibt die Meldung in die
        Statuszeile. Gibt True zurueck, wenn der Syntax passt."""
        ed = self.ide_editor
        ed.tag_remove("errline", "1.0", "end")
        code = ed.get("1.0", "end-1c")
        if not code.strip():
            self.lbl_ide_status.configure(text="(leer)", foreground="#7f848e")
            return True
        try:
            compile(code, self.ide_path or "<editor>", "exec")
        except SyntaxError as e:
            ln = e.lineno or 1
            ed.tag_add("errline", f"{ln}.0", f"{ln}.end")
            ed.see(f"{ln}.0")
            self.lbl_ide_status.configure(
                text=f"✗ Syntaxfehler Zeile {ln}: {e.msg}", foreground="#e06c75")
            if announce:
                messagebox.showerror("Syntaxfehler", f"Zeile {ln}: {e.msg}")
            return False
        except Exception as e:                           # z.B. null bytes
            self.lbl_ide_status.configure(text=f"✗ {e}", foreground="#e06c75")
            return False
        self.lbl_ide_status.configure(text="✓ Syntax OK", foreground="#98c379")
        if announce:
            messagebox.showinfo("NPU Studio", "Syntax OK – keine Fehler gefunden.")
        return True

    # ---- gemeinsame Helfer -----------------------------------------------
    def _logbox(self, parent, height=16):
        frame = ttk.Frame(parent); frame.pack(fill="both", expand=True, padx=8, pady=6)
        txt = tk.Text(frame, height=height, wrap="word", font=(MONO, 9),
                      background="#111", foreground="#d8d8d8", insertbackground="#d8d8d8")
        sb = ttk.Scrollbar(frame, command=txt.yview)
        txt.configure(yscrollcommand=sb.set, state="disabled")
        sb.pack(side="right", fill="y"); txt.pack(side="left", fill="both", expand=True)
        return txt

    def _pick(self, var, types):
        p = filedialog.askopenfilename(filetypes=types)
        if p:
            var.set(p)

    # ======================================================================
    # Tab: Hilfe
    # ======================================================================
    def _show_help(self):
        try:
            self.nb.select(self.f_help)
        except Exception:
            pass

    def _build_help(self, f):
        frame = ttk.Frame(f); frame.pack(fill="both", expand=True, padx=10, pady=8)
        txt = tk.Text(frame, wrap="word", font=(SANS, 10),
                      background="#fbfbfb", foreground="#1b1b1b",
                      padx=10, pady=8, cursor="arrow")
        sb = ttk.Scrollbar(frame, command=txt.yview)
        txt.configure(yscrollcommand=sb.set)
        sb.pack(side="right", fill="y"); txt.pack(side="left", fill="both", expand=True)

        txt.tag_configure("h1", font=(SANS, 15, "bold"),
                          foreground="#0a3d62", spacing1=10, spacing3=6)
        txt.tag_configure("h2", font=(SANS, 12, "bold"),
                          foreground="#0a5", spacing1=10, spacing3=4)
        txt.tag_configure("b", font=(SANS, 10, "bold"))
        txt.tag_configure("code", font=(MONO, 10), background="#eef0f2")
        txt.tag_configure("warn", foreground="#b02020", font=(SANS, 10, "bold"))

        def add(s, *tags):
            txt.insert("end", s, tags if tags else ())

        add("NPU Studio – Hilfe\n", "h1")
        add("Eine kleine IDE fuer den INT8-NPU auf dem Tang Nano 20K. Fuenf "
            "Arbeitsbereiche plus diese Hilfe. Alles laeuft bewusst auch ohne "
            "TensorFlow, ohne openFPGALoader und ohne angeschlossenes Board – "
            "fehlende Funktionen sind dann deaktiviert und sagen, was fehlt.\n")

        add("Die zwei Betriebsarten der MicroPython-IDE\n", "h2")
        add("Oben im IDE-Tab waehlst du ", "b")
        add("Modus", "code")
        add(":\n")
        add("• Bare-Metal", "b")
        add(" – MicroPython laeuft direkt auf dem RV32-Kern (Bitstream "); add("mp_board.fs", "code")
        add("). Verbindung ueber "); add("/dev/ttyUSB1 @ 115200", "code")
        add(". 'MicroPython laden' spielt den Bitstream ins SRAM und schiebt "
            "firmware.bin nach; 'Ausfuehren' schickt den Editor-Code ueber den "
            "REPL-Paste-Modus (Ctrl-E/Ctrl-D).\n")
        add("• Linux-NPU", "b")
        add(" – der eigene Linux-Kern mit NPU (Bitstream "); add("sd_linux_npu.fs", "code")
        add("). MicroPython ist ein Userspace-Programm im Kernel-Image und "
            "spricht die NPU ueber "); add("/dev/mem", "code")
        add(" an. Konsole: "); add("/dev/ttyUSB1 @ 1777778", "code")
        add(" (48 MHz/27). Hier wird der Editor-Code als Datei nach ")
        add("/prog.py", "code"); add(" geladen und mit ")
        add("run /micropython /prog.py", "code")
        add(" nicht-interaktiv gestartet.\n")

        add("Linux-NPU in 4 Schritten\n", "h2")
        add("1. ", "b"); add("NPU-Linux flashen", "code")
        add(" – laedt sd_linux_npu.fs fluechtig ins SRAM (kein -f). Die SD-Karte "
            "muss das passende IMAGE und BOARD.DTB tragen (per Tab 'Flashen & "
            "Deploy' bzw. sdput.py aufgespielt).\n")
        add("2. ", "b"); add("Verbinden", "code")
        add(" – oeffnet die Konsole mit 1777778 Baud. Du siehst Bootlog und ")
        add("nanosipeed login:", "code"); add(".\n")
        add("3. ", "b"); add("Anmelden (root)", "code")
        add(" – schickt root / mammut. Alternativ im Terminal unten selbst tippen.\n")
        add("4. ", "b"); add("\u25b6 Ausfuehren (F5)", "code")
        add(" – laedt den Editor-Inhalt per nsh-Builtin 'rx' nach /prog.py "
            "(blockweise mit CRC + ACK) und startet ihn. Die Ausgabe erscheint "
            "im Terminal und – fuer NPU-/logits-Zeilen – zusaetzlich im Tab "
            "'NPU-Info'.\n")

        add("Serielle Konsole\n", "h2")
        add("Das Terminal unten im IDE-Tab und der eigene Tab 'Konsole' zeigen "
            "denselben seriellen Strom (geteilte Verbindung). Unten kannst du "
            "Zeilen tippen und abschicken – etwa Login-Daten, ")
        add("peek ADR", "code"); add(", "); add("poke ADR WERT", "code")
        add(" oder "); add("ls /mnt", "code"); add(".\n")

        add("Flashen: SRAM vs. Flash\n", "h2")
        add("In SRAM laden", "b")
        add(" ist fluechtig – nach dem Stromausfall ist der alte Stand zurueck; "
            "ideal zum Ausprobieren. ")
        add("In Flash brennen (-f) ist dauerhaft", "warn")
        add(" und ueberschreibt den gespeicherten Bitstream. Nur bewusst nutzen.\n")

        add("Modell → NPU-Parameter\n", "h2")
        add("Der Tab 'Modell' zieht aus einem INT8-TFLite-Modell die "
            "NPU-Parameter (M0, Shift, Zero-Points, Bias) und schreibt sie bit-"
            "genau als C-Header. Ohne TensorFlow bleibt die rein-numpy-Quant-Logik "
            "nutzbar; TFLite wird nur fuer den Import echter .tflite-Dateien "
            "gebraucht.\n")

        add("NPU-Registerkarte\n", "h2")
        add("Tab 'NPU-Info' listet die MMIO-Register (Basis 0x0200E000) und "
            "spiegelt NPU-/Inferenzzeilen aus der Konsole. ")
        add("npu.selftest()", "code")
        add(" prueft die Hardware-MAC; ")
        add("npu.dot(a, w, shift)", "code")
        add(" und "); add("npu.cell(a, w, m0, zp)", "code")
        add(" rechnen INT8-Produkte mit gemm/TFLite-Requant.\n")

        add("Wenn etwas klemmt\n", "h2")
        add("• 'Could not configure port' auf ttyUSB0: das ist der JTAG-Kanal, "
            "kein UART – nimm ttyUSB1.\n")
        add("• openFPGALoader meldet 'no device': laeuft noch ein Terminal auf "
            "dem Port? Erst 'Trennen', dann flashen.\n")
        add("• Kein Shell-Prompt nach Login: Board frisch gebootet? Reset "
            "abwarten, dann erneut 'Anmelden'.\n")
        add("• Upload bricht mit NAK/kein ACK ab: Baud 1777778 gesetzt? Richtiger "
            "Bitstream (sd_linux_npu.fs) im SRAM?\n")
        add("• pyserial fehlt: "); add("pip install pyserial", "code"); add(".\n")

        add("Windows / macOS\n", "h2")
        add("Die IDE laeuft auf Windows, macOS und Linux (Tkinter + pyserial).\n")
        add("• Ports heissen auf Windows "); add("COM3, COM4 …", "code")
        add(", auf macOS "); add("/dev/tty.usbserial-…", "code")
        add(". Das Board meldet zwei Ports; der zweite ist die UART-Konsole "
            "(der erste ist JTAG). Oben rechts mit ⟳ auffrischen und aus der "
            "Liste waehlen – die Voreinstellung tippt den zweiten automatisch.\n")
        add("• openFPGALoader muss im PATH liegen (oder als "); add("openFPGALoader.exe", "code")
        add(" unter "); add(r"C:\oss-cad-suite\bin", "code")
        add("); den vollen Pfad kann man im Flash-Tab eintragen.\n")
        add("• Hohe Baudrate (1777778): der USB-Seriell-Treiber muss sie "
            "unterstuetzen. Falls Windows sie ablehnt, hilft der FTDI-/CH34x-"
            "Herstellertreiber statt des generischen CDC-Treibers.\n")

        txt.configure(state="disabled")

    def _on_close(self):
        self._close_serial()
        self.destroy()


if __name__ == "__main__":
    app = NpuStudio()
    app.mainloop()
