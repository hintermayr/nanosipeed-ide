#!/usr/bin/env python3
# build-pdf.py – baut aus den Markdown-Kapiteln VIER Baende als je ein PDF.
# MD -> HTML (python-markdown) mit Mermaid-Diagrammen (mermaid.js) -> PDF (headless Chrome).
# Band 1: Vom Transistor zur CPU   | Band 2: Linux fuer den FPGA-Prozessor
# Band 3: Die Schnittstellen        | Autor: Mammut
import os, re, sys, html, subprocess, math, base64
import markdown

HERE = os.path.dirname(os.path.abspath(__file__))

# ---------------------------------------------------------------------------
# Die drei Baende: (Nummer, Titel, Untertitel, PDF-Dateiname, Kapitel-Reihenfolge)
# ---------------------------------------------------------------------------
BAND1 = [
    "01-einleitung","01b-board-detail","H1-hardware-fpga-detail","H2-schaltplan",
    "G1-transistor-gatter","G2-zahlensysteme","G3-boolesche-logik","G4-flipflops-fsm","G5-pipelining-timing",
    "G6-speicher-technologien","G7-assembler-elf","G8-compiler-linker","G9-speicherhierarchie-cache",
    "G10-mmio-busse","G11-interrupts-konzept","G12-virtueller-speicher-konzept","G13-betriebssystem-grundlagen",
    "G14-serielle-busse","G15-fehlererkennung-crc","G16-von-neumann-befehlszyklus","G17-digitale-signale",
    "G18-open-source-fpga-flow",
    "02-fpga-grundlagen","03-verilog-crashkurs","04-toolchain",
    "05-prozessor-grundlagen","06-riscv-isa",
    "07-rv32i-kern","08-m-extension","09-a-extension","10-privilegien-csr-traps",
    "11-mmu-sv32","12-clint-plic","13-sdram","14-soc-top","KS-kern-schema-ressourcen","MC-multicore-variante","CO-co-prozessor-helfer",
    "V1-datenpfad-detail","V2-mmu-walk-beispiel","V3-sdram-timing","V5-trap-irq-detail","V6-atomics-detail",
    "V7-soc-bus-detail","V9-pll-takt-detail","V10-m-extension-detail","V13-timer-irq-detail",
    "S1-werkzeuge-ide","S2-ide-bedienen","SIM-cpu-im-simulator","S3-kern-simulieren","S4-bitstream-board",
    "S9-simulation-debugging","S11-flash-brennen",
    "A-befehlsreferenz","BR-befehlsliste-vollstaendig","B-speicherkarte",
    "K1-code-rv32i","K4-code-mmu","K5-code-clint-plic","K6-code-sdram32","K11-code-uart",
    "UE1-uebungen-band1",
    "GL1-begriffe-band1","IX1-stichwortverzeichnis-band1",
]
BAND2 = [
    "00-einfuehrung-linux",
    "15-bare-metal","16-sbi","17-boot-chain","V4-sbi-aufruf-detail","V8-boot-vorgang-detail",
    "18-linux-anforderungen","19-kernel-bauen","20-linux-boot-intern","21-debugging-ausblick",
    "22-linux-boot-geschafft","22b-kernel-blocker-katalog","23-interaktive-shell","24-tempo-tlb-takt",
    "25-sd-dateisystem","26-userland-ausbau",
    "S5-linux-selbst-bauen","S8-linux-build-make-detail","L1-kernel-schritt-fuer-schritt",
    "S12-bare-metal-workflow","S7-kernel-modul",
    "KP1-kernel-programmierung-grundlagen","KP2-kernel-module-programmieren",
    "KP3-kernel-zeichengeraete","KP4-kernel-treiber-hardware",
    "CP1-c-hardwarenah-grundlagen","CP2-c-compilieren-toolchain","CP3-c-debuggen","CP4-c-uebertragung-zielsystem",
    "K2-code-sbi","K12-code-minikernel",
    "UE2-uebungen-band2",
    "GL2-begriffe-band2","IX2-stichwortverzeichnis-band2",
]
BAND3 = [
    "E1-can-canopen","CANH-can-hardware-canopen","V12-canopen-fluss-detail",
    "E2-pwm-spi-i2c-i2s","E3-grafik-tastatur-sd","PS2-ps2-schnittstelle","PINS-pin-uebersicht","V11-sd-blockread-detail",
    "E4-ethernet-tcpip","WIZ-ethernet-wiznet","WIZL-w5500-unter-linux","ECAT-ethercat-konzept","ECATS-ethercat-slave-fpga",
    "E5-socket-programmierung","E6-ssh-sicherheit","SSHK-ssh-krypto-grundlage",
    "CR-kryptoeinheit-sha256","CRP-krypto-programmierung","AESU-aes-einheit",
    "S6-micropython","S13-micropython-nutzen","S10-eigene-peripherie","S14-takt-cache-sd-update","S15-pipeline-kern-fmax","S16-npu-tflite-board",
    "K3-code-canopen","K7-code-periph","K8-code-sd-fat","K9-code-ethernet","K10-code-micropython",
    "K13-code-bitcoin-miner","K14-code-hdmi-tmds",
    "C-fehlerkatalog","C2-fehlerkatalog-erweitert","D-glossar","D2-glossar-erweitert",
    "UE3-uebungen-band3","INDEX-stichwortverzeichnis",
]

