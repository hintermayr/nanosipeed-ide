#!/usr/bin/env python3
# build-pdf.py – baut aus den Markdown-Kapiteln ein einziges PDF.
# MD -> HTML (python-markdown) mit Mermaid-Diagrammen (mermaid.js) -> PDF (headless Chrome).
import os, re, sys, html, subprocess, glob
import markdown

HERE = os.path.dirname(os.path.abspath(__file__))

# Reihenfolge der Kapitel
ORDER = ["00-index",
         "01-einleitung","01b-board-detail","H1-hardware-fpga-detail","H2-schaltplan",
         "G1-transistor-gatter","G2-zahlensysteme","G3-boolesche-logik","G4-flipflops-fsm","G5-pipelining-timing",
         "G6-speicher-technologien","G7-assembler-elf","G8-compiler-linker","G9-speicherhierarchie-cache",
         "G10-mmio-busse","G11-interrupts-konzept","G12-virtueller-speicher-konzept","G13-betriebssystem-grundlagen",
         "G14-serielle-busse","G15-fehlererkennung-crc",
         "G16-von-neumann-befehlszyklus","G17-digitale-signale","G18-open-source-fpga-flow",
         "02-fpga-grundlagen","03-verilog-crashkurs","04-toolchain",
         "05-prozessor-grundlagen","06-riscv-isa",
         "07-rv32i-kern","08-m-extension","09-a-extension","10-privilegien-csr-traps",
         "11-mmu-sv32","12-clint-plic","13-sdram","14-soc-top","KS-kern-schema-ressourcen","MC-multicore-variante",
         "15-bare-metal","16-sbi","17-boot-chain",
         "18-linux-anforderungen","19-kernel-bauen","20-linux-boot-intern","21-debugging-ausblick",
         "V1-datenpfad-detail","V2-mmu-walk-beispiel","V3-sdram-timing","V4-sbi-aufruf-detail",
         "V5-trap-irq-detail","V6-atomics-detail","V7-soc-bus-detail","V8-boot-vorgang-detail",
         "V9-pll-takt-detail","V10-m-extension-detail","V11-sd-blockread-detail","V12-canopen-fluss-detail",
         "V13-timer-irq-detail",
         "S1-werkzeuge-ide","S2-ide-bedienen","SIM-cpu-im-simulator","S3-kern-simulieren","S4-bitstream-board",
         "S5-linux-selbst-bauen","S8-linux-build-make-detail","L1-kernel-schritt-fuer-schritt",
         "S6-micropython","S7-kernel-modul",
         "KP1-kernel-programmierung-grundlagen","KP2-kernel-module-programmieren",
         "KP3-kernel-zeichengeraete","KP4-kernel-treiber-hardware",
         "S9-simulation-debugging","S10-eigene-peripherie","S11-flash-brennen",
         "S12-bare-metal-workflow",
         "CP1-c-hardwarenah-grundlagen","CP2-c-compilieren-toolchain",
         "CP3-c-debuggen","CP4-c-uebertragung-zielsystem",
         "S13-micropython-nutzen",
         "E1-can-canopen","E2-pwm-spi-i2c-i2s","E3-grafik-tastatur-sd",
         "E4-ethernet-tcpip","E5-socket-programmierung","E6-ssh-sicherheit","CR-kryptoeinheit-sha256","CRP-krypto-programmierung",
         "K1-code-rv32i","K2-code-sbi","K3-code-canopen",
         "K4-code-mmu","K5-code-clint-plic","K6-code-sdram32",
         "K7-code-periph","K8-code-sd-fat","K9-code-ethernet","K10-code-micropython",
         "K11-code-uart","K12-code-minikernel","K13-code-bitcoin-miner",
         "A-befehlsreferenz","BR-befehlsliste-vollstaendig","B-speicherkarte","C-fehlerkatalog","C2-fehlerkatalog-erweitert",
         "D-glossar","D2-glossar-erweitert",
         "U1-aufgaben-loesungen",
         "INDEX-stichwortverzeichnis"]

MERMAID_RE = re.compile(r"```mermaid\n(.*?)\n```", re.DOTALL)

