"""Patentfigurer: svarta linjer på vit A4, utan dolda linjer, skuggning eller mått – bara hänvisningssiffror.

    .venv/bin/python cad/patent.py <projekt> [--delar id,id] [--ut fil.pdf] [--png-mapp <mapp>]

Ritar ur delarnas STEP-solider (riktiga kanter, inte nät):
  Fig. 1      vy snett uppifrån (första sparade vyn i vyer.json om den finns, annars isometrisk)
  Fig. 2 …    ett tvärsnitt per sparat snitt i snittvyer.json, snittytorna snedstreckade (riktningen växlar per del)
  sista fig.  detaljförstoring (cirkel markerad i första snittet), om det finns något snitt

Synliga kanter räknas fram med OpenCascades hidden-line removal (samma princip som ritningsläget i en CAD);
dolda kanter ritas inte. Delarna tas från --delar, annars de som är synliga i appen (objekt.json "dolda") och har en .step.

Hänvisningssiffrorna läses från <projekt>/cad/patent.json {"siffror": {"<del-id>": "10", …}, "detalj": [x, y, r]}.
Saknas en del där får den nästa lediga jämna tal (10, 12, 14 …) och filen skrivs tillbaka, så att siffrorna
står kvar mellan körningarna och kan ändras för hand till samma siffror som i beskrivningen. En siffror-lista skrivs
ut sist (del → siffra) för avstämning mot texten.
Hur numreringen hänger ihop med beskrivningen och byrån: PATENTFIGURER.md.

Sidan följer EPO regel 46 / PRV: A4 stående, ritytan högst 170 × 262 mm (marginal 25 mm uppe och vänster, 15 mm höger,
10 mm nere), sidnummer "n/N" överst i mitten, siffror ≥ 3,2 mm höga, inga ramar runt ritytan.
"""
import argparse
import json
import math
import re
import sys
from pathlib import Path

import numpy as np

A4 = (210.0, 297.0)
MARG = {"v": 25.0, "h": 15.0, "o": 25.0, "n": 10.0}   # vänster, höger, uppe, nere (mm)
TEXT_MM = 3.6                    # versalhöjd för siffror (krav ≥ 3,2 mm)
LINJE = 0.35                     # synliga kanter (mm)
TUNN = 0.18                      # snedstreck, hänvisningslinjer, detaljcirkel
STRECK_AVST = 2.2                # avstånd mellan snedstreck på papperet (mm)
ETIKETT_LUFT = 9.0               # avstånd mellan ritning och sifferkolumn (mm)


# ---------------------------------------------------------------- geometri

def delar_att_rita(cad, valda=None):
    """[(id, namn)] för delarna som ritas – utan att läsa STEP (snabbt, för listan i appen)."""
    delar = json.loads((cad / "delar.json").read_text())["delar"]
    dolda = set()
    obj = cad / "objekt.json"
    if obj.exists():
        dolda = set(json.loads(obj.read_text()).get("dolda", []))
    ut = []
    for d in delar:
        pid = d["id"]
        if valda is not None:
            if pid not in valda:
                continue
        elif pid in dolda:
            continue
        if (cad / f"{pid}.step").exists():
            ut.append((pid, d.get("namn", pid)))
    if valda is not None:
        ordn = {p: i for i, p in enumerate(valda)}
        ut.sort(key=lambda t: ordn[t[0]])
    return ut


def las_delar(cad, valda=None):
    from build123d import import_step
    return [(pid, namn, import_step(str(cad / f"{pid}.step"))) for pid, namn in delar_att_rita(cad, valda)]


def punkter(e, n):
    """n punkter längs en kant. Längdparametrisering först; vissa kurvor (t.ex. projicerade splines) klarar inte
    den, då tas kurvans egen parameter, och sist bara ändpunkterna."""
    ts = np.linspace(0, 1, n)
    try:
        return np.array([tuple(e.position_at(t)) for t in ts])
    except Exception:
        pass
    try:
        from build123d import PositionMode
        return np.array([tuple(e.position_at(t, position_mode=PositionMode.PARAMETER)) for t in ts])
    except Exception:
        pass
    try:
        return np.array([tuple(e.start_point()), tuple(e.end_point())])
    except Exception:
        return None


