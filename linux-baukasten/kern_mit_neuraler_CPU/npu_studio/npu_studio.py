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
import queue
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
DEFAULT_LOADER = os.path.expanduser("~/oss-cad-suite/bin/openFPGALoader")


class NpuStudio(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title("NPU Studio – Tang Nano 20K INT8-Beschleuniger")
        self.geometry("1040x720")
        self.ui_q = queue.Queue()        # ("target", text) aus Threads -> Main
        self.ser = None
        self.ser_reader = None
        self.ser_stop = threading.Event()
        self.layers = []                 # zuletzt extrahierte NpuLayer
        self.ide_dir = None              # aktuelles MicroPython-Projektverzeichnis
        self.ide_path = None             # aktuell geoeffnete .py-Datei

        nb = ttk.Notebook(self)
        self.f_model = ttk.Frame(nb)
        self.f_flash = ttk.Frame(nb)
        self.f_ide = ttk.Frame(nb)
        self.f_con = ttk.Frame(nb)
        self.f_npu = ttk.Frame(nb)
        nb.add(self.f_model, text="  Modell  ")
        nb.add(self.f_flash, text="  Flashen & Deploy  ")
        nb.add(self.f_ide, text="  MicroPython-IDE  ")
        nb.add(self.f_con, text="  Konsole  ")
        nb.add(self.f_npu, text="  NPU-Info  ")
        nb.pack(fill="both", expand=True)

        self._build_model(self.f_model)
        self._build_flash(self.f_flash)
        self._build_console(self.f_con)
        self._build_npu(self.f_npu)
        self._build_ide(self.f_ide)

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
        self.var_dport = tk.StringVar(value="/dev/ttyUSB1")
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
        port = self.cmb_port.get().strip()
        if not port:
            messagebox.showwarning("NPU Studio", "Keinen Port gewaehlt."); return
        try:
            self.ser = serial.Serial(port, int(self.var_baud.get()), timeout=0.1)
        except Exception as e:
            messagebox.showerror("NPU Studio", f"Oeffnen fehlgeschlagen:\n{e}"); return
        self.ser_stop.clear()
        self.ser_reader = threading.Thread(target=self._serial_worker, daemon=True)
        self.ser_reader.start()
        self.btn_conn.configure(text="Trennen")
        self.post("console", f"[verbunden: {port} @ {self.var_baud.get()}]\n")

    def _close_serial(self):
        self.ser_stop.set()
        try:
            if self.ser:
                self.ser.close()
        except Exception:
            pass
        self.ser = None
        self.btn_conn.configure(text="Verbinden")
        self.post("console", "[getrennt]\n")

    def _serial_worker(self):
        buf = b""
        while not self.ser_stop.is_set() and self.ser:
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
        self.btn_ide_conn = ttk.Button(bar, text="Verbinden", command=self._ide_connect)
        self.btn_ide_conn.pack(side="left")
        ttk.Button(bar, text="▶ Ausführen (F5)", command=self._ide_run).pack(side="left", padx=2)
        ttk.Button(bar, text="Stop (Ctrl-C)", command=lambda: self._ide_ctrl(b"\x03")).pack(side="left", padx=2)
        ttk.Button(bar, text="Soft-Reset (Ctrl-D)", command=lambda: self._ide_ctrl(b"\x04")).pack(side="left", padx=2)
        ttk.Button(bar, text="NPU-Demo einfügen", command=self._ide_demo).pack(side="left", padx=8)
        if not HAVE_SERIAL:
            self.btn_ide_conn.state(["disabled"])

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
        self.ide_editor = tk.Text(edframe, wrap="none", font=("monospace", 10), undo=True,
                                  background="#1d1f21", foreground="#e6e6e6",
                                  insertbackground="#e6e6e6", tabs=("1c",))
        esb = ttk.Scrollbar(edframe, command=self.ide_editor.yview)
        self.ide_editor.configure(yscrollcommand=esb.set)
        esb.pack(side="right", fill="y"); self.ide_editor.pack(side="left", fill="both", expand=True)
        right.add(edframe, weight=3)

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

    def _ide_new(self):
        self.ide_editor.delete("1.0", "end")
        self.ide_path = None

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
        # nutzt Port/Baud aus dem Konsole-Tab; selbe self.ser wie das Terminal dort
        self._toggle_serial()
        self.btn_ide_conn.configure(text="Trennen" if self.ser else "Verbinden")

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
        verstuemmeln). Laeuft im Thread, damit die GUI nicht einfriert."""
        if not self.ser:
            messagebox.showinfo("NPU Studio", "Nicht verbunden (Verbinden drücken)."); return
        code = self.ide_editor.get("1.0", "end-1c")
        if not code.strip():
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

    # ---- gemeinsame Helfer -----------------------------------------------
    def _logbox(self, parent, height=16):
        frame = ttk.Frame(parent); frame.pack(fill="both", expand=True, padx=8, pady=6)
        txt = tk.Text(frame, height=height, wrap="word", font=("monospace", 9),
                      background="#111", foreground="#d8d8d8", insertbackground="#d8d8d8")
        sb = ttk.Scrollbar(frame, command=txt.yview)
        txt.configure(yscrollcommand=sb.set, state="disabled")
        sb.pack(side="right", fill="y"); txt.pack(side="left", fill="both", expand=True)
        return txt

    def _pick(self, var, types):
        p = filedialog.askopenfilename(filetypes=types)
        if p:
            var.set(p)

    def _on_close(self):
        self._close_serial()
        self.destroy()


if __name__ == "__main__":
    app = NpuStudio()
    app.mainloop()
