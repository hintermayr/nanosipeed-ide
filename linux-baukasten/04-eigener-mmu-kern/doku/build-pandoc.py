#!/usr/bin/env python3
# build-pandoc.py - baut die DREI Baende als PDF ueber pandoc + xelatex
# (Alternative/Ergaenzung zum Headless-Chrome-Weg build-pdf.py).
#
# Ablauf je Band:
#   1. Kapitel-Markdown in der Reihenfolge aus build-pdf.py (VOLUMES) zusammenfuegen.
#   2. Mermaid-Bloecke mit mermaid-cli (mmdc) zu PNG rendern (System-Chrome ueber
#      PUPPETEER_EXECUTABLE_PATH) und das Markdown auf ![](...) umschreiben.
#      Schlaegt mmdc fehl (offline / kein Chrome), bleibt der Mermaid-Quelltext als
#      Code-Listing stehen -> der Build gelingt trotzdem.
#   3. pandoc -> xelatex: documentclass=report (jede H1 = Kapitel auf neuer Seite),
#      TOC, DejaVu-Schriften, fvextra bricht lange Code-Zeilen um.
#
# Sprachen: de (Quellen in doku/) und en (Quellen in doku/en/).
# Aufruf:  python3 build-pandoc.py [--lang de|en|both] [--band N] [--no-mermaid] [--limit K]
import os, sys, re, subprocess, importlib.util, argparse, json, shutil

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("buildpdf", os.path.join(HERE, "build-pdf.py"))
bp = importlib.util.module_from_spec(spec); spec.loader.exec_module(bp)

CHROMES = ["/usr/bin/google-chrome", "/usr/bin/google-chrome-stable", "/snap/bin/chromium"]

# Band-weite Metadaten je Sprache (Titel/Untertitel/Dateiname)
META = {
    "de": {
        "author": "Martin Hintermayr (Mammut)",
        "email": "mammut@mnet-mail.de",
        "toc_title": "Inhaltsverzeichnis",
        "vol": {
            1: ("Vom Transistor zur CPU", "Ein FPGA-Prozessor von Grund auf", "Band1-Vom-Transistor-zur-CPU-pandoc.pdf"),
            2: ("Linux fuer den FPGA-Prozessor", "Ein Betriebssystem fuer den eigenen Kern", "Band2-Linux-fuer-den-FPGA-Prozessor-pandoc.pdf"),
            3: ("Die Schnittstellen", "Peripherie, Netzwerk und Krypto", "Band3-Die-Schnittstellen-pandoc.pdf"),
            4: ("TensorFlow Lite mit Mammut", "Jetzt baue ich eine NPU zu meinem Linux-Prozessor", "Band4-TensorFlowLite-mit-Mammut-pandoc.pdf"),
        },
    },
    "en": {
        "author": "Martin Hintermayr (Mammut)",
        "email": "mammut@mnet-mail.de",
        "toc_title": "Contents",
        "vol": {
            1: ("From Transistor to CPU", "Building an FPGA processor from the ground up", "Volume1-From-Transistor-to-CPU-pandoc.pdf"),
            2: ("Linux for the FPGA Processor", "An operating system for your own core", "Volume2-Linux-for-the-FPGA-Processor-pandoc.pdf"),
            3: ("The Interfaces", "Peripherals, networking and crypto", "Volume3-The-Interfaces-pandoc.pdf"),
            4: ("TensorFlow Lite with Mammut", "Now I build an NPU for my Linux processor", "Volume4-TensorFlow-Lite-with-Mammut-pandoc.pdf"),
        },
    },
}