BAND4 = [
    "T0-einfuehrung-tensorflow",
    "T1-modell-erstellen",
    "T2-tflite-int8-quantisierung",
    "T3-prozessor-architektur",
    "T4-npu-hardware",
    "T5-npu-treiber-cosim",
    "T6-modell-aufs-board",
    "T7-npu-studio-ide",
    "T8-jupyter-lab",
    "KT1-code-npu-material",
    "KT2-backpropagation-herleitung",
    "KT3-lineare-algebra-tensoren",
    "KT4-faltung-im-detail",
    "KT5-festkomma-arithmetik",
    "KT6-dsp-bloecke-gw2ar",
    "KT7-vollstaendige-listings",
    "KT8-rechenuebungen",
    "KT9-glossar",
    "KT10-ausblick-echte-npus",
    "KT11-mnist-bild-end-to-end",
    "KT12-referenzgenerator",
    "KT13-cosim-testbench-innen",
    "KT14-crt0-linker-baremetal",
    "KT15-tflite-referenz-kernel",
    "KT16-fehlersuche-bitgenau",
    "KT17-soc-speicherbus",
    "KT18-trainingsexperimente",
    "KT19-rechenuebungen-teil2",
    "KT20-projektgeschichte",
    "KT21-softmax-wahrscheinlichkeiten",
    "KT22-modelle-bewerten",
    "KT23-riscv-assembler",
    "KT24-mmu-ermoeglicht-linux",
    "KT25-zweites-modell-keyword",
    "KT26-serielle-konsole-deploy",
    "KT27-zahlensysteme-bits",
    "KT28-faq",
    "KT29-keras-api-ueberblick",
    "KT30-gradientenabstieg-varianten",
    "KT31-datenvorverarbeitung",
    "KT32-trainingslog-gelesen",
    "KT33-konfusionsmatrix-analyse",
    "KT34-wie-ein-fpga-funktioniert",
    "KT35-verifikationsstrategie",
    "KT36-float-zu-fix-schichtdump",
    "KT37-wahrscheinlichkeit-statistik",
    "KT38-effiziente-architekturen",
    "KT39-ki-am-rand",
    "KT40-soc-peripherie",
    "KT41-schwerere-aufgaben",
    "KT42-eigenes-projekt-rezept",
    "KT43-npu-erweitern",
    "KT45-npu-hardwaretests",
    "KT46-micropython-npu",
    "KT44-gesamtzusammenfassung",
    "W1-workshop-npu",
]

