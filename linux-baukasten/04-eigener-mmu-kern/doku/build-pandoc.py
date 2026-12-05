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
        "author": "Mammut",
        "toc_title": "Inhaltsverzeichnis",
        "vol": {
            1: ("Vom Transistor zur CPU", "Ein FPGA-Prozessor von Grund auf", "Band1-Vom-Transistor-zur-CPU-pandoc.pdf"),
            2: ("Linux fuer den FPGA-Prozessor", "Ein Betriebssystem fuer den eigenen Kern", "Band2-Linux-fuer-den-FPGA-Prozessor-pandoc.pdf"),
            3: ("Die Schnittstellen", "Peripherie, Netzwerk und Krypto", "Band3-Die-Schnittstellen-pandoc.pdf"),
        },
    },
    "en": {
        "author": "Mammut",
        "toc_title": "Contents",
        "vol": {
            1: ("From Transistor to CPU", "Building an FPGA processor from the ground up", "Volume1-From-Transistor-to-CPU-pandoc.pdf"),
            2: ("Linux for the FPGA Processor", "An operating system for your own core", "Volume2-Linux-for-the-FPGA-Processor-pandoc.pdf"),
            3: ("The Interfaces", "Peripherals, networking and crypto", "Volume3-The-Interfaces-pandoc.pdf"),
        },
    },
}

LATEX_HEADER = r"""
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
"""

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

def render_mermaid(md_in, md_out):
    """mermaid-cli (mmdc) im Markdown-Modus: rendert alle ```mermaid-Bloecke zu
    PNG und schreibt das Markdown mit Bild-Verweisen um. True bei Erfolg."""
    cfg = os.path.join(HERE, ".puppeteer.json")
    open(cfg, "w").write(json.dumps({"args": ["--no-sandbox", "--disable-gpu"]}))
    mmcfg = os.path.join(HERE, ".mmdc.json")
    open(mmcfg, "w").write(json.dumps({"theme": "neutral", "flowchart": {"htmlLabels": True}}))
    env = dict(os.environ)
    ch = chrome_path()
    if ch:
        env["PUPPETEER_EXECUTABLE_PATH"] = ch
    cmd = ["npx", "-y", "@mermaid-js/mermaid-cli", "-i", md_in, "-o", md_out,
           "-e", "png", "-s", "2", "-p", cfg, "-c", mmcfg, "-b", "white"]
    try:
        r = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=3600)
    except Exception as e:
        print(f"  mermaid-cli nicht ausfuehrbar: {e}", file=sys.stderr); return False
    if r.returncode != 0:
        print("  mermaid-cli Fehler (Mermaid bleibt als Quelltext):\n   " +
              (r.stderr or r.stdout)[-400:], file=sys.stderr)
        return False
    return True

def build_band(num, chapters, lang, do_mermaid=True, limit=None):
    m = META[lang]; title, subtitle, outname = m["vol"][num]
    if limit:
        chapters = chapters[:limit]
    body = assemble(num, chapters, lang)
    if not body.strip():
        print(f"Band {num} ({lang}): keine Quellen -> uebersprungen.", file=sys.stderr); return
    raw = os.path.join(HERE, f".band{num}_{lang}.md")
    open(raw, "w", encoding="utf-8").write(body)

    src = raw
    rendered = False
    if do_mermaid and "```mermaid" in body:
        merged = os.path.join(HERE, f".band{num}_{lang}.mmd.md")
        print(f"Band {num} ({lang}): Mermaid rendern ...")
        if render_mermaid(raw, merged) and os.path.exists(merged):
            src = merged; rendered = True
    if not rendered and "```mermaid" in body:
        # Fallback: Mermaid-Quelltext als beschriftetes Listing (kein Bild-Render)
        body2 = relabel_mermaid(body, lang)
        open(raw, "w", encoding="utf-8").write(body2)
        src = raw

    outpdf = os.path.join(HERE, outname)
    hdr = os.path.join(HERE, f".header_{lang}.tex")
    open(hdr, "w").write(LATEX_HEADER)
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
        "-M", f"subtitle={subtitle}",
        "-M", f"author={m['author']}",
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
