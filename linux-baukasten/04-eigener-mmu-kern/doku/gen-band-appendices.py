#!/usr/bin/env python3
# Erzeugt pro Band: GLn-begriffe-bandN.md (Glossar der im Band verwendeten Begriffe)
# und IXn-stichwortverzeichnis-bandN.md (Stichwortverzeichnis des Bandes).
# Quellen: build-pdf.py (BAND-Listen), INDEX-stichwortverzeichnis.md, D-/D2-glossar.
import re, os
HERE="/home/mammut/C_programs/nanosipeed_ide/linux-baukasten/04-eigener-mmu-kern/doku"
def rd(p): return open(os.path.join(HERE,p),encoding="utf-8").read()

# --- BAND-Listen aus build-pdf.py ---
bp=rd("build-pdf.py")
def band_list(name):
    m=re.search(name+r"\s*=\s*\[(.*?)\]", bp, re.S)
    return re.findall(r'"([^"]+)"', m.group(1))
BANDS={1:band_list("BAND1"),2:band_list("BAND2"),3:band_list("BAND3")}
TITLES={1:"Vom Transistor zur CPU",2:"Linux fuer den FPGA-Prozessor",3:"Die Schnittstellen"}

def norm(code):            # "02"->"2", "01b"->"1b", "G10"->"G10"
    return re.sub(r'^0+(?=.)','',code)
def code_of(fname):        # "G10-mmio-busse" -> "G10"
    return fname.split("-",1)[0]

# code(normalisiert) -> band
CODE2BAND={}
for b,lst in BANDS.items():
    for f in lst:
        CODE2BAND[norm(code_of(f))]=b

# Dateien, die selbst Anhang sind (nicht als "Vorkommen" zaehlen / nicht scannen)
APPENDIXCODES={"D","D2","INDEX","C","C2","UE1","UE2","UE3","GL1","GL2","GL3","IX1","IX2","IX3"}

# --- INDEX parsen: Term -> [codes] ---
idx=rd("INDEX-stichwortverzeichnis.md")
entries=[]  # (term, [codes])
for line in idx.splitlines():
    m=re.match(r'-\s+\*\*(.+?)\*\*\s+[—-]\s+(.+)$', line)
    if not m: continue
    term=m.group(1).strip()
    codes=[]
    for tok in m.group(2).split(","):
        tok=tok.strip()
        if tok.startswith("u."): continue      # "u. a."
        tok=tok.rstrip(".")
        if tok: codes.append(tok)
    entries.append((term,codes))

# --- Band-Text zum Suchen (fuer Glossar-Scoping) ---
def band_text(b):
    t=[]
    for f in BANDS[b]:
        if norm(code_of(f)) in APPENDIXCODES: continue
        p=os.path.join(HERE,f+".md")
        if os.path.exists(p): t.append(open(p,encoding="utf-8").read())
    return "\n".join(t)
BANDTEXT={b:band_text(b) for b in (1,2,3)}

# --- Glossare parsen: [(term, entry_md)] ---
def parse_gloss(fn):
    txt=rd(fn)
    out=[]
    for para in re.split(r'\n\s*\n', txt):
        para=para.strip()
        m=re.match(r'\*\*(.+?)\*\*', para)
        if m and not para.startswith("#"):
            out.append((m.group(1).strip(), para))
    return out
GLOSS=parse_gloss("D-glossar.md")+parse_gloss("D2-glossar-erweitert.md")
# Duplikate nach Term (erste Definition gewinnt)
seen=set(); GLOSS=[(t,e) for (t,e) in GLOSS if not (t.lower() in seen or seen.add(t.lower()))]

def term_in_band(term,b):
    # Kandidaten-Begriffe (Hauptbegriff + Teile bei "/"), Wortgrenzen-Suche
    cands=[term]
    if " / " in term: cands=[p.strip() for p in term.split("/")]
    for c in cands:
        if not c: continue
        pat=re.compile(r'(?<!\w)'+re.escape(c)+r'(?!\w)', re.IGNORECASE)
        if pat.search(BANDTEXT[b]): return True
    return False

# --- Ausgabe schreiben ---
def letter(s):
    c=s[0].upper()
    return c if c.isalpha() else "0-9/Sonderzeichen"

# Nur Band 1 und 2 bekommen eigene (gescopte) Anhaenge. Band 3 enthaelt bereits
# die vollstaendigen Master-Glossare (D, D2) und das banduebergreifende
# Gesamt-Stichwortverzeichnis (INDEX), auf die GL1/GL2/IX1/IX2 verweisen.
for b in (1,2):
    # ---- Index des Bandes ----
    rows=[]
    for term,codes in entries:
        bc=[c for c in codes if CODE2BAND.get(norm(c))==b]
        if bc: rows.append((term,bc))
    rows.sort(key=lambda x:(x[0].lower()))
    out=[f"# Stichwortverzeichnis – Band {b}",
         "",
         f"Stichwörter dieses Bandes („{TITLES[b]}“) mit Verweisen auf die **Kapitel** "
         f"dieses Bandes, in denen sie den stärksten Bezug haben. Das bandübergreifende "
         f"Gesamtverzeichnis steht in Band 3.",
         ""]
    cur=None
    for term,bc in rows:
        L=letter(term)
        if L!=cur: cur=L; out+=["",f"## {L}",""]
        out.append(f"- **{term}** — {', '.join(bc)}")
    open(os.path.join(HERE,f"IX{b}-stichwortverzeichnis-band{b}.md"),"w",encoding="utf-8").write("\n".join(out)+"\n")
    nidx=len(rows)

    # ---- Glossar des Bandes ----
    g=[(t,e) for (t,e) in GLOSS if term_in_band(t,b)]
    g.sort(key=lambda x:x[0].lower())
    out=[f"# Begriffe in Band {b}",
         "",
         f"Kurzerklärungen der in Band {b} („{TITLES[b]}“) verwendeten Fachbegriffe "
         f"(1–3 Sätze, mit Kapitelverweis in Klammern). Für das vollständige, "
         f"bandübergreifende Glossar siehe Band 3 (Glossar D / D2).",
         ""]
    cur=None
    for t,e in g:
        L=letter(t)
        if L!=cur: cur=L; out+=["",f"## {L}",""]
        out.append(e); out.append("")
    open(os.path.join(HERE,f"GL{b}-begriffe-band{b}.md"),"w",encoding="utf-8").write("\n".join(out)+"\n")
    print(f"Band {b}: Index {nidx} Stichwörter, Glossar {len(g)} Begriffe")
