#!/usr/bin/env python3
# build-cover.py - erzeugt pro Band ein eigenstaendiges, hochaufgeloestes
# STORE-COVER (Google Play Books verlangt mind. 1400 px kurze Seite in guter
# Qualitaet). Design = 1:1 im Stil der deutschen build-pdf.py-Titelseiten:
# Akzentbalken, Band-Badge (gesperrt), Titel + Untertitel in Akzentfarbe,
# gerahmtes Mammut-Foto mit ueberlagertem Schriftzug "Mammut", Reihenzeile,
# Autor, Akzentlinie.
#
# Ausgabe je Band: cover-band{N}.jpg (1600x2400, RGB, Qualitaet 92) + .png.
# Technik: HTML -> headless Chrome Screenshot bei device-scale-factor 2
# (3200x4800), danach mit Lanczos auf 1600x2400 heruntergerechnet. So ist der
# Text supersampling-scharf und das Foto bleibt nahe seiner nativen Aufloesung
# (Quelle 1402x1122) statt hochskaliert und damit unscharf zu werden.
#
# Aufruf:  python3 build-cover.py [--lang de|en|both] [--band N]
import os, sys, html, subprocess, argparse, importlib.util

HERE = os.path.dirname(os.path.abspath(__file__))
def _load(modname, filename):
    spec = importlib.util.spec_from_file_location(modname, os.path.join(HERE, filename))
    m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m); return m
bp  = _load("buildpdf", "build-pdf.py")        # ACCENT, Foto, Autor, dt. Titel (VOLUMES)
bpd = _load("buildpandoc", "build-pandoc.py")  # META (engl. Titel)

W, H = 1600, 2400            # Zielmasse des Covers (2:3, ueber Googles Minimum)
DSF = 2                      # Supersampling fuer scharfen Text

# Reihenzeile und Band-Etikett je Sprache (HTML).
SERIES = {
    "de": "Vom Transistor zum Linux &middot; ein FPGA-Selbstbau in vier Bänden",
    "en": "From transistor to Linux &middot; an FPGA self-build in four volumes",
}
BAND_LABEL = {"de": "BAND", "en": "VOLUME"}

def titles(num, lang):
    """(Titel, Untertitel) je Sprache. DE = Hauptausgabe (build-pdf.py VOLUMES),
    EN = Volume-Ausgabe (build-pandoc.py META)."""
    if lang == "de":
        v = next(v for v in bp.VOLUMES if v[0] == num)
        return v[1], v[2]
    t, s, _ = bpd.META["en"]["vol"][num]
    return t, s

def cover_page(num, title, subtitle, lang):
    a = bp.ACCENT[num]
    return f"""<!DOCTYPE html><html><head><meta charset="utf-8"><style>
  * {{ margin:0; padding:0; box-sizing:border-box; }}
  html,body {{ width:{W}px; height:{H}px; }}
  body {{ font-family:"DejaVu Sans","Arial",sans-serif;
         -webkit-font-smoothing:antialiased; background:#ffffff; }}
  .cover {{ position:relative; width:{W}px; height:{H}px; overflow:hidden;
           display:flex; flex-direction:column; align-items:center;
           text-align:center; }}
  .topbar {{ width:100%; height:150px; background:{a}; flex:none; }}
  .pad {{ width:100%; padding:0 150px; display:flex; flex-direction:column;
         align-items:center; flex:1 1 auto; }}
  .band {{ margin-top:110px; font-size:42px; font-weight:bold;
          letter-spacing:22px; color:{a}; text-indent:22px; }}
  .title {{ margin-top:40px; font-size:78px; font-weight:bold; color:{a};
           line-height:1.14; }}
  .sub {{ margin-top:34px; font-size:40px; font-style:italic; color:#444444;
         line-height:1.3; }}
  .photo {{ position:relative; margin-top:70px; width:1300px; flex:none;
           border-radius:12px; overflow:hidden;
           box-shadow:0 16px 34px rgba(0,0,0,0.22); }}
  .photo img {{ display:block; width:100%; height:auto; }}
  .wordmark {{ position:absolute; left:5%; top:29%; font-size:118px;
              font-weight:bold; letter-spacing:10px; color:{a};
              text-shadow:0 2px 0 #fff, 0 0 26px rgba(255,255,255,0.95); }}
  .series {{ margin-top:64px; font-size:32px; color:#6a7a93; }}
  .spacer {{ flex:1 1 auto; }}
  .author {{ font-size:46px; font-weight:bold; color:#111111; }}
  .rule {{ margin-top:34px; margin-bottom:96px; width:520px; height:9px;
          border-radius:5px; background:{a}; }}
</style></head><body>
  <div class="cover">
    <div class="topbar"></div>
    <div class="pad">
      <div class="band">{BAND_LABEL[lang]}&nbsp;{num}</div>
      <div class="title">{html.escape(title)}</div>
      <div class="sub">{html.escape(subtitle)}</div>
      <figure class="photo">
        <img src="{bp.mammut_photo_uri()}" alt="Mammut">
        <figcaption class="wordmark">Mammut</figcaption>
      </figure>
      <div class="series">{SERIES[lang]}</div>
      <div class="spacer"></div>
      <div class="author">{html.escape(bp.AUTHOR_NAME)}</div>
      <div class="rule"></div>
    </div>
  </div>
</body></html>"""

def render(num, lang):
    title, subtitle = titles(num, lang)
    chrome = bp.find_chrome()
    if not chrome:
        print("Kein Chrome gefunden.", file=sys.stderr); return False
    stem      = f"cover-band{num}" if lang == "de" else f"cover-volume{num}"
    html_path = os.path.join(HERE, f".{stem}.html")
    big_png   = os.path.join(HERE, f".{stem}-big.png")
    out_png   = os.path.join(HERE, f"{stem}.png")
    out_jpg   = os.path.join(HERE, f"{stem}.jpg")
    open(html_path, "w", encoding="utf-8").write(cover_page(num, title, subtitle, lang))
    cmd = [chrome, "--headless=new", "--disable-gpu", "--no-sandbox",
           "--hide-scrollbars", "--default-background-color=FFFFFFFF",
           f"--force-device-scale-factor={DSF}",
           f"--window-size={W},{H}",
           f"--screenshot={big_png}", "file://" + html_path]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if not os.path.exists(big_png):
        print(f"Band {num}: Chrome-Screenshot fehlgeschlagen:\n{r.stderr[-800:]}",
              file=sys.stderr); return False
    from PIL import Image
    im = Image.open(big_png).convert("RGB")
    im = im.resize((W, H), Image.LANCZOS)        # Supersampling -> scharf
    im.save(out_png, "PNG")
    im.save(out_jpg, "JPEG", quality=92, subsampling=0, optimize=True)
    os.remove(big_png); os.remove(html_path)
    print(f"{stem}.jpg / .png fertig ({lang}, {W}x{H}, "
          f"{os.path.getsize(out_jpg)//1024} KB JPG)")
    return True

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lang", choices=["de", "en", "both"], default="both")
    ap.add_argument("--band", type=int, default=0, help="nur dieser Band, 0=alle")
    a = ap.parse_args()
    langs = ["de", "en"] if a.lang == "both" else [a.lang]
    ok = True
    for lang in langs:
        for v in bp.VOLUMES:
            num = v[0]
            if a.band and num != a.band:
                continue
            ok = render(num, lang) and ok
    sys.exit(0 if ok else 1)

if __name__ == "__main__":
    main()