def steg(text):
    """Förloppsrad till appen (läses rad för rad medan skriptet kör)."""
    print(f"steg: {text}", flush=True)


def _kanter_2d(kanter, tol=0.05):
    """Edges (z=0) → lista av polylinjer (N×2)."""
    ut = []
    for e in kanter:
        try:
            langd = e.length
        except Exception:
            continue
        if langd < 1e-6:
            continue
        rak = e.geom_type.name == "LINE" if hasattr(e.geom_type, "name") else str(e.geom_type) == "LINE"
        n = 2 if rak else max(8, min(200, int(langd / 0.4)))
        p = punkter(e, n)
        if p is not None and len(p) >= 2:
            ut.append(p[:, :2])
    return ut


def projicera(shape, riktning, upp, centrum):
    """Synliga kanter sedda längs `riktning` (från kameran mot centrum), parallellprojektion."""
    r = np.asarray(riktning, float)
    r /= np.linalg.norm(r)
    origo = np.asarray(centrum, float) - r * 1000.0
    synl, _dolda = shape.project_to_viewport(tuple(origo), tuple(upp), tuple(centrum))
    return _kanter_2d(synl)


def ram(riktning, upp, centrum):
    """Samma 2D-ram som project_to_viewport: origo i centrum, höger = riktning × upp, upp ortogonaliserad."""
    r = np.asarray(riktning, float)
    r = r / np.linalg.norm(r)
    h = np.cross(r, np.asarray(upp, float))
    h /= np.linalg.norm(h)
    u = np.cross(h, r)
    c = np.asarray(centrum, float)
    return lambda P: np.column_stack([(P - c) @ h, (P - c) @ u])


def yta_2d(f, T):
    """En plan yta (sedd rakt framifrån) → shapely-yta, via kanternas egna 3D-punkter (sluter exakt)."""
    linjer = []
    for e in f.edges():
        try:
            L = e.length
        except Exception:
            continue
        if L < 1e-9:
            continue
        rak = getattr(e.geom_type, "name", str(e.geom_type)) == "LINE"
        n = 2 if rak else max(8, min(200, int(L / 0.3)))
        P = punkter(e, n)
        if P is not None and len(P) >= 2:
            linjer.append(np.round(T(P), 5))
    return polygoner(linjer)


def _upp_for(riktning):
    r = np.asarray(riktning, float)
    r = r / np.linalg.norm(r)
    upp = np.array([0.0, 0.0, 1.0])
    if abs(r @ upp) > 0.95:
        upp = np.array([0.0, 1.0, 0.0])
    return tuple(upp)


def kapa(solid, axel, lage, tecken):
    """Behåll sidan där tecken·(p[axel] − lage) ≤ 0 (den sida som syns i appens snitt)."""
    from build123d import Box, Pos
    bb = solid.bounding_box()
    stor = 4 * max(bb.size.X, bb.size.Y, bb.size.Z) + 100
    c = [bb.center().X, bb.center().Y, bb.center().Z]
    c[axel] = lage + tecken * stor / 2
    kniv = Pos(*c) * Box(stor, stor, stor)
    return solid - kniv


def snittytor(kapad, axel, lage):
    ut = []
    for f in kapad.faces():
        try:
            if f.geom_type.name != "PLANE":
                continue
        except AttributeError:
            continue
        n = np.array(tuple(f.normal_at()))
        c = np.array(tuple(f.center()))
        if abs(abs(n[axel]) - 1) < 1e-4 and abs(c[axel] - lage) < 1e-3:
            ut.append(f)
    return ut