def convert(md_text):
    # Mermaid-Bloecke herausnehmen (sonst wuerde fenced_code sie als Code rendern)
    blocks = []
    def stash(m):
        blocks.append(m.group(1))
        return f"\n@@MERMAID{len(blocks)-1}@@\n"
    md_text = MERMAID_RE.sub(stash, md_text)
    htmlbody = markdown.markdown(md_text, extensions=["tables","fenced_code","toc","attr_list","sane_lists"])
    # Platzhalter durch <pre class="mermaid"> ersetzen (Inhalt escaped -> textContent = Rohtext)
    for i, b in enumerate(blocks):
        htmlbody = htmlbody.replace(f"<p>@@MERMAID{i}@@</p>",
                                    f'<pre class="mermaid">{html.escape(b)}</pre>')
    return htmlbody

parts = []
for name in ORDER:
    path = os.path.join(HERE, name + ".md")
    if not os.path.exists(path):
        print("WARN fehlt:", name, file=sys.stderr); continue
    parts.append(f'<section class="chapter" id="chap-{name}">'
                 + convert(open(path, encoding="utf-8").read()) + '</section>')

# Interne Sprünge: alle Links auf "<kapitel>.md" (Inhaltsverzeichnis + Querverweise)
# in PDF-interne Anker "#chap-<kapitel>" umschreiben, damit sie im PDF klickbar sind.
body_html = "".join(parts)
body_html = re.sub(r'href="([^":#]+)\.md(?:#[^"]*)?"', r'href="#chap-\1"', body_html)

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
/* Mermaid-Diagramme als zentrierte, abgesetzte Abbildungen (nicht umbrechen) */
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
p img { display:block; margin:0.6em auto; border:1px solid #ccd; border-radius:4px;
        break-inside:avoid; page-break-inside:avoid; }
"""

MERMAID_JS = """
<script type="module">
  import mermaid from 'https://cdn.jsdelivr.net/npm/mermaid@10.9.1/dist/mermaid.esm.min.mjs';
  // WICHTIG: htmlLabels:false -> Beschriftungen als SVG-<text> statt <foreignObject>.
  // Chromes print-to-pdf zeichnet foreignObject (HTML-in-SVG) NICHT -> sonst leere Diagramme.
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
  // Jedes Diagramm EINZELN rendern: ein Fehler blankt dann nicht die anderen.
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

doc = f"""<!doctype html><html lang="de"><head><meta charset="utf-8">
<title>Vom Transistor zum Linux - ich baue meinen Prozessor selbst (von Mammut)</title><style>{CSS}</style></head>
<body>{body_html}{MERMAID_JS}</body></html>"""

out_html = os.path.join(HERE, "buch.html")
open(out_html, "w", encoding="utf-8").write(doc)
print("HTML geschrieben:", out_html, f"({len(doc)//1024} KB)")

# HTML -> PDF via headless Chrome
out_pdf = os.path.join(HERE, "Vom-Transistor-zum-Linux.pdf")
chrome = next((c for c in ["google-chrome","google-chrome-stable","chromium","chromium-browser"]
               if subprocess.run(["which",c],capture_output=True).returncode==0), None)
if not chrome:
    print("Kein Chrome gefunden – HTML liegt vor, bitte manuell drucken.", file=sys.stderr); sys.exit(2)
cmd = [chrome, "--headless=new", "--disable-gpu", "--no-sandbox",
       "--virtual-time-budget=40000", "--run-all-compositor-stages-before-draw",
       "--no-pdf-header-footer", "--generate-pdf-document-outline",
       f"--print-to-pdf={out_pdf}", "file://"+out_html]
r = subprocess.run(cmd, capture_output=True, text=True)
if r.returncode != 0 or not os.path.exists(out_pdf):
    # Fallback 1: ohne Outline-Flag (aeltere Chrome-Versionen kennen es nicht)
    cmd1b = [chrome, "--headless=new", "--disable-gpu", "--no-sandbox",
             "--virtual-time-budget=40000", "--run-all-compositor-stages-before-draw",
             "--no-pdf-header-footer", f"--print-to-pdf={out_pdf}", "file://"+out_html]
    r = subprocess.run(cmd1b, capture_output=True, text=True)
if r.returncode != 0 or not os.path.exists(out_pdf):
    # Fallback 2: aeltere Chrome-Flagsyntax
    cmd2 = [chrome, "--headless", "--disable-gpu", "--no-sandbox",
            "--virtual-time-budget=40000", f"--print-to-pdf={out_pdf}", "file://"+out_html]
    r = subprocess.run(cmd2, capture_output=True, text=True)
if os.path.exists(out_pdf):
    print("PDF fertig:", out_pdf, f"({os.path.getsize(out_pdf)//1024} KB)")
else:
    print("PDF fehlgeschlagen:", r.stderr[-800:], file=sys.stderr); sys.exit(1)