VOLUMES = [
    (1, "Ich baue einen RISC-V-Prozessor mit einem FPGA", "Ein Workshop",
     "Band1-Vom-Transistor-zur-CPU.pdf", BAND1),
    (2, "Ich baue ein Betriebssystem Linux für meinen FPGA-Prozessor",
     "Von der Simulation bis zum Kernel", "Band2-Linux-fuer-den-FPGA-Prozessor.pdf", BAND2),
    (3, "Ich baue die Schnittstellen für meinen Prozessor und Linux",
     "Peripherie, Krypto, Netzwerk und Feldbus", "Band3-Die-Schnittstellen.pdf", BAND3),
    (4, "TensorFlow Lite mit Mammut",
     "Jetzt baue ich eine NPU zu meinem Linux-Prozessor", "Band4-TensorFlowLite-mit-Mammut.pdf", BAND4),
]

MERMAID_RE = re.compile(r"```mermaid\n(.*?)\n```", re.DOTALL)
SVG_RE = re.compile(r"<svg\b.*?</svg>", re.DOTALL | re.IGNORECASE)
VIEWBOX_RE = re.compile(r'viewBox="0 0 ([0-9.]+) ([0-9.]+)"')

def fix_svg(svg):
    # Explizite width/height aus der viewBox ergaenzen (sonst skaliert Chrome im
    # Druck unkontrolliert) – CSS .figure svg skaliert dann responsiv herunter.
    if re.search(r'<svg\b[^>]*\bwidth=', svg):
        return svg
    m = VIEWBOX_RE.search(svg)
    if not m:
        return svg
    w, h = m.group(1), m.group(2)
    return svg.replace("<svg ", f'<svg width="{w}" height="{h}" ', 1)

def convert(md_text):
    # 1) Inline-SVG herausnehmen (Markdown wuerde mehrzeiliges SVG in <p> zerreissen)
    svgs = []
    def stash_svg(m):
        svgs.append(fix_svg(m.group(0))); return f"\n\n@@SVG{len(svgs)-1}@@\n\n"
    md_text = SVG_RE.sub(stash_svg, md_text)
    # 2) Mermaid-Bloecke herausnehmen
    blocks = []
    def stash(m):
        blocks.append(m.group(1)); return f"\n@@MERMAID{len(blocks)-1}@@\n"
    md_text = MERMAID_RE.sub(stash, md_text)
    htmlbody = markdown.markdown(md_text, extensions=["tables","fenced_code","toc","attr_list","sane_lists"])
    for i, b in enumerate(blocks):
        htmlbody = htmlbody.replace(f"<p>@@MERMAID{i}@@</p>",
                                    f'<pre class="mermaid">{html.escape(b)}</pre>')
    for i, s in enumerate(svgs):
        fig = f'<div class="figure">{s}</div>'
        htmlbody = htmlbody.replace(f"<p>@@SVG{i}@@</p>", fig).replace(f"@@SVG{i}@@", fig)
    return htmlbody

def chapter_title(name):
    """Erste H1-Zeile eines Kapitels als Titel fuers Inhaltsverzeichnis."""
    path = os.path.join(HERE, name + ".md")
    if not os.path.exists(path): return None
    for line in open(path, encoding="utf-8"):
        s = line.strip()
        if s.startswith("# "): return s[2:].strip()
    return name

AUTHOR_NAME = "Martin Hintermayr"
AUTHOR_ALIAS = "Mammut"
AUTHOR_MAIL = "mammut@mnet-online.de"
COPYRIGHT_YEAR = "2026"
ACCENT = {1: "#1a3a6b", 2: "#0f6b4f", 3: "#6b2d6b", 4: "#0d8b8b"}  # Band 4: tuerkis