def polygoner(kanter):
    """2D-kanter från en plan yta sedd rakt framifrån → shapely-ytor (med hål)."""
    from shapely.geometry import LineString
    from shapely.ops import polygonize, unary_union
    linjer = [LineString(p) for p in kanter if len(p) >= 2]
    if not linjer:
        return None
    ytor = list(polygonize(unary_union(linjer)))
    if not ytor:
        return None
    # jämn-udda: ytor inuti andra ytor är hål
    ytor.sort(key=lambda p: -p.area)
    res = None
    for p in ytor:
        res = p if res is None else res.symmetric_difference(p)
    return res


def snedstreck(yta, vinkel_grader, avst):
    from shapely.geometry import LineString, MultiLineString
    from shapely import affinity
    if yta is None or yta.is_empty:
        return []
    minx, miny, maxx, maxy = yta.bounds
    cx, cy = (minx + maxx) / 2, (miny + maxy) / 2
    R = math.hypot(maxx - minx, maxy - miny) / 2 + avst
    linjer = [LineString([(cx - R, cy + t), (cx + R, cy + t)]) for t in np.arange(-R, R + avst, avst)]
    grid = affinity.rotate(MultiLineString(linjer), vinkel_grader, origin=(cx, cy))
    snitt = grid.intersection(yta)
    ut = []
    for g in getattr(snitt, "geoms", [snitt]):
        if g.geom_type == "LineString" and not g.is_empty:
            ut.append(np.array(g.coords))
    return ut


# ---------------------------------------------------------------- figurer

class Figur:
    """Linjer i modellens mm (2D), per del; skalas till papperet vid layout."""

    def __init__(self, namn):
        self.namn = namn
        self.linjer = []        # (polylinje, bredd)
        self.ankare = {}        # del-id → kandidatpunkter (2D, modell-mm)
        self.cirklar = []       # (cx, cy, r, etikett) i modell-mm
        self.streck = []        # snedstreck i modell-mm (avståndet räknas om vid layout)
        self.snittytor = []     # (yta, vinkel)

    def bbox(self):
        pts = np.vstack([p for p, _ in self.linjer]) if self.linjer else np.zeros((1, 2))
        lo, hi = pts.min(0), pts.max(0)
        for cx, cy, r, _ in self.cirklar:           # detaljcirkeln + dess etikett ska också rymmas
            lo = np.minimum(lo, [cx - r, cy - r])
            hi = np.maximum(hi, [cx + r * 1.15, cy + r * 1.15])
        return lo, hi


def _pa_synlig(pkt, alla, tol):
    for p in alla:
        if len(p) < 2:
            continue
        a, b = p[:-1], p[1:]
        ab = b - a
        L2 = (ab * ab).sum(1)
        t = np.clip(((pkt - a) * ab).sum(1) / np.where(L2 > 0, L2, 1), 0, 1)
        d = np.linalg.norm(a + ab * t[:, None] - pkt, axis=1)
        if d.min() < tol:
            return True
    return False


def _ankarpunkter(egna, alla, tol):
    """Punkter mitt på delens egna kanter som också syns i helheten, längst kant först."""
    kand = []
    for p in egna:
        seg = np.linalg.norm(np.diff(p, axis=0), axis=1)
        L = seg.sum()
        if L < 1e-3:
            continue
        mitt = L / 2
        i = int(np.searchsorted(np.cumsum(seg), mitt))
        i = min(i, len(seg) - 1)
        q = p[i] + (p[i + 1] - p[i]) * 0.5
        kand.append((L, q))
    kand.sort(key=lambda t: -t[0])
    ut = [q for _, q in kand if _pa_synlig(q, alla, tol)]
    return ut or [q for _, q in kand]


