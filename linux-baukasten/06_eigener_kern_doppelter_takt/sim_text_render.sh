#!/bin/bash
# sim_text_render.sh - rendert den HDMI-Textmodus (text_gen) als Vollbild (640x480)
# in render.pgm/-.png. Beweist pixelgenau, dass die Zeichenmodus-RTL korrekt ist
# (Pipeline/Font/Timing), unabhaengig vom echten Monitor. Nutzt font.hex+screen.hex.
set -e
export PATH=~/oss-cad-suite/bin:$PATH
iverilog -o /tmp/trender.vvp tb_text_render.v ../../src/cores/text_gen.v
vvp /tmp/trender.vvp
python3 - <<'PY'
from PIL import Image
Image.open("render.pgm").save("render.png"); print("render.png geschrieben (640x480)")
PY
echo "FERTIG: render.png ansehen."
