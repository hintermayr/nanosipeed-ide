# T7 – NPU Studio: Your Own IDE

The six stations from [T6](T6-modell-aufs-board.md) – training, quantizing, pulling
parameters, building, flashing, debugging – can each be handled individually on the command line. But
a small workbench that bundles everything in one place is more convenient: **NPU Studio**, a
desktop IDE in Python/Tkinter that maps exactly this Volume 4 workflow.

## T7.1 – Six tabs for the whole path

```mermaid
flowchart LR
  subgraph IDE["NPU Studio (Tkinter)"]
    M["① Model<br/>read .tflite / train mini-CNN<br/>→ parameters → C header"]
    F["② Flash & Deploy<br/>openFPGALoader (SRAM/Flash)<br/>Serial→SD (sdput.py)"]
    P["③ MicroPython IDE<br/>editor + highlighting + syntax checker<br/>bare-metal OR Linux NPU"]
    K["④ Console<br/>serial terminal (pyserial)"]
    N["⑤ NPU Info<br/>register card + live-parsed [NPU]/logits=/argmax="]
    H["⑥ Help<br/>quick guide + troubleshooting"]
  end
  M --> F --> P --> K --> N --> H
```

| Tab | What it does | Corresponds in [T6](T6-modell-aufs-board.md) to |
|---|---|---|
| **Model** | read in a `.tflite` *or* train a mini-CNN, extract quant parameters, export a C header | stations ①–③ |
| **Flash & Deploy** | bitstream to SRAM/Flash; firmware/kernel/DTB via Serial→SD | stations ⑤–⑥ |
| **MicroPython IDE** | Python editor with highlighting + syntax checker, project management; two modes: **bare-metal** (MicroPython *instead of* Linux) and **Linux NPU** (MicroPython *under* Linux, NPU via `/dev/mem`) | [KT46](KT46-micropython-npu.md) + the Linux path from T7.10 |
| **Console** | serial terminal to the board | debugging |
| **NPU Info** | register card as a reference + live capture of the `[NPU]` lines | the monitor from T6.8 |
| **Help** | quick guide for both modes, flash safety, troubleshooting – right in the IDE | — (T7.11) |

## T7.2 – `quantize.py`: the computational heart (usable without a GUI)

The most important part of the IDE is not a GUI at all, but an importable, pure NumPy module.
`quantize.py` contains the **bit-exact** TFLite/gemmlowp requantization from
[T2](T2-tflite-int8-quantisierung.md) – the same `srdhm`/`rdbpot`/`mbqm`/`quantize_multiplier`
that `npu_requant.v` ([T4](T4-npu-hardware.md)) and the co-sim generators
([T5](T5-npu-treiber-cosim.md)) also use. It runs without a window too:

```bash
python3 quantize.py model.tflite npu_model.h      # CLI, kein TensorFlow nötig zum Rechnen
```

For each layer, the generated header stores:

```c
// npu_model.h  (generiert)
static const int32_t L0_M0;              static const int8_t  L0_SHIFT;
static const int32_t L0_OUTZP;
static const int8_t  L0_W[OUT][LEN/4];   // 4er-gepackte INT8 wie npu_pack4
static const int32_t L0_BIAS[OUT];
// ... L1, L2 ...
```

With it, the board code from [T6](T6-modell-aufs-board.md) calls `npu_cell()`/`npu_run_batch()`
from `npu.h`. `im2col` and the layer loop stay with the RISC-V core – per call, the NPU computes
**one** dot product. That this module runs without a GUI and without TensorFlow is
deliberate: the quant math is testable and reusable, not buried in a GUI.

## T7.3 – Graceful degradation: runs a little everywhere

An IDE that only starts with a perfectly installed environment is useless. NPU Studio
**requires only `tkinter`** (Python standard library). Everything else is optional and, when
it is missing, is cleanly switched off – the status line at the bottom shows what is present:

| Function | needs | without … |
|---|---|---|
| read `.tflite` / train mini-CNN | `tensorflow` / `tflite-runtime` | tab shows "no backend"; the quant computation runs anyway (NumPy) |
| Console / Serial→SD deploy | `pyserial` | terminal disabled |
| flash bitstream | `openFPGALoader` on the path | adjust the path field |

So on a bare Python you can compute the quant parameters and export headers even
when neither TensorFlow nor a board is present. It is exactly this robustness that turns a
hobby script into a tool.

**On all three systems.** Because the entire substrate (Tkinter, `pyserial`, subprocesses) is
cross-platform, NPU Studio runs under **Windows** and **macOS** just as it does under
Linux. The IDE encapsulates the only three differences itself: the path to `openFPGALoader`
(on Windows `openFPGALoader.exe` from the `PATH` or `C:\oss-cad-suite\bin`), the
name of the serial port (Windows `COM3/COM4…`, macOS `/dev/tty.usbserial-…`, Linux
`/dev/ttyUSB1`) and the font families. The board reports two ports; the second is the
UART console – the default guesses it automatically, and with **⟳** you can pick one from the
list at any time. The only Windows pitfall is the high console baud rate (1 777 778):
it needs a USB serial driver that allows odd rates (the manufacturer's driver rather than the
generic CDC driver). The Help tab summarizes this under "Windows / macOS".

## T7.4 – How the GUI works internally (thread safety)

A detail that affects every serious desktop GUI and that NPU Studio solves cleanly:
**Tkinter is not thread-safe.** But the serial reader runs in its own thread,
and `openFPGALoader`/builds run as subprocesses. Anyone who touches a widget directly from a
foreign thread gets crashes.

The solution is a **single queue pump**:

```mermaid
flowchart LR
  SER["serial reader thread"] -->|put| Q["ui_q (Queue)"]
  SUB["subprocess output"] -->|put| Q
  Q -->|"_pump every 50 ms"| MAIN["main thread<br/>writes to widgets"]
  MAIN -->|"[NPU]/logits=/argmax="| LIVE["NPU Info mirrors live"]
```

Foreign threads only put messages into the queue; a `_pump` that reschedules itself every 50 ms
drains it **in the main thread** into the right widgets. Console lines that match
`[NPU]`, `logits=`, `argmax=` or `[PROF]` are additionally mirrored into the NPU Info tab.
This keeps the interface smooth and crash-free.

## T7.5 – The NPU Info tab meets the monitor firmware

The *NPU Info* tab is the live connection to the board. It shows the register card from
[T4](T4-npu-hardware.md) as a reference and, at the push of a button, sends the monitor commands from
[T6](T6-modell-aufs-board.md) (`npu?`, `npu!`) over the console. The responses of the
monitor firmware `npu_mon.c` (`[NPU] …` lines) end up parsed in the window:

```
> npu?
[NPU] STATUS=0x0  NCHUNK=1  CFG=0x0
[NPU] ACC=0  RESULT=0  M0=0  BIAS=0  OUT_ZP=0  RQSHIFT=0  NBATCH=1
> npu!
[NPU] ACC=10  RESULT=10  -> PASS
```

> Important: this small board top (`soc_npu_board`) is clocked at 27 MHz, so set the **console to
> 115200 baud**. Without the monitor firmware, the tab only shows the lines that are output
> anyway (e.g. `logits=`/`argmax=` of an inference firmware).

## T7.6 – Honest status

- Quant math, header export and driver are proven **bit-exact in simulation**
  (MLP/Conv/full-CNN co-sim, [T5](T5-npu-treiber-cosim.md)).
- The **run on real hardware** is achieved: MicroPython talks to the NPU both
  bare-metal and **under our own Linux kernel** (via `/dev/mem`) – a Python program downloaded
  via the IDE computes on the board (see T7.10, demo).
- A **real trained `.tflite`** from TensorFlow/Keras is still pending (TensorFlow is
  not installed in the development environment); the training and PTQ chain has, however, already
  been run in pure NumPy ([T5](T5-npu-treiber-cosim.md)).