def vyfigur(namn, delar, riktning):
    from build123d import Compound
    allt = Compound([s for _, _, s in delar])
    bb = allt.bounding_box()
    c = (bb.center().X, bb.center().Y, bb.center().Z)
    upp = _upp_for(riktning)
    fig = Figur(namn)
    steg(f"{namn}: synliga kanter för {len(delar)} delar")
    alla = projicera(allt, riktning, upp, c)
    fig.linjer = [(p, LINJE) for p in alla]
    tol = 0.002 * max(bb.size.X, bb.size.Y, bb.size.Z)
    for i, (pid, _, s) in enumerate(delar, 1):
        steg(f"{namn}: hänvisningslinjer {i}/{len(delar)}")
        try:
            fig.ankare[pid] = _ankarpunkter(projicera(s, riktning, upp, c), alla, tol)
        except Exception as e:
            print(f"varning: {pid}: ingen hänvisningslinje i {namn} ({e})", flush=True)
    return fig


def snittfigur(namn, delar, snitt):
    from build123d import Compound
    axel, lage = int(snitt["axel"]), float(snitt["lage"])
    tecken = 1.0 if float(snitt.get("tecken", 1)) >= 0 else -1.0
    riktning = np.zeros(3)
    riktning[axel] = -tecken           # kameran står på den bortkapade sidan och tittar in i materialet
    kapade = []
    steg(f"{namn}: skär {len(delar)} delar")
    for pid, namn_d, s in delar:
        try:
            k = kapa(s, axel, lage, tecken)
        except Exception:
            continue
        if k is None or not k.solids():
            continue
        kapade.append((pid, namn_d, k))
    if not kapade:
        return None
    allt = Compound([s for _, _, s in kapade])
    bb = allt.bounding_box()
    c = [bb.center().X, bb.center().Y, bb.center().Z]
    upp = _upp_for(riktning)
    fig = Figur(namn)
    alla = projicera(allt, riktning, upp, c)
    fig.linjer = [(p, LINJE) for p in alla]
    tol = 0.002 * max(bb.size.X, bb.size.Y, bb.size.Z)
    vinklar = [45, -45, 30, -60, 60, -30]
    for i, (pid, _, k) in enumerate(kapade):
        ytor = snittytor(k, axel, lage)
        poly = None
        T = ram(riktning, upp, c)
        try:
            for f in ytor:
                p = yta_2d(f, T)
                if p is not None:
                    poly = p if poly is None else poly.union(p)
            if poly is not None and not poly.is_empty:
                fig.snittytor.append((pid, poly, vinklar[i % len(vinklar)]))
                rp = poly.representative_point()
                fig.ankare[pid] = [np.array([rp.x, rp.y])]
            else:
                fig.ankare[pid] = _ankarpunkter(projicera(k, riktning, upp, c), alla, tol)
        except Exception as e:
            print(f"varning: {pid}: snittytan gick inte att streckas i {namn} ({e})", flush=True)
    return fig


def detaljfigur(namn, kalla, cx, cy, r):
    from shapely.geometry import LineString, Point
    cirkel = Point(cx, cy).buffer(r, quad_segs=64)
    fig = Figur(namn)
    for p, w in kalla.linjer:
        g = LineString(p).intersection(cirkel)
        for d in getattr(g, "geoms", [g]):
            if d.geom_type == "LineString" and not d.is_empty:
                fig.linjer.append((np.array(d.coords), w))
    fig.linjer.append((np.array(cirkel.exterior.coords), TUNN))
    for pid, poly, v in kalla.snittytor:
        del_ = poly.intersection(cirkel)
        if not del_.is_empty and del_.area > 1e-6:
            fig.snittytor.append((pid, del_, v))
            rp = del_.representative_point()
            fig.ankare[pid] = [np.array([rp.x, rp.y])]
    for pid, pts in kalla.ankare.items():
        if pid not in fig.ankare:
            inne = [q for q in pts if Point(q).distance(Point(cx, cy)) < r * 0.9]
            if inne:
                fig.ankare[pid] = inne
    return fig


def auto_detalj(fig):
    """Liten region kring den minsta snittytan – där en förstoring gör mest nytta."""
    if not fig.snittytor:
        return None
    lo, hi = fig.bbox()
    storlek = float(max(hi - lo))
    _, poly, _ = min(fig.snittytor, key=lambda t: t[1].area)
    rp = poly.representative_point()
    minx, miny, maxx, maxy = poly.bounds
    r = max(0.6 * math.hypot(maxx - minx, maxy - miny), 0.08 * storlek)
    r = min(r, 0.25 * storlek)
    return rp.x, rp.y, r