# Grund-Header (Pakete + Satzspiegel), fuer alle Baende/Sprachen gleich.
LATEX_HEADER_BASE = r"""
\usepackage{fvextra}
\DefineVerbatimEnvironment{Highlighting}{Verbatim}{breaklines,breakanywhere,fontsize=\footnotesize,commandchars=\\\{\}}
\fvset{breaklines=true,breakanywhere=true,fontsize=\footnotesize}
\usepackage{microtype}
\usepackage{longtable,booktabs,array}
\setlength{\emergencystretch}{3em}
\usepackage{etoolbox}
% Tabellen etwas kleiner, damit breite Tabellen nicht ueberlaufen
\AtBeginEnvironment{longtable}{\footnotesize}
% Kapitelstart nicht auf neuer ungerader Seite erzwingen (einseitig)
\makeatletter
\renewcommand\chapter{\clearpage\global\@topnum\z@\@afterindentfalse\secdef\@chapter\@schapter}
\makeatother
% Fuers Design-Cover: Foto + ueberlagerter Schriftzug, Akzentbalken, Sperrsatz
\usepackage{graphicx}
\usepackage{tikz}
\usepackage{overpic}
"""

# Reihenzeile und Band-/Volume-Etikett je Sprache (fuer die Titelseite).
SERIES_LINE = {
    "de": r"Vom Transistor zum Linux \textperiodcentered{} ein FPGA-Selbstbau in vier B\"anden",
    "en": r"From transistor to Linux \textperiodcentered{} an FPGA self-build in four volumes",
}
BAND_LABEL = {"de": "BAND", "en": "VOLUME"}

# Design-Titelseite als eigenes \maketitle, 1:1 im Stil der deutschen
# build-pdf.py-Ausgaben: Akzentbalken oben, Band-Badge (gesperrt), Titel +
# Untertitel in Akzentfarbe, gerahmtes Mammut-Foto mit ueberlagertem
# Schriftzug "Mammut", Reihenzeile, Akzentlinie unten.
COVER_TEMPLATE = r"""
\definecolor{mammutaccent}{HTML}{__HEX__}
\definecolor{mammutsub}{HTML}{444444}
\definecolor{mammutseries}{HTML}{6A7A93}
\renewcommand{\maketitle}{%
  \thispagestyle{empty}%
  \begingroup\sffamily\centering
  \noindent\hspace*{-20mm}{\color{mammutaccent}\rule{\paperwidth}{11mm}}\par
  \vspace{12mm}
  {\color{mammutaccent}\bfseries\fontsize{15}{18}\selectfont \textls[600]{__BANDLABEL__~__NUM__}\par}
  \vspace{5mm}
  {\color{mammutaccent}\bfseries\fontsize{26}{30}\selectfont __TITLE__\par}
  \vspace{3mm}
  {\color{mammutsub}\itshape\fontsize{14}{18}\selectfont __SUBTITLE__\par}
  \vspace{8mm}
  \begin{overpic}[width=0.80\textwidth]{mammut_bw.png}%
    \put(4,54){\color{mammutaccent}\bfseries\fontsize{34}{34}\selectfont \textls[200]{Mammut}}%
  \end{overpic}\par
  \vspace{7mm}
  {\color{mammutseries}\fontsize{11}{14}\selectfont __SERIES__\par}
  \vspace{6mm}
  {\color{mammutaccent}\rule{0.58\textwidth}{3pt}}\par
  \endgroup
  \clearpage}
"""

def latex_header(num, lang, title, subtitle):
    """Grund-Header + per-Band-Design-Titelseite (Akzentfarbe aus build-pdf.py)."""
    cover = (COVER_TEMPLATE
             .replace("__HEX__", bp.ACCENT[num].lstrip("#").upper())
             .replace("__BANDLABEL__", BAND_LABEL[lang])
             .replace("__NUM__", str(num))
             .replace("__SERIES__", SERIES_LINE[lang])
             .replace("__TITLE__", title)
             .replace("__SUBTITLE__", subtitle))
    return LATEX_HEADER_BASE + cover

def chrome_path():
    return next((c for c in CHROMES if os.path.exists(c)), None)

def src_dir(lang):
    return HERE if lang == "de" else os.path.join(HERE, "en")

MERMAID_FENCE = re.compile(r"```mermaid[ \t]*\n(.*?)\n```", re.DOTALL)

