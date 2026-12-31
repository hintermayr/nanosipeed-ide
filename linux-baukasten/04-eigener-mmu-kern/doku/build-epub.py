#!/usr/bin/env python3
# build-epub.py - baut pro Band ein reflowable EPUB3 fuer Amazon KDP.
#
# Hinweis zu KPF: Echte .kpf-Dateien (Kindle Package Format) erzeugt nur Amazons
# "Kindle Previewer 3" / "Kindle Create" (GUI, Windows/Mac). KDP akzeptiert aber
# EPUB direkt und wandelt es selbst ins Kindle-Format um - EPUB ist das
# empfohlene Upload-Format. Wer dennoch ein KPF braucht, oeffnet das hier
# erzeugte EPUB einmalig in Kindle Previewer ("Export -> KPF").
#
# Wiederverwendung: Kapitel-Assembly + Mermaid->PNG kommen aus build-pandoc.py,
# Titel/Cover aus build-cover.py (DE = Hauptausgabe-Titel + cover-band{N}.jpg,
# EN = Volume-Titel + cover-volume{N}.jpg).
#
# Aufruf:  python3 build-epub.py [--lang de|en|both] [--band N] [--no-mermaid]
import os, sys, subprocess, argparse, importlib.util

HERE = os.path.dirname(os.path.abspath(__file__))
def _load(modname, filename):
    spec = importlib.util.spec_from_file_location(modname, os.path.join(HERE, filename))
    m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m); return m
bp  = _load("buildpdf", "build-pdf.py")
bpd = _load("buildpandoc", "build-pandoc.py")
bpc = _load("buildcover", "build-cover.py")

# Minimale EPUB-CSS: lange Code-Zeilen umbrechen statt abschneiden, Bilder passen
# sich der Seite an, Ueberschriften bleiben beisammen.
EPUB_CSS = """
code, pre { font-family: monospace; white-space: pre-wrap; word-wrap: break-word;
            overflow-wrap: break-word; font-size: 0.82em; }
pre { background: #f4f4f4; padding: 0.5em; border-radius: 4px; }
img { max-width: 100%; height: auto; }
h1, h2, h3 { page-break-after: avoid; }
table { font-size: 0.85em; border-collapse: collapse; }
td, th { border: 1px solid #ccc; padding: 0.2em 0.4em; }
blockquote { color: #333; border-left: 3px solid #ccc; padding-left: 0.8em; }
"""

def cover_file(num, lang):
    stem = f"cover-band{num}" if lang == "de" else f"cover-volume{num}"
    for ext in (".jpg", ".png"):
        p = os.path.join(HERE, stem + ext)
        if os.path.exists(p):
            return p
    return None

def build_epub(num, chapters, lang, do_mermaid=True):
    title, subtitle = bpc.titles(num, lang)
    series = ("Vom Transistor zum Linux - ein FPGA-Selbstbau in vier Baenden"
              if lang == "de" else
              "From transistor to Linux - an FPGA self-build in four volumes")
    body = bpd.assemble(num, chapters, lang)
    if not body.strip():
        print(f"Band {num} ({lang}): keine Quellen -> uebersprungen.", file=sys.stderr)
        return False

    if do_mermaid and "```mermaid" in body:
        n_total = body.count("```mermaid")
        print(f"Band {num} ({lang}): {n_total} Mermaid-Diagramme rendern ...")
        body, n_img, n_txt = bpd.render_mermaid_text(num, body, lang)
        print(f"Band {num} ({lang}): {n_img} als Bild, {n_txt} als Quelltext-Fallback")
    elif "```mermaid" in body:
        body = bpd.relabel_mermaid(body, lang)

    raw = os.path.join(HERE, f".epub_{lang}_b{num}.md")
    open(raw, "w", encoding="utf-8").write(body)
    css = os.path.join(HERE, ".epub.css")
    open(css, "w").write(EPUB_CSS)

    stem = f"Band{num}" if lang == "de" else f"Volume{num}"
    outepub = os.path.join(HERE, f"kdp-{stem}-{lang}.epub")
    cover = cover_file(num, lang)
    date = subprocess.run(["date", "+%Y-%m-%d"], capture_output=True, text=True).stdout.strip()

    cmd = [
        "pandoc", raw, "-o", outepub,
        "-f", "markdown+pipe_tables-implicit_figures",
        "-t", "epub3",
        "--toc", "--toc-depth=2",
        "--epub-chapter-level=1",
        "--resource-path", HERE + os.pathsep + bpd.src_dir(lang),
        "--css", css,
        "-M", f"title={title}",
        "-M", f"subtitle={subtitle}",
        "-M", f"author={bp.AUTHOR_NAME} ({bp.AUTHOR_ALIAS})",
        "-M", f"lang={lang}",
        "-M", f"date={date}",
        "-M", f"publisher={bp.AUTHOR_NAME}",
        "-M", f"rights=(c) {bp.COPYRIGHT_YEAR} {bp.AUTHOR_NAME}. Alle Rechte vorbehalten."
               if lang == "de" else
               f"rights=(c) {bp.COPYRIGHT_YEAR} {bp.AUTHOR_NAME}. All rights reserved.",
        "-M", f"description={subtitle} | {series}",
    ]
    if cover:
        cmd += ["--epub-cover-image", cover]
    else:
        print(f"Band {num} ({lang}): WARNUNG - kein Cover gefunden "
              f"(erst build-cover.py laufen lassen).", file=sys.stderr)

    print(f"Band {num} ({lang}): pandoc -> epub3 ...")
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0 or not os.path.exists(outepub):
        print(f"Band {num} ({lang}): PANDOC-FEHLER:\n" + (r.stderr or r.stdout)[-1500:],
              file=sys.stderr)
        return False
    print(f"Band {num} ({lang}): EPUB fertig -> {os.path.basename(outepub)} "
          f"({os.path.getsize(outepub)//1024} KB)")
    return True

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lang", choices=["de", "en", "both"], default="both")
    ap.add_argument("--band", type=int, default=0, help="nur dieser Band, 0=alle")
    ap.add_argument("--no-mermaid", action="store_true")
    a = ap.parse_args()
    langs = ["de", "en"] if a.lang == "both" else [a.lang]
    vols = [(v[0], v[4]) for v in bp.VOLUMES]
    if a.band:
        vols = [x for x in vols if x[0] == a.band]
    ok = True
    for lang in langs:
        for num, chapters in vols:
            ok = build_epub(num, chapters, lang, not a.no_mermaid) and ok
    print("Fertig." if ok else "Fertig mit Fehlern.", file=sys.stderr)
    sys.exit(0 if ok else 1)

if __name__ == "__main__":
    main()