# Titelbild: ein Mammut (passt zu "Mammut"), mit genau diesem Schriftzug.
MAMMOTH_SVG = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 520 410" font-family="DejaVu Sans, Arial">
  <defs><linearGradient id="fur" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#8a6240"/><stop offset="1" stop-color="#5f4228"/></linearGradient></defs>
  <ellipse cx="260" cy="320" rx="210" ry="20" fill="#e8eef6"/>
  <g fill="#5f4228">
    <rect x="175" y="238" width="34" height="78" rx="12"/><rect x="225" y="244" width="34" height="74" rx="12"/>
    <rect x="300" y="244" width="34" height="74" rx="12"/><rect x="348" y="238" width="34" height="78" rx="12"/></g>
  <path d="M150,235 Q120,150 185,120 Q210,70 265,96 Q330,80 380,130 Q410,165 402,210 Q396,248 345,250 L205,252 Q158,252 150,235 Z" fill="url(#fur)"/>
  <path d="M150,170 Q110,165 108,215 Q110,255 158,252 Q190,248 190,205 Q190,165 150,170 Z" fill="#7a5636"/>
  <ellipse cx="178" cy="185" rx="16" ry="22" fill="#6b4a2b"/>
  <path d="M120,210 Q92,250 108,290 Q118,312 134,300 Q118,276 128,236 Q124,222 132,212 Z" fill="#7a5636" stroke="#5f4228" stroke-width="2"/>
  <path d="M116,235 Q78,268 104,308" fill="none" stroke="#f3ecd8" stroke-width="12" stroke-linecap="round"/>
  <path d="M140,238 Q108,272 132,312" fill="none" stroke="#e7dcc0" stroke-width="10" stroke-linecap="round"/>
  <circle cx="140" cy="200" r="6" fill="#241607"/><circle cx="142" cy="198" r="2" fill="#fff"/>
  <path d="M170,250 l10,16 l10,-16 l10,16 l10,-16 l10,16 l10,-16 l10,16 l10,-16 l10,16 l10,-16 l10,16 l10,-16 l10,16 l10,-16 l10,16 l10,-16" fill="none" stroke="#5f4228" stroke-width="3"/>
  <text x="260" y="392" text-anchor="middle" font-size="54" font-weight="bold" fill="#3a2a18" letter-spacing="3">Mammut</text>
