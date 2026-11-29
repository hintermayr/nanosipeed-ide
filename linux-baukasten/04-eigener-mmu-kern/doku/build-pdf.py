#!/usr/bin/env python3
# build-pdf.py – baut aus den Markdown-Kapiteln DREI Baende als je ein PDF.
# MD -> HTML (python-markdown) mit Mermaid-Diagrammen (mermaid.js) -> PDF (headless Chrome).
# Band 1: Vom Transistor zur CPU   | Band 2: Linux fuer den FPGA-Prozessor
# Band 3: Die Schnittstellen        | Autor: Mammut
import os, re, sys, html, subprocess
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
    "11-mmu-sv32","12-clint-plic","13-sdram","14-soc-top","KS-kern-schema-ressourcen","MC-multicore-variante",
    "V1-datenpfad-detail","V2-mmu-walk-beispiel","V3-sdram-timing","V5-trap-irq-detail","V6-atomics-detail",
    "V7-soc-bus-detail","V9-pll-takt-detail","V10-m-extension-detail","V13-timer-irq-detail",
    "S1-werkzeuge-ide","S2-ide-bedienen","SIM-cpu-im-simulator","S3-kern-simulieren","S4-bitstream-board",
    "S9-simulation-debugging","S11-flash-brennen",
    "A-befehlsreferenz","BR-befehlsliste-vollstaendig","B-speicherkarte",
    "K1-code-rv32i","K4-code-mmu","K5-code-clint-plic","K6-code-sdram32","K11-code-uart",
]
BAND2 = [
    "15-bare-metal","16-sbi","17-boot-chain","V4-sbi-aufruf-detail","V8-boot-vorgang-detail",
    "18-linux-anforderungen","19-kernel-bauen","20-linux-boot-intern","21-debugging-ausblick",
    "S5-linux-selbst-bauen","S8-linux-build-make-detail","L1-kernel-schritt-fuer-schritt",
    "S12-bare-metal-workflow","S7-kernel-modul",
    "KP1-kernel-programmierung-grundlagen","KP2-kernel-module-programmieren",
    "KP3-kernel-zeichengeraete","KP4-kernel-treiber-hardware",
    "CP1-c-hardwarenah-grundlagen","CP2-c-compilieren-toolchain","CP3-c-debuggen","CP4-c-uebertragung-zielsystem",
    "K2-code-sbi","K12-code-minikernel",
]
BAND3 = [
    "E1-can-canopen","CANH-can-hardware-canopen","V12-canopen-fluss-detail",
    "E2-pwm-spi-i2c-i2s","E3-grafik-tastatur-sd","V11-sd-blockread-detail",
    "E4-ethernet-tcpip","WIZ-ethernet-wiznet","ECAT-ethercat-konzept",
    "E5-socket-programmierung","E6-ssh-sicherheit",
    "CR-kryptoeinheit-sha256","CRP-krypto-programmierung","AESU-aes-einheit",
    "S6-micropython","S13-micropython-nutzen","S10-eigene-peripherie",
    "K3-code-canopen","K7-code-periph","K8-code-sd-fat","K9-code-ethernet","K10-code-micropython",
    "K13-code-bitcoin-miner",
    "C-fehlerkatalog","C2-fehlerkatalog-erweitert","D-glossar","D2-glossar-erweitert",
    "U1-aufgaben-loesungen","INDEX-stichwortverzeichnis",
]

VOLUMES = [
    (1, "Vom Transistor zur CPU", "Ich baue meinen Prozessor selbst",
     "Band1-Vom-Transistor-zur-CPU.pdf", BAND1),
    (2, "Ich baue ein Betriebssystem Linux fuer meinen FPGA-Prozessor",
     "Von der Simulation bis zum Kernel", "Band2-Linux-fuer-den-FPGA-Prozessor.pdf", BAND2),
    (3, "Ich baue die Schnittstellen fuer meinen Prozessor und Linux",
     "Peripherie, Krypto, Netzwerk und Feldbus", "Band3-Die-Schnittstellen.pdf", BAND3),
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

def cover_html(num, title, subtitle):
    return (f'<section class="chapter cover">'
            f'<div class="cover-wrap">'
            f'<div class="cover-band">BAND {num}</div>'
            f'<h1 class="cover-title">{html.escape(title)}</h1>'
            f'<div class="cover-sub">{html.escape(subtitle)}</div>'
            f'<div class="cover-series">Vom Transistor zum Linux &middot; ein FPGA-Selbstbau</div>'
            f'<div class="cover-author">von Mammut</div>'
            f'</div></section>')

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
section.cover { page-break-before: avoid; }
.cover-wrap { text-align:center; padding-top:70mm; }
.cover-band { font-size:16pt; letter-spacing:6px; color:#3a5a8c; font-weight:bold; }
.cover-title { font-size:30pt; color:#1a3a6b; border:none; margin:14px 10mm 0; line-height:1.2; }
.cover-sub { font-size:15pt; color:#294e82; margin-top:14px; }
.cover-series { font-size:11pt; color:#6a7a93; margin-top:36px; }
.cover-author { font-size:18pt; color:#111; margin-top:10px; font-style:italic; }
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
    parts = [cover_html(num, title, subtitle), toc_html(chapters)]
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

chrome = find_chrome()
if not chrome:
    print("Kein Chrome gefunden - nur HTML gebaut.", file=sys.stderr)
for (num, title, subtitle, out_pdf_name, chapters) in VOLUMES:
    build_volume(num, title, subtitle, out_pdf_name, chapters, chrome)
print("Fertig: 3 Baende gebaut.")