def relabel_mermaid(txt, lang):
    """Mermaid-Bloecke in beschriftete Verbatim-Listings umwandeln (Fallback, wenn
    keine Bild-Renderung moeglich ist). Der Diagramm-Quelltext bleibt lesbar."""
    cap = "Diagramm (Mermaid-Quelltext):" if lang == "de" else "Diagram (Mermaid source):"
    return MERMAID_FENCE.sub(lambda m: f"**{cap}**\n\n```text\n{m.group(1)}\n```", txt)

def assemble(num, chapters, lang):
    """Kapitel zusammenfuegen -> eine Markdown-Datei. Fehlende Kapitel (z.B. noch
    nicht uebersetzt) werden mit Hinweis uebersprungen."""
    sd = src_dir(lang)
    parts, missing = [], []
    for name in chapters:
        p = os.path.join(sd, name + ".md")
        if not os.path.exists(p):
            missing.append(name); continue
        txt = open(p, encoding="utf-8").read()
        # sicherstellen, dass jedes Kapitel mit einer H1 beginnt (eigene \chapter-Seite)
        if not re.match(r"\s*#\s", txt):
            txt = "# " + bp.chapter_title(name) + "\n\n" + txt
        parts.append(txt.rstrip() + "\n")
    if missing:
        print(f"  Band {num} ({lang}): {len(missing)} Kapitel fehlen "
              f"(z.B. {', '.join(missing[:3])}{' ...' if len(missing)>3 else ''})", file=sys.stderr)
    return "\n\n".join(parts)

def _mmdc_cfgs():
    """Puppeteer-/mermaid-Konfig einmalig schreiben, Pfade zurueckgeben."""
    cfg = os.path.join(HERE, ".puppeteer.json")
    open(cfg, "w").write(json.dumps({"args": ["--disable-gpu", "--no-sandbox"]}))
    mmcfg = os.path.join(HERE, ".mmdc.json")
    open(mmcfg, "w").write(json.dumps(
        {"theme": "neutral", "flowchart": {"htmlLabels": True}, "maxTextSize": 200000}))
    return cfg, mmcfg

def _mmdc_env():
    env = dict(os.environ)
    ch = chrome_path()
    if ch:
        env["PUPPETEER_EXECUTABLE_PATH"] = ch
    return env

def _render_one_png(src_mmd, out_png, cfg, mmcfg, env):
    """Ein einzelnes Mermaid-Diagramm -> PNG. Probiert Skalierung 2, dann 1
    (hohe Diagramme sprengen bei -s2 das Chrome-Screenshot-Limit). True = Bild da."""
    for scale in ("2", "1"):
        cmd = ["npx", "-y", "@mermaid-js/mermaid-cli", "-i", src_mmd, "-o", out_png,
               "-e", "png", "-s", scale, "-p", cfg, "-c", mmcfg, "-b", "white"]
        try:
            r = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=600)
        except Exception:
            r = None
        if r is not None and r.returncode == 0 and os.path.exists(out_png) \
           and os.path.getsize(out_png) > 0:
            return True
    return False

def render_mermaid_text(num, body, lang):
    """Rendert jeden ```mermaid-Block EINZELN zu PNG und schreibt den Markdown-Text
    auf ![](png) um. Robust: ein nicht renderbares Diagramm faellt NUR fuer sich auf
    beschrifteten Quelltext zurueck, nicht der ganze Band. Gibt (text, n_img, n_txt)."""
    cfg, mmcfg = _mmdc_cfgs()
    env = _mmdc_env()
    imgdir = os.path.join(HERE, f".mmd_{lang}_b{num}")
    os.makedirs(imgdir, exist_ok=True)
    cap = "Diagramm (Mermaid-Quelltext):" if lang == "de" else "Diagram (Mermaid source):"
    st = {"i": 0, "img": 0, "txt": 0}

    def repl(m):
        st["i"] += 1; idx = st["i"]
        src = m.group(1)
        mmd = os.path.join(imgdir, f"d{idx}.mmd")
        png = os.path.join(imgdir, f"d{idx}.png")
        open(mmd, "w", encoding="utf-8").write(src + "\n")
        if _render_one_png(mmd, png, cfg, mmcfg, env):
            st["img"] += 1
            return f"![]({os.path.relpath(png, HERE)})"
        st["txt"] += 1
        return f"**{cap}**\n\n```text\n{src}\n```"

    out = MERMAID_FENCE.sub(repl, body)
    return out, st["img"], st["txt"]