</svg>'''

def cover_motif(num):
    a = ACCENT[num]
    if num == 1:
        p = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 420 280">']
        for i in range(8):
            x = 110 + i*25
            p.append(f'<rect x="{x}" y="48" width="12" height="16" rx="2" fill="#9db6d9"/>')
            p.append(f'<rect x="{x}" y="216" width="12" height="16" rx="2" fill="#9db6d9"/>')
        for i in range(6):
            y = 80 + i*22
            p.append(f'<rect x="78" y="{y}" width="16" height="12" rx="2" fill="#9db6d9"/>')
            p.append(f'<rect x="326" y="{y}" width="16" height="12" rx="2" fill="#9db6d9"/>')
        p.append('<rect x="94" y="64" width="232" height="152" rx="10" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="3"/>')
        p.append('<rect x="150" y="104" width="120" height="72" rx="6" fill="#1a3a6b"/>')
        p.append('<text x="210" y="138" text-anchor="middle" fill="#ffffff" font-size="26" font-weight="bold">RV32</text>')
        p.append('<text x="210" y="163" text-anchor="middle" fill="#cfe0f7" font-size="13">I &#183; M &#183; A</text>')
        for yy in (90, 120, 150, 180):
            p.append(f'<line x1="118" y1="{yy}" x2="150" y2="{yy}" stroke="#3a5a8c" stroke-width="2"/>')
            p.append(f'<line x1="270" y1="{yy}" x2="302" y2="{yy}" stroke="#3a5a8c" stroke-width="2"/>')
        p.append('</svg>')
        return "".join(p)
    if num == 2:
        layers = [("Anwendungen &#183; /init &#183; Shell", "#cfe0e0", "#10233f"),
                  ("Linux-Kernel &#183; Sv32-MMU", "#8fc4b2", "#10233f"),
                  ("SBI-Runtime (M-Mode)", "#3f9b7f", "#ffffff"),
                  ("Eigener RISC-V + SDRAM (FPGA)", "#0f6b4f", "#ffffff")]
        p = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 420 280">']
        p.append('<text x="210" y="22" text-anchor="middle" fill="#0f6b4f" font-size="12">Boot: von unten nach oben</text>')
        for i, (t, c, tc) in enumerate(layers):
            y = 36 + i*56
            p.append(f'<rect x="46" y="{y}" width="328" height="46" rx="7" fill="{c}" stroke="#0f3d2e" stroke-width="2"/>')
            p.append(f'<text x="210" y="{y+29}" text-anchor="middle" fill="{tc}" font-size="14" font-weight="bold">{t}</text>')
        p.append('</svg>')
        return "".join(p)
    nodes = ["CAN", "SPI", "I2C", "Ethernet", "SHA-256", "AES-128"]
    cx, cy, R = 210, 150, 105
    p = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 420 300">']
    for i in range(len(nodes)):
        th = math.radians(i*60 - 90)
        x = cx + R*math.cos(th); y = cy + R*math.sin(th)
        p.append(f'<line x1="{cx}" y1="{cy}" x2="{x:.0f}" y2="{y:.0f}" stroke="#b48bb4" stroke-width="2"/>')
    for i, n in enumerate(nodes):
        th = math.radians(i*60 - 90)
        x = cx + R*math.cos(th); y = cy + R*math.sin(th)
        p.append(f'<rect x="{x-38:.0f}" y="{y-16:.0f}" width="76" height="32" rx="7" fill="#eee6f2" stroke="#6b2d6b" stroke-width="2"/>')
        p.append(f'<text x="{x:.0f}" y="{y+5:.0f}" text-anchor="middle" fill="#3a173a" font-size="13" font-weight="bold">{n}</text>')
    p.append(f'<circle cx="{cx}" cy="{cy}" r="40" fill="#6b2d6b"/>')
    p.append(f'<text x="{cx}" y="{cy-2}" text-anchor="middle" fill="#ffffff" font-size="14" font-weight="bold">RV32</text>')
    p.append(f'<text x="{cx}" y="{cy+15}" text-anchor="middle" fill="#e5d3e5" font-size="11">SoC</text>')
    p.append('</svg>')
    return "".join(p)

# Titelfoto (echtes Wollhaarmammut, vom Autor geliefert). Einmal als base64-Data-URI
# einbetten, damit das PDF eigenstaendig ist (kein externer Dateizugriff beim Druck).
_MAMMUT_PHOTO_URI = None
def mammut_photo_uri():
    global _MAMMUT_PHOTO_URI
    if _MAMMUT_PHOTO_URI is None:
        p = os.path.join(os.path.dirname(os.path.abspath(__file__)), "mammut_bw.png")
        with open(p, "rb") as f:
            _MAMMUT_PHOTO_URI = "data:image/png;base64," + base64.b64encode(f.read()).decode("ascii")
    return _MAMMUT_PHOTO_URI

def cover_html(num, title, subtitle):
    a = ACCENT[num]
    # Titelseite mit dem Mammut-Foto hinterlegt; auf dem Bild steht nur "Mammut".
    return (f'<section class="chapter cover" style="--accent:{a}">'
            f'<div class="cover-top"></div>'
            f'<div class="cover-wrap">'
            f'<div class="cover-band">BAND&nbsp;{num}</div>'
            f'<h1 class="cover-title">{html.escape(title)}</h1>'
            f'<div class="cover-sub">{html.escape(subtitle)}</div>'
            f'<figure class="cover-photo">'
            f'<img src="{mammut_photo_uri()}" alt="Mammut">'
            f'<figcaption class="cover-wordmark">Mammut</figcaption>'
            f'</figure>'
            f'<div class="cover-series">Vom Transistor zum Linux &middot; ein FPGA-Selbstbau in vier Bänden</div>'
            f'</div>'
            f'<div class="cover-bottom"></div>'
            f'</section>')

def impressum_html(num):
    a = ACCENT[num]
    return (f'<section class="chapter impressum">'
            f'<h1>Impressum</h1>'
            f'<p><strong>{html.escape(AUTHOR_NAME)}</strong><br>'
            f'E-Mail: {html.escape(AUTHOR_MAIL)}</p>'
            f'<p class="imp-copyright">&copy; {html.escape(COPYRIGHT_YEAR)} {html.escape(AUTHOR_NAME)}. '
            f'Alle Rechte vorbehalten.</p>'
            f'<p>Band {num} der Reihe <em>&bdquo;Vom Transistor zum Linux &ndash; ein FPGA-Selbstbau&ldquo;</em>.</p>'
            f'<p>Dieses Werk einschließlich aller seiner Teile ist urheberrechtlich '
            f'geschützt. Jede Verwertung außerhalb der engen Grenzen des Urheberrechts ist ohne '
            f'Zustimmung des Autors unzulässig. Das gilt insbesondere für Vervielfältigung, Verbreitung '
            f'und öffentliche Zugänglichmachung. Der dokumentierte Hardware- und Firmware-Code bleibt '
            f'Eigentum des Autors; eine etwaige gesonderte Lizenz im Quelltext-Repository bleibt '
            f'davon unberührt.</p>'
            f'<p>Dieses Buch dokumentiert einen vollständig selbst gebauten RISC-V-Prozessor '
            f'(RV32IMA + Zicsr + Priv + Sv32) auf dem Sipeed Tang Nano 20K (FPGA Gowin GW2AR-18) '
            f'&ndash; von der Simulation über das eigene SoC bis Richtung Linux, inklusive eigener '
            f'Peripherie- und Krypto-Einheiten. Aller Hardware- und Firmware-Code ist eigenständig '
            f'entwickelt.</p>'
            f'<p>Erstellt mit einer eigenen Markdown&rarr;HTML&rarr;PDF-Werkzeugkette '
            f'(python-markdown, Mermaid, headless Chrome). Diagramme als Mermaid und inline-SVG.</p>'
            f'<p class="imp-note">Alle Angaben ohne Gewähr. Marken- und Produktnamen (RISC-V, '
            f'Sipeed, Gowin, Linux u.&nbsp;a.) gehören ihren jeweiligen Inhabern.</p>'
            f'</section>')

def toc_html(chapters):
    items = []
    for name in chapters:
        t = chapter_title(name)
        if t is None: continue
        items.append(f'<li><a href="#chap-{name}">{html.escape(t)}</a></li>')
    return ('<section class="chapter toc"><h1>Inhalt dieses Bandes</h1>'
            '<ol class="toc-list">' + "".join(items) + '</ol></section>')

CSS = """
@page { size: A4; margin: 18mm 15mm 16mm 15mm; }
body { font-family: 'DejaVu Sans', Arial, sans-serif; font-size: 10.5pt; line-height: 1.45; color:#111; }
h1 { font-size: 20pt; color:#1a3a6b; border-bottom:2px solid #1a3a6b; padding-bottom:4px; margin-top:0; }
h2 { font-size: 14pt; color:#1a3a6b; margin-top:1.2em; }
h3 { font-size: 11.5pt; color:#294e82; }
h1,h2,h3 { break-after: avoid; page-break-after: avoid; }
section.chapter { page-break-before: always; }
section.chapter:first-child { page-break-before: avoid; }
pre { background:#f5f6f8; border:1px solid #dde; border-radius:4px; padding:7px 9px;
      font-family:'DejaVu Sans Mono','Courier New',monospace; font-size:7.6pt; line-height:1.18;
      white-space:pre; overflow:hidden; break-inside:avoid; page-break-inside:avoid; }
code { font-family:'DejaVu Sans Mono',monospace; font-size:8.5pt; background:#eef; padding:0 2px; }
pre code { background:none; font-size:7.6pt; padding:0; }
pre.mermaid { background:#f7f9fc; border:1px solid #dbe3f0; border-radius:6px;
      text-align:center; white-space:normal; padding:12px 10px; margin:1em auto;
      break-inside:avoid; page-break-inside:avoid; overflow:visible; }
pre.mermaid svg { max-width:100%; height:auto; }
table { border-collapse:collapse; width:100%; font-size:9pt; margin:0.6em 0;
      break-inside:avoid; page-break-inside:avoid; }
th,td { border:1px solid #ccd; padding:3px 6px; text-align:left; vertical-align:top; }
th { background:#eaeef5; }
blockquote { border-left:4px solid #1a3a6b; margin:0.6em 0; padding:2px 10px; background:#f3f6fb;
      color:#333; break-inside:avoid; page-break-inside:avoid; }
a { color:#1a3a6b; text-decoration:none; }
img,svg { max-width:100%; }
/* Inline-SVG-Abbildungen: zentriert, nicht umbrechen, responsiv skaliert */
.figure { text-align:center; margin:0.9em 0; break-inside:avoid; page-break-inside:avoid; }
.figure svg { max-width:100%; height:auto; }
p img { display:block; margin:0.6em auto; border:1px solid #ccd; border-radius:4px;
        break-inside:avoid; page-break-inside:avoid; }
/* Titelblatt */
section.cover { page-break-before: avoid; text-align:center; }
.cover-top { height:12mm; background:var(--accent,#1a3a6b); margin:-18mm -15mm 16mm; }
.cover-bottom { height:5px; width:58%; background:var(--accent,#1a3a6b); margin:26px auto 0; border-radius:3px; }
.cover-wrap { padding-top:10mm; }
.cover-band { font-size:15pt; letter-spacing:8px; color:var(--accent,#3a5a8c); font-weight:bold; }
.cover-title { font-size:27pt; color:var(--accent,#1a3a6b); border:none; margin:12px 6mm 0; line-height:1.18; }
.cover-sub { font-size:14pt; color:#444; margin-top:10px; font-style:italic; }
/* Titelfoto: Mammut gross, mit Wortmarke "Mammut" darueber */
.cover-photo { position:relative; width:86%; margin:20px auto 6px; padding:0; }
.cover-photo img { display:block; width:100%; height:auto;
      filter: drop-shadow(0 6px 10px rgba(0,0,0,0.18)); }
.cover-photo .cover-wordmark {
      position:absolute; left:2%; top:30%;
      font-size:40pt; font-weight:bold; letter-spacing:4px;
      color:var(--accent,#1a3a6b);
      text-shadow: 0 1px 0 #fff, 0 0 10px rgba(255,255,255,0.9);
      margin:0; }
.cover-series { font-size:11pt; color:#6a7a93; margin-top:14px; }
.cover-author { font-size:16pt; color:#111; margin-top:6px; }
/* Impressum */
section.impressum p { font-size:10.5pt; margin:0.6em 0; }
section.impressum .imp-copyright { font-size:12pt; font-weight:bold; color:var(--accent,#1a3a6b); margin:0.9em 0; }
section.impressum .imp-note { font-size:9pt; color:#666; margin-top:1.4em; border-top:1px solid #ddd; padding-top:0.6em; }
/* Inhaltsverzeichnis */
ol.toc-list { font-size:11pt; line-height:1.7; }
ol.toc-list li { margin:1px 0; }
"""

MERMAID_JS = """
<script type="module">
  import mermaid from 'https://cdn.jsdelivr.net/npm/mermaid@10.9.1/dist/mermaid.esm.min.mjs';
  mermaid.initialize({
    startOnLoad: false, securityLevel: 'loose', theme: 'base', htmlLabels: false,
    themeVariables: {
      fontFamily: "'DejaVu Sans', Arial, sans-serif", fontSize: '16px',
      primaryColor: '#eaf0fa', primaryBorderColor: '#1a3a6b', primaryTextColor: '#10233f',
      lineColor: '#3a5a8c', secondaryColor: '#eef3fb', tertiaryColor: '#f7faff',
      noteBkgColor: '#fff6da', noteBorderColor: '#d9c877',
      clusterBkg: '#f2f6fc', clusterBorder: '#aec3e0'
    },
    flowchart: { useMaxWidth: true, htmlLabels: false, curve: 'basis', nodeSpacing: 45, rankSpacing: 48, padding: 10 },
    sequence: { useMaxWidth: true, htmlLabels: false, mirrorActors: true, actorFontSize: 15, noteFontSize: 14, messageFontSize: 14, boxMargin: 8 },
    state: { useMaxWidth: true },
    class: { useMaxWidth: true, htmlLabels: false }
  });
  const esc = s => s.replace(/[&<>]/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;'}[c]));
  const nodes = [...document.querySelectorAll('pre.mermaid')];
  for (let i = 0; i < nodes.length; i++) {
    const el = nodes[i], src = el.textContent;
    try { const { svg } = await mermaid.render('mmd' + i, src); el.innerHTML = svg; el.setAttribute('data-ok','1'); }
    catch (e) {
      el.innerHTML = '<div style="color:#8a1f1f;font-family:monospace;font-size:7.6pt;'
        + 'text-align:left;white-space:pre-wrap">\\u26a0 Diagramm nicht gerendert:\\n' + esc(src) + '</div>';
      el.setAttribute('data-fail','1');
    }
  }
  window.__mermaidDone = true;
</script>
"""

def find_chrome():
    return next((c for c in ["google-chrome","google-chrome-stable","chromium","chromium-browser"]
                 if subprocess.run(["which",c],capture_output=True).returncode==0), None)

def render_pdf(chrome, out_html, out_pdf):
    base = [chrome, "--headless=new", "--disable-gpu", "--no-sandbox",
            "--virtual-time-budget=40000", "--run-all-compositor-stages-before-draw",
            "--no-pdf-header-footer"]
    for extra in (["--generate-pdf-document-outline"], [], None):
        if extra is None:
            cmd = [chrome,"--headless","--disable-gpu","--no-sandbox",
                   "--virtual-time-budget=40000", f"--print-to-pdf={out_pdf}","file://"+out_html]
        else:
            cmd = base + extra + [f"--print-to-pdf={out_pdf}", "file://"+out_html]
        r = subprocess.run(cmd, capture_output=True, text=True)
        if r.returncode == 0 and os.path.exists(out_pdf): return r
    return r

def build_volume(num, title, subtitle, out_pdf_name, chapters, chrome):
    parts = [cover_html(num, title, subtitle), impressum_html(num), toc_html(chapters)]
    for name in chapters:
        path = os.path.join(HERE, name + ".md")
        if not os.path.exists(path):
            print(f"  WARN Band {num}: Kapitel fehlt:", name, file=sys.stderr); continue
        parts.append(f'<section class="chapter" id="chap-{name}">'
                     + convert(open(path, encoding="utf-8").read()) + '</section>')
    body = "".join(parts)
    body = re.sub(r'href="([^":#]+)\.md(?:#[^"]*)?"', r'href="#chap-\1"', body)
    doc = (f'<!doctype html><html lang="de"><head><meta charset="utf-8">'
           f'<title>Band {num} - {html.escape(title)} (von Mammut)</title>'
           f'<style>{CSS}</style></head><body>{body}{MERMAID_JS}</body></html>')
    out_html = os.path.join(HERE, f"buch-band{num}.html")
    open(out_html, "w", encoding="utf-8").write(doc)
    print(f"Band {num}: HTML {len(doc)//1024} KB ({len(chapters)} Kapitel) ->", out_html)
    out_pdf = os.path.join(HERE, out_pdf_name)
    if chrome:
        render_pdf(chrome, out_html, out_pdf)
        if os.path.exists(out_pdf):
            print(f"Band {num}: PDF fertig -> {out_pdf} ({os.path.getsize(out_pdf)//1024} KB)")
        else:
            print(f"Band {num}: PDF FEHLGESCHLAGEN", file=sys.stderr)

if __name__ == "__main__":
    chrome = find_chrome()
    if not chrome:
        print("Kein Chrome gefunden - nur HTML gebaut.", file=sys.stderr)
    for (num, title, subtitle, out_pdf_name, chapters) in VOLUMES:
        build_volume(num, title, subtitle, out_pdf_name, chapters, chrome)
    print("Fertig: 3 Baende gebaut.")