# ---------------------------------------------------------------- layout & utskrift

def _etiketter(ankare, siffror, lo, hi, skala, x0, y0):
    """Sifferkolumner till vänster/höger om ritningen, sorterade i höjd så att linjerna inte korsar."""
    poster = []
    mitt = (lo[0] + hi[0]) / 2
    for pid, pts in ankare.items():
        if pid not in siffror or not pts:
            continue
        q = pts[0]
        poster.append((pid, q))
    vanster = sorted([p for p in poster if p[1][0] < mitt], key=lambda t: -t[1][1])
    hoger = sorted([p for p in poster if p[1][0] >= mitt], key=lambda t: -t[1][1])
    if not vanster and len(hoger) > 1:
        vanster, hoger = hoger[::2], hoger[1::2]
    ut = []
    rad = TEXT_MM * 2.0
    for sida, lista in (("v", vanster), ("h", hoger)):
        senaste = None
        for pid, q in lista:
            ax, ay = x0 + (q[0] - lo[0]) * skala, y0 + (q[1] - lo[1]) * skala
            ty = ay if senaste is None else min(ay, senaste - rad)
            senaste = ty
            tx = x0 - ETIKETT_LUFT if sida == "v" else x0 + (hi[0] - lo[0]) * skala + ETIKETT_LUFT
            ut.append((siffror[pid], sida, (ax, ay), (tx, ty)))
    return ut


def rita_sida(ax, fig, figtext, siffror, sidtext):
    from matplotlib.patches import PathPatch  # noqa: F401 (håller importen samlad)
    W, H = A4
    bx0, bx1 = MARG["v"], W - MARG["h"]
    by0, by1 = MARG["n"], H - MARG["o"]
    lo, hi = fig.bbox()
    span = np.maximum(hi - lo, 1e-6)
    figtext_h = TEXT_MM * 4
    sidor_bredd = 2 * (ETIKETT_LUFT + TEXT_MM * 3)
    skala = min((bx1 - bx0 - sidor_bredd) / span[0], (by1 - by0 - figtext_h - 2 * TEXT_MM) / span[1])
    w, h = span * skala
    x0 = bx0 + (bx1 - bx0 - w) / 2
    y0 = by0 + figtext_h + (by1 - by0 - figtext_h - h) / 2

    def T(p):
        return np.column_stack([x0 + (p[:, 0] - lo[0]) * skala, y0 + (p[:, 1] - lo[1]) * skala])

    pt = 72 / 25.4
    for pid, poly, vinkel in fig.snittytor:
        from shapely import affinity
        papper = affinity.affine_transform(poly, [skala, 0, 0, skala, x0 - lo[0] * skala, y0 - lo[1] * skala])
        for s in snedstreck(papper, vinkel, STRECK_AVST):
            ax.plot(s[:, 0], s[:, 1], color="black", lw=TUNN * pt, solid_capstyle="butt")
    for p, bredd in fig.linjer:
        q = T(p)
        ax.plot(q[:, 0], q[:, 1], color="black", lw=bredd * pt, solid_capstyle="round", solid_joinstyle="round")
    for cx, cy, r, etikett in fig.cirklar:
        c = T(np.array([[cx, cy]]))[0]
        t = np.linspace(0, 2 * math.pi, 129)
        ax.plot(c[0] + r * skala * np.cos(t), c[1] + r * skala * np.sin(t), color="black", lw=TUNN * pt,
                dashes=(6, 2, 1, 2))
        ax.text(c[0] + r * skala * 0.75 + 2, c[1] + r * skala * 0.75 + 2, etikett, fontsize=TEXT_MM / 0.7 * pt,
                ha="left", va="bottom", family="DejaVu Sans")
    fs = TEXT_MM / 0.72 * pt            # versalhöjd ≈ 0,72 × teckengrad för DejaVu Sans
    for siffra, sida, (ax_, ay), (tx, ty) in _etiketter(fig.ankare, siffror, lo, hi, skala, x0, y0):
        kant = tx + (1.0 if sida == "v" else -1.0)
        ax.plot([kant, ax_], [ty, ay], color="black", lw=TUNN * pt)
        ax.text(tx, ty, siffra, fontsize=fs, ha="right" if sida == "v" else "left", va="center",
                family="DejaVu Sans")
    ax.text(W / 2, by0 + TEXT_MM, figtext, fontsize=fs * 1.15, ha="center", va="bottom", family="DejaVu Sans")
    ax.text(W / 2, H - 12, sidtext, fontsize=fs, ha="center", va="center", family="DejaVu Sans")