- **Area catch:** NPU + forwarding-pipeline core do not fit together on the GW2AR-18.
  The Linux SoC with NPU (`sd_linux_npu.fs`) therefore takes the interlock core, drops the
  co-processor and pipelines the requantization (see [T4](T4-npu-hardware.md), T4.6
  and T7.10).

The two files of the IDE:

- `npu_studio.py` – the Tkinter IDE (six tabs, thread-safe queue pump).
- `quantize.py` – `.tflite` → NPU parameters → C header, bit-exact; also as a CLI.

## T7.7 – A session in NPU Studio (tab by tab)

What does the workflow from [T6](T6-modell-aufs-board.md) feel like in the IDE? A typical
session:

**Tab *Model*.** Either "open `.tflite`" (a ready quantized model) or
"train mini-CNN" (only with a TensorFlow backend). The IDE shows the layers, the
extracted quant parameters (`M0`, `shift`, `OUT_ZP`, `BIAS`) per layer and offers
"export header" → writes `npu_model.h`.

```
Modell: mnist_cnn_int8.tflite
 L0 Conv  M0=1319413953  shift=-9  zp=-128   W: 4×[9 Wörter]
 L1 Conv  M0=1486032011  shift=-8  zp=-128   W: 8×[9 Wörter]
 L2 Dense M0=1072694128  shift=-7  zp= 10    W: 10×[98 Wörter]
 [Header exportieren]  → npu_model.h (342 Zeilen)
```

**Tab *Flash & Deploy*.** Set the path to `openFPGALoader`, choose the `.fs`, "SRAM" or "Flash".
Below it the Serial→SD area (`sdput.py`): choose file, target (`IMAGE`/`BOARD.DTB`),
"send".

**Tab *Console*.** Choose the port (`/dev/ttyUSB0`) and baud rate (115200), connect. A normal
terminal – inputs go to the board, outputs appear.

**Tab *NPU Info*.** The register card as a reference, buttons for `npu?`/`npu!`, and below it the
live capture: every `[NPU]`, `logits=` or `argmax=` line from the console appears here
parsed – you watch the NPU "think".

## T7.8 – Why Python/Tkinter (and not a web frontend)?

A deliberate decision: Tkinter is included in **every** Python installation, needs no
browser, no server, no `npm` dependencies. For a hardware tool that uses
`pyserial` and subprocesses (`openFPGALoader`) anyway, "everything in one Python process" is the most
robust approach – you start `python3 npu_studio.py` and it runs, even offline, even on a
Raspberry Pi at the board. The quant math (`quantize.py`) is separate from it and is pure NumPy,
so it is testable and scriptable even without a GUI. Separation of computation and interface – the same
discipline as the HW/SW separation in the rest of the project.

## T7.9 – The MicroPython IDE: write, check, onto the board

The fifth tab is a small programming IDE for exactly the path from
[KT46](KT46-micropython-npu.md): write Python code that calls the NPU on the bare-metal
MicroPython – and all of it without a command line. Three parts:

```mermaid
flowchart LR
  subgraph T["MicroPython IDE tab"]
    E["Editor<br/>highlighting + syntax checker"]
    L["project list (.py)<br/>+ examples"]
    R["Terminal (REPL)<br/>serial capture"]
  end
  L -->|"click a file"| E
  E -->|"▶ Run"| R
```

**Syntax highlighting.** The editor colors the code line by line and debounces (250 ms
after the last key) so that typing stays smooth. Strings and comments
take precedence – so a `def` *inside* a string is not colored as a keyword:

| Color | Category |
|---|---|
| purple | keywords (`import`, `for`, `def`, `return`, …) |
| green | strings |
| gray | comments |
| orange | numbers (also `0x…` hex, e.g. `M0 = 0x40000000`) |
| blue | builtins (`print`, `range`, `len`, …) |
| yellow | decorators (`@…`) |