def build_band(num, chapters, lang, do_mermaid=True, limit=None):
    m = META[lang]; title, subtitle, outname = m["vol"][num]
    if limit:
        chapters = chapters[:limit]
    body = assemble(num, chapters, lang)
    if not body.strip():
        print(f"Band {num} ({lang}): keine Quellen -> uebersprungen.", file=sys.stderr); return
    raw = os.path.join(HERE, f".band{num}_{lang}.md")

    if do_mermaid and "```mermaid" in body:
        n_total = body.count("```mermaid")
        print(f"Band {num} ({lang}): {n_total} Mermaid-Diagramme einzeln rendern ...")
        body, n_img, n_txt = render_mermaid_text(num, body, lang)
        print(f"Band {num} ({lang}): {n_img} als Bild, {n_txt} als Quelltext-Fallback")
    elif "```mermaid" in body:
        # Mermaid-Rendern abgeschaltet: Quelltext als beschriftetes Listing
        body = relabel_mermaid(body, lang)
    open(raw, "w", encoding="utf-8").write(body)
    src = raw

    outpdf = os.path.join(HERE, outname)
    hdr = os.path.join(HERE, f".header_{lang}_b{num}.tex")
    open(hdr, "w").write(latex_header(num, lang, title, subtitle))
    date = subprocess.run(["date", "+%Y-%m-%d"], capture_output=True, text=True).stdout.strip()
    cmd = [
        "pandoc", src, "-o", outpdf,
        "-f", "markdown+pipe_tables+raw_tex-implicit_figures",
        "--pdf-engine=xelatex",
        "--toc", "--toc-depth=2", "--number-sections",
        "--top-level-division=chapter",
        "--resource-path", HERE + os.pathsep + src_dir(lang),
        "-V", "documentclass=report",
        "-V", "geometry:a4paper,margin=20mm",
        "-V", "mainfont=DejaVu Serif",
        "-V", "sansfont=DejaVu Sans",
        "-V", "monofont=DejaVu Sans Mono",
        "-V", "fontsize=10pt",
        "-V", "colorlinks=true", "-V", "linkcolor=NavyBlue", "-V", "toccolor=NavyBlue",
        "-V", f"lang={'de' if lang=='de' else 'en'}",
        "-M", f"title={title}",
        "-M", f"author={m['author']} <{m['email']}>",
        "-M", f"date={date}",
        "-M", f"toc-title={m['toc_title']}",
        "--include-in-header", hdr,
    ]
    print(f"Band {num} ({lang}): pandoc -> xelatex ...")
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0 or not os.path.exists(outpdf):
        print(f"Band {num} ({lang}): PANDOC-FEHLER:\n" + (r.stderr or r.stdout)[-1500:], file=sys.stderr)
        return False
    print(f"Band {num} ({lang}): PDF fertig -> {outname} ({os.path.getsize(outpdf)//1024} KB)")
    return True

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lang", choices=["de", "en", "both"], default="de")
    ap.add_argument("--band", type=int, default=0, help="nur dieser Band (1/2/3), 0=alle")
    ap.add_argument("--no-mermaid", action="store_true")
    ap.add_argument("--limit", type=int, default=0, help="nur erste K Kapitel (Test)")
    a = ap.parse_args()
    langs = ["de", "en"] if a.lang == "both" else [a.lang]
    vols = [(v[0], v[4]) for v in bp.VOLUMES]
    if a.band:
        vols = [x for x in vols if x[0] == a.band]
    ok = True
    for lang in langs:
        for num, chapters in vols:
            ok = build_band(num, chapters, lang, not a.no_mermaid, a.limit or None) and ok
    print("Fertig." if ok else "Fertig mit Fehlern.", file=sys.stderr)
    sys.exit(0 if ok else 1)

if __name__ == "__main__":
    main()