def skriv_pdf(figurer, siffror, ut_pdf, png_mapp=None):
    import matplotlib
    matplotlib.use("Agg")
    matplotlib.rcParams["pdf.fonttype"] = 42
    import matplotlib.pyplot as plt
    from matplotlib.backends.backend_pdf import PdfPages
    W, H = A4
    N = len(figurer)
    with PdfPages(ut_pdf) as pdf:
        for i, (fig, figtext) in enumerate(figurer, 1):
            f = plt.figure(figsize=(W / 25.4, H / 25.4))
            ax = f.add_axes([0, 0, 1, 1])
            ax.set_xlim(0, W)
            ax.set_ylim(0, H)
            ax.set_aspect("equal")
            ax.axis("off")
            rita_sida(ax, fig, figtext, siffror, f"{i}/{N}")
            pdf.savefig(f)
            if png_mapp:
                f.savefig(Path(png_mapp) / f"sida-{i}.png", dpi=110)
            plt.close(f)


def _riktning_ur_kamera(m):
    """SceneKit-transform (kolumnvis 4×4): kameran tittar längs −kolumn 2."""
    m = np.asarray(m, float).reshape(4, 4)
    return -m[2, :3]


def benamning_ur_namn(namn):
    """Förslag på patentbenämning ur delens namn i appen: "7.1 Bussning borrplatta (×2)" → "bussning borrplatta"."""
    t = re.sub(r"^\s*\d+(\.\d+)*\s+", "", namn or "")
    t = re.sub(r"\s*\(×\s*\d+\)", "", t)
    t = re.sub(r"\s*(Ø|M)\s*\d+([.,]\d+)?\b", "", t)       # mått hör inte hemma i en benämning
    t = re.sub(r"\s+", " ", t).strip()
    if t and not (len(t) > 1 and t[:2].isupper()):
        t = t[0].lower() + t[1:]
    return t


def _siffervarde(v):
    m = re.match(r"\d+", str(v))
    return int(m.group()) if m else 0


def siffror_for(cad, pids, namn=None):
    """Läser cad/patent.json och fyller i det som saknas för delarna: siffra (nästa lediga jämna tal) och benämning
    (ur delnamnet). Befintliga värden skrivs aldrig över."""
    namn = namn or {}
    path = cad / "patent.json"
    data = json.loads(path.read_text()) if path.exists() else {}
    s = data.setdefault("siffror", {})
    b = data.setdefault("benamningar", {})
    anvanda = {_siffervarde(v) for v in s.values()}
    nasta = 10
    andrad = not path.exists()
    for pid in pids:
        if pid not in s:
            while nasta in anvanda:
                nasta += 2
            s[pid] = str(nasta)
            anvanda.add(nasta)
            andrad = True
        if pid not in b and pid in namn:
            b[pid] = benamning_ur_namn(namn[pid])
            andrad = True
    if andrad:
        path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
    return data