**Syntax checker.** Before sending, the IDE checks the code with the CPython parser
(`compile(code, …, "exec")`). MicroPython shares the same grammar, so real
syntax errors are reliably detected – **before** half-finished code confuses the board. A
status line under the editor shows `✓ Syntax OK` (green) or `✗ Syntaxfehler Zeile N: …`
(red) and highlights the faulty line. This runs automatically while typing and when loading
a file, and additionally at the push of the "Check" button. "▶ Run" checks first and asks on
an error, instead of sending broken code.

**One-click deploy.** The real crux is getting MicroPython onto the board
at all. `mp_board.fs` is only a **loader**: after reset it announces itself with
`SENDPY` and waits for the MicroPython firmware. The **"load MicroPython"** button does
the whole chain automatically:

```mermaid
sequenceDiagram
  participant IDE as NPU Studio
  participant FPGA as Tang Nano 20K
  participant MP as MicroPython (SDRAM)
  IDE->>FPGA: openFPGALoader mp_board.fs (SRAM, fluechtig)
  FPGA-->>IDE: "SENDPY" (boot_mp-Loader wartet)
  IDE->>FPGA: [Laenge u32][firmware.bin, 4-KiB-Bloecke]
  FPGA->>MP: ins SDRAM kopieren, dorthin springen
  MP-->>IDE: MicroPython-Banner + >>>
  Note over IDE,MP: Port bleibt verbunden, "Ausfuehren" geht sofort
```

Two pitfalls the tab deliberately avoids:

- **Right port.** MicroPython talks over **`/dev/ttyUSB1` @ 115200**. `/dev/ttyUSB0`
  is the FT2232's **JTAG channel** and cannot be opened as a UART – the attempt
  ends in "Could not configure port: Input/output error". The IDE therefore has its own
  port/baud fields, preset to ttyUSB1/115200.
- **Throttled sending.** The board's receive FIFO is only **16 bytes** deep. An
  unthrottled block paste at 115200 would overflow it and corrupt the code. "Run"
  therefore sends the editor contents in MicroPython paste mode (`Ctrl-E`/`Ctrl-D`) in
  **8-byte chunks** with short pauses, in its own thread.

Four examples are included (the "Examples" button): NPU basics (`selftest`/`acc`),
Shift+ReLU+saturation, gemmlowp requant (`cell` with `M0`/shift/bias/zero point) and a
whole FC layer in Python. The complete path – load bitstream, upload firmware,
run example – was carried out **on real hardware** (`selftest: True`,
`acc: 10`, `cell ×0.5: 5`).

> Note: this is **bare-metal** MicroPython – it runs *instead of* Linux on the RISC-V,
> not *under* Linux. The second path – MicroPython as a userspace program **under** our
> own Linux kernel, with `/dev/mem` access to the NPU – is unlocked by the same tab via a
> mode selector; it is the topic of T7.10.

## T7.10 – Linux NPU mode: programming MicroPython UNDER Linux

At the top of the IDE tab sits a **mode** selector. If it is set to *bare-metal*, everything from T7.9 applies.
If it is set to *Linux NPU*, the IDE programs an entirely different processor: our own
**Linux SoC with NPU** (bitstream `sd_linux_npu.fs`). There, MicroPython is not a firmware blob,
but a **userspace program in the kernel image** that talks to the NPU over `/dev/mem` –
exactly the chain from [KT46](KT46-micropython-npu.md), now under real Linux.

This bitstream is the area-tamed variant from [T4](T4-npu-hardware.md) (T4.6): interlock core
instead of forwarding pipeline, **no** co-processor, **pipelined** requantization – only this way
do the core *and* the NPU fit together on the GW2AR-18. The core is clocked at 48 MHz, so the console
therefore runs at **48 MHz/27 = 1 777 778 baud** (not 115200 as in bare-metal).