def forteckning(data, pids):
    """Förteckningen över hänvisningsbeteckningar (till beskrivningen): en rad per siffra, i nummerordning. Delar
    med samma siffra blir en rad."""
    rader = {}
    for pid in pids:
        sf = data["siffror"][pid]
        rader.setdefault(sf, data.get("benamningar", {}).get(pid, pid))
    return [(sf, rader[sf]) for sf in sorted(rader, key=lambda v: (_siffervarde(v), str(v)))]


def lista(cad, valda, ut):
    """--lista: ingen ritning – fyller i patent.json och skriver JSON som appens ruta visar."""
    par = delar_att_rita(cad, valda)
    namn = dict(par)
    data = siffror_for(cad, [p for p, _ in par], namn)
    rader = [{"id": p, "namn": namn[p], "siffra": data["siffror"][p], "benamning": data["benamningar"].get(p, "")}
             for p, _ in par]
    pdf = {"sokvag": str(ut), "finns": ut.exists(),
           "andrad": ut.stat().st_mtime if ut.exists() else None}
    print(json.dumps({"rader": rader, "pdf": pdf}, ensure_ascii=False))


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("projekt")
    ap.add_argument("--delar")
    ap.add_argument("--ut")
    ap.add_argument("--png-mapp")
    ap.add_argument("--lista", action="store_true", help="rita inget, skriv siffror/benämningar som JSON")
    a = ap.parse_args(argv)
    prj = Path(a.projekt).expanduser().resolve()
    cad = prj / "cad"
    valda = [s for s in a.delar.split(",") if s] if a.delar else None
    ut = Path(a.ut) if a.ut else cad / "patentfigurer.pdf"
    if a.lista:
        lista(cad, valda, ut)
        return
    delar = las_delar(cad, valda)
    if not delar:
        sys.exit("inga delar med .step att rita")
    data = siffror_for(cad, [p for p, _, _ in delar], {p: n for p, n, _ in delar})
    siffror = data["siffror"]

    vyer = []
    for namn in ("vyer.json",):
        f = cad / namn
        if f.exists():
            vyer = json.loads(f.read_text() or "[]")
    riktning = _riktning_ur_kamera(vyer[0]["kamera"]) if vyer and vyer[0].get("kamera") else (-1.0, -1.0, -0.8)
    steg(f"{len(delar)} delar inlästa")
    figurer = [vyfigur("Fig. 1", delar, riktning)]
    snitt = []
    f = cad / "snittvyer.json"
    if f.exists():
        snitt = json.loads(f.read_text() or "[]")
    for s in snitt:
        fig = snittfigur(f"Fig. {len(figurer) + 1} ({s.get('namn', 'snitt')})", delar, s)
        if fig is not None:
            figurer.append(fig)
    if len(figurer) > 1:
        forsta = figurer[1]
        d = data.get("detalj") or auto_detalj(forsta)
        if d and not data.get("detalj"):
            data["detalj"] = [round(float(x), 2) for x in d]     # sparas så att den kan flyttas för hand
            (cad / "patent.json").write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
        if d:
            nr = len(figurer) + 1
            forsta.cirklar.append((d[0], d[1], d[2], str(nr)))
            figurer.append(detaljfigur("detalj", forsta, *d[:3]))
    texter = [(fig, f"Fig. {i}") for i, fig in enumerate(figurer, 1)]
    ut.parent.mkdir(parents=True, exist_ok=True)
    if a.png_mapp:
        Path(a.png_mapp).mkdir(parents=True, exist_ok=True)
    steg(f"skriver PDF ({len(texter)} figurer)")
    skriv_pdf(texter, siffror, ut, a.png_mapp)
    pids = [p for p, _, _ in delar]
    txt = ut.with_name(ut.stem + "-hanvisningar.txt")
    txt.write_text("Hänvisningsbeteckningar\n\n" + "".join(f"{sf}\t{b}\n" for sf, b in forteckning(data, pids)))
    namn = {p: n for p, n, _ in delar}
    for pid in pids:
        print(f"{siffror[pid]}\t{namn[pid]} ({pid})")
    print(ut)


if __name__ == "__main__":
    main()