The "screenshot" figure shows the tab in Linux NPU mode – toolbar, mode selector,
editor with colored demo code and the terminal with the real board output:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 900 540" font-family="DejaVu Sans, Arial">
  <rect x="0" y="0" width="900" height="540" fill="#ececec" stroke="#b7b7b7"/>
  <!-- Tableiste -->
  <g font-size="12" fill="#333">
    <rect x="0" y="0" width="900" height="26" fill="#dcdcdc"/>
    <rect x="236" y="2" width="128" height="24" fill="#f6f6f6" stroke="#b7b7b7"/>
    <text x="70" y="17" text-anchor="middle">Model</text>
    <text x="175" y="17" text-anchor="middle">Flash &amp; Deploy</text>
    <text x="300" y="17" text-anchor="middle" font-weight="bold">MicroPython IDE</text>
    <text x="410" y="17" text-anchor="middle">Console</text>
    <text x="505" y="17" text-anchor="middle">NPU Info</text>
    <text x="575" y="17" text-anchor="middle">Help</text>
  </g>
  <!-- Werkzeugleiste 1 -->
  <g font-size="11" fill="#222">
    <rect x="0" y="26" width="900" height="30" fill="#ececec"/>
    <g>
      <rect x="8" y="32" width="56" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="36" y="45" text-anchor="middle">Project…</text>
      <rect x="68" y="32" width="58" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="97" y="45" text-anchor="middle">Examples</text>
      <rect x="130" y="32" width="34" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="147" y="45" text-anchor="middle">New</text>
      <rect x="168" y="32" width="64" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="200" y="45" text-anchor="middle">Save</text>
      <rect x="250" y="32" width="48" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="274" y="45" text-anchor="middle">Check</text>
      <rect x="302" y="32" width="96" height="18" rx="3" fill="#cdebcd" stroke="#6ab06a"/><text x="350" y="45" text-anchor="middle">▶ Run (F5)</text>
      <rect x="402" y="32" width="88" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="446" y="45" text-anchor="middle">NPU Demo</text>
      <rect x="836" y="32" width="56" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="864" y="45" text-anchor="middle">? Help</text>
    </g>
  </g>
  <!-- Werkzeugleiste 2: Verbindung -->
  <g font-size="11" fill="#222">
    <rect x="0" y="56" width="900" height="28" fill="#ececec"/>
    <text x="10" y="74">Mode:</text>
    <rect x="52" y="60" width="92" height="18" rx="3" fill="#fff" stroke="#888"/><text x="60" y="73">Linux-NPU ▾</text>
    <text x="156" y="74">Port:</text>
    <rect x="190" y="60" width="96" height="18" fill="#fff" stroke="#888"/><text x="196" y="73">/dev/ttyUSB1</text>
    <text x="296" y="74">Baud:</text>
    <rect x="332" y="60" width="60" height="18" fill="#fff" stroke="#888"/><text x="338" y="73">1777778</text>
    <rect x="400" y="60" width="66" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="433" y="73" text-anchor="middle">Connect</text>
    <rect x="472" y="60" width="108" height="18" rx="3" fill="#dde8ff" stroke="#7b94c8"/><text x="526" y="73" text-anchor="middle">Flash NPU Linux</text>
    <rect x="586" y="60" width="92" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="632" y="73" text-anchor="middle">Log in (root)</text>
  </g>
  <!-- Projektliste -->
  <g font-size="11">
    <rect x="6" y="90" width="150" height="444" fill="#fafafa" stroke="#b7b7b7"/>
    <text x="14" y="106" fill="#555">Project (.py)</text>
    <rect x="12" y="116" width="138" height="16" fill="#cfe0ff"/><text x="18" y="128" fill="#123">npu_linux_demo.py</text>
    <text x="18" y="146" fill="#333">matmul.py</text>
    <text x="18" y="162" fill="#333">relu_test.py</text>
  </g>
  <!-- Editor (dunkel) -->
  <g font-size="11.5" font-family="DejaVu Sans Mono, monospace">
    <rect x="160" y="90" width="734" height="286" fill="#1d1f21" stroke="#555"/>
    <text x="168" y="108"><tspan fill="#7f848e"># NPU unter Linux – läuft als /prog.py</tspan></text>
    <text x="168" y="126"><tspan fill="#c678dd">import</tspan><tspan fill="#e6e6e6"> npu</tspan></text>
    <text x="168" y="144"><tspan fill="#61afef">print</tspan><tspan fill="#e6e6e6">(</tspan><tspan fill="#98c379">'selftest='</tspan><tspan fill="#e6e6e6"> + </tspan><tspan fill="#61afef">str</tspan><tspan fill="#e6e6e6">(npu.selftest()))</tspan></text>
    <text x="168" y="162"><tspan fill="#61afef">print</tspan><tspan fill="#e6e6e6">(</tspan><tspan fill="#98c379">'dot='</tspan><tspan fill="#e6e6e6"> + </tspan><tspan fill="#61afef">str</tspan><tspan fill="#e6e6e6">(npu.dot([</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">2</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">3</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">4</tspan><tspan fill="#e6e6e6">],[</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">],</tspan><tspan fill="#d19a66">0</tspan><tspan fill="#e6e6e6">)))</tspan></text>
    <text x="168" y="180"><tspan fill="#61afef">print</tspan><tspan fill="#e6e6e6">(</tspan><tspan fill="#98c379">'cell='</tspan><tspan fill="#e6e6e6"> + </tspan><tspan fill="#61afef">str</tspan><tspan fill="#e6e6e6">(npu.cell([</tspan><tspan fill="#d19a66">8</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">8</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">8</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">8</tspan><tspan fill="#e6e6e6">],[</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">],</tspan><tspan fill="#d19a66">0x40000000</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">0</tspan><tspan fill="#e6e6e6">)))</tspan></text>
    <rect x="160" y="358" width="734" height="18" fill="#111"/><text x="168" y="371" fill="#98c379">✓ Syntax OK</text>
  </g>
  <!-- Terminal -->
  <g font-size="11" font-family="DejaVu Sans Mono, monospace">
    <rect x="160" y="380" width="734" height="154" fill="#111" stroke="#555"/>
    <text x="168" y="396" fill="#9bd">Terminal (REPL / serial stream)</text>
    <text x="168" y="414" fill="#bbb">[Upload /prog.py: OK, 358 B]</text>
    <text x="168" y="430" fill="#bbb">[run /micropython /prog.py]</text>
    <text x="168" y="448" fill="#8ad">  MicroPython UNTER LINUX auf dem eigenen RV32IMA</text>
    <text x="168" y="464" fill="#8ad">  [npu] /dev/mem @0x0200E000 gemappt -&gt; import npu</text>
    <text x="168" y="482" fill="#d8d8d8">selftest=True</text>
    <text x="168" y="498" fill="#d8d8d8">dot=10</text>
    <text x="168" y="514" fill="#d8d8d8">cell=16</text>
    <text x="168" y="530" fill="#d8d8d8">DEMO-OK</text>
  </g>
</svg>

**The procedure in four steps.**

1. **Flash NPU Linux** – loads `sd_linux_npu.fs` *volatilely* into SRAM (without `-f`, nothing is
   permanently overwritten). The SD card must carry a matching `IMAGE` and `BOARD.DTB` –
   written via the *Flash & Deploy* tab or `sdput.py` (see [KT26](KT26-serielle-konsole-deploy.md)).
2. **Connect** – opens the console at 1 777 778 baud; the boot log and `nanosipeed login:`
   appear in the terminal.
3. **Log in (root)** – sends `root` / `mammut` (or type it yourself in the terminal).
4. **▶ Run (F5)** – loads the editor contents onto the board and starts them.

**How the download works.** "Run" does not type the code into a REPL (as in
bare-metal), but transfers it as a **file** `/prog.py` and starts it **non-interactively**:

```mermaid
sequenceDiagram
  participant IDE as NPU Studio
  participant NSH as nsh (/init, Linux)
  participant MP as /micropython (Userspace)
  IDE->>NSH: rx /prog.py
  NSH-->>IDE: NSH-RX-READY
  IDE->>NSH: [Groesse+CRC][Bloecke 4 KiB + CRC], je Block ACK
  NSH-->>IDE: NSH-RX-OK (Datei geschrieben + sync, tty-Nachlauf abgesaugt)
  IDE->>NSH: run /micropython /prog.py
  NSH->>MP: clone + execve(/micropython, /prog.py)
  MP->>MP: Datei lesen, ausfuehren, NPU via /dev/mem
  MP-->>IDE: Ausgabe (print) -> Terminal
```

For this, a small firmware extension was added: `main_linux.c` recognizes a **file path** from the
leading `/` in the argument, reads the file with a raw `openat`/`read` helper
(`lx_read_file` in `linux_io.c`) into a buffer and runs it with `exec_str()`. An
argument without `/` (e.g. `run /micropython t`) still starts the built-in self-test.
The upload itself uses the `rx` builtin of `nsh` – the same block-wise, CRC-secured
protocol with which a new kernel `IMAGE` also gets onto the board without re-plugging the card
([KT26](KT26-serielle-konsole-deploy.md)).

> **The console gotcha – and where it belongs.** During `rx` the firmware reads the
> UART directly via MMIO; when it afterwards switches back to the normal kernel path, the
> tty plays back a **copy of the received bytes**. If `run` came immediately, this copy would land
> as "keyboard input" in the `nsh` line editing – the editor code would appear as lots of
> `not found` errors. The first, host-side reflex was to briefly close and reopen the port after
> the upload; that was fragile (pure timing). The **right** fix sits in the
> firmware: `cmd_rx` in `nsh.c` **drains the trailing data itself** – after capture-off it reads
> `fd0` raw and non-blocking until empty (VMIN=0/VTIME=0.2 s, done after ~0.6 s of silence), before it
> returns the prompt. This way no copy reaches the line editing at all,
> `rx`+`run` run cleanly in **one** session, and the IDE stays simple. An instructive
> reminder: where a problem arises, its fix belongs too – not at the other end of the
> line.

**Demo (real board output).** With the code from the figure – a three-liner that computes
`npu.selftest()`, a dot product and a gemmlowp cell:

```
[Upload /prog.py: OK, 358 B]
[run /micropython /prog.py]
=====================================================
  MicroPython UNTER LINUX auf dem eigenen RV32IMA
  REPL ueber stdin/stdout, NPU via /dev/mem-mmap
=====================================================
  [npu] /dev/mem @0x0200E000 gemappt -> import npu
selftest=True
dot=10          # 1+2+3+4, Shift 0
cell=16         # 32 × 0.5  (M0 = 0x40000000)
DEMO-OK
```

The values match the hand calculation and the co-sim from [T5](T5-npu-treiber-cosim.md)
– under Linux the NPU computes bit-exactly the same thing as in the simulation. A second,
entirely different program (`summe=24`, `npu_dot=24`, `npu_cell=16`) ran over the same path: the
download is not restricted to one hard-wired example, but runs **arbitrary**
editor code.

## T7.11 – The built-in help

A tool you can operate without a manual is worth more. The sixth tab **Help**
(or the "? Help" button at the top right of the IDE tab) summarizes everything needed – the two
modes, the four-step procedure for Linux NPU, SRAM versus Flash, the register card and a
short troubleshooting section. All offline, right in the window:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 900 470" font-family="DejaVu Sans, Arial">
  <rect x="0" y="0" width="900" height="470" fill="#ececec" stroke="#b7b7b7"/>
  <rect x="0" y="0" width="900" height="26" fill="#dcdcdc"/>
  <g font-size="12" fill="#333">
    <text x="70" y="17" text-anchor="middle">Model</text>
    <text x="175" y="17" text-anchor="middle">Flash &amp; Deploy</text>
    <text x="300" y="17" text-anchor="middle">MicroPython IDE</text>
    <text x="410" y="17" text-anchor="middle">Console</text>
    <text x="505" y="17" text-anchor="middle">NPU Info</text>
    <rect x="548" y="2" width="56" height="24" fill="#f6f6f6" stroke="#b7b7b7"/>
    <text x="576" y="17" text-anchor="middle" font-weight="bold">Help</text>
  </g>
  <rect x="10" y="34" width="880" height="428" fill="#fbfbfb" stroke="#ccc"/>
  <g font-family="DejaVu Sans, Arial">
    <text x="26" y="62" font-size="19" font-weight="bold" fill="#0a3d62">NPU Studio – Help</text>
    <text x="26" y="84" font-size="12" fill="#333">A small IDE for the INT8 NPU on the Tang Nano 20K. Five work areas plus this help.</text>
    <text x="26" y="112" font-size="14" font-weight="bold" fill="#0a7a50">The two operating modes of the MicroPython IDE</text>
    <text x="26" y="132" font-size="12" fill="#222">• Bare-metal – MicroPython runs directly on the RV32 core (mp_board.fs), /dev/ttyUSB1 @ 115200.</text>
    <text x="26" y="150" font-size="12" fill="#222">• Linux NPU – our own Linux kernel with NPU (sd_linux_npu.fs); MicroPython as a userspace program,</text>
    <text x="38" y="166" font-size="12" fill="#222">NPU over /dev/mem, console 1777778 baud, code as /prog.py + run /micropython /prog.py.</text>
    <text x="26" y="194" font-size="14" font-weight="bold" fill="#0a7a50">Linux NPU in 4 steps</text>
    <text x="26" y="214" font-size="12" fill="#222">1. Flash NPU Linux (SRAM, no -f).  2. Connect (1777778 baud).</text>
    <text x="26" y="230" font-size="12" fill="#222">3. Log in (root/mammut).  4. ▶ Run – loads /prog.py and starts it.</text>
    <text x="26" y="258" font-size="14" font-weight="bold" fill="#0a7a50">Flashing: SRAM vs. Flash</text>
    <text x="26" y="278" font-size="12" fill="#222">"Load into SRAM" is volatile (ideal for experimenting).</text>
    <text x="26" y="294" font-size="12" fill="#b02020" font-weight="bold">"Burn into Flash (-f)" is permanent – use only deliberately.</text>
    <text x="26" y="322" font-size="14" font-weight="bold" fill="#0a7a50">When something jams</text>
    <text x="26" y="342" font-size="12" fill="#222">• "Could not configure port" on ttyUSB0: that is JTAG – use ttyUSB1.</text>
    <text x="26" y="358" font-size="12" fill="#222">• openFPGALoader "no device": is a terminal still running? First "Disconnect", then flash.</text>
    <text x="26" y="374" font-size="12" fill="#222">• No shell prompt after login: board freshly booted? Wait for reset, "Log in" again.</text>
    <text x="26" y="390" font-size="12" fill="#222">• Upload aborts with NAK: baud 1777778? Right bitstream (sd_linux_npu.fs)?</text>
    <text x="26" y="406" font-size="12" fill="#222">• pyserial missing: pip install pyserial.</text>
  </g>
</svg>

The help text lives as a method `_build_help` in `npu_studio.py` – pure Tkinter text with
a few color tags, no external format. This keeps the IDE in **one** file, with no
dependency on a help browser or a Markdown engine. The same discipline as in the
rest: as few moving parts as possible.

> 🦣 **The lesson of this chapter.** A good workbench does not hide the math, but
> makes it accessible: `quantize.py` computes bit-exactly and is importable without a GUI; the
> IDE degrades gracefully when TensorFlow, pyserial or the board is missing; and a single
> queue pump keeps the interface thread-safe. The same tab reaches the NPU twice – as
> bare-metal firmware *and* as a Python program under Linux –, the download steers around the
> pitfalls of a serial line, and a built-in help makes the whole thing usable without a
> manual. This is how a collection of scripts becomes a tool with which you actually walk the
> whole path from [T6](T6-modell-aufs-board.md) – until the NPU computes under Linux.
