"""Chattprotokollet mellan Claude och appen – gemensam logik för meddela.py (filprotokollet) och motorn (MCP).

claude.json (Claudes status, meddelanden och trådlägen) och frågorna i geometri.json ändras bara här, atomiskt och under
projektets skrivlås (cad/lagring.py). Se AGENT.md ("claude.json", "Chatt och trådar", "geometri.json").
"""
from pathlib import Path

import lagring

TRADSTATUS = ("arbetar", "fraga", "klar")
MARKERINGAR = {"matt": ("fran", "till"), "punkt": ("pos",), "omrade": ("min", "max")}
FRAGEGRUPP = "claude"   # grupp för frågor som läggs via motorn; prj.spara rör bara sin egen grupps frågor


def _svar(cad):
    d = lagring.las_json(Path(cad) / "svar.json", {"svar": []}) or {}
    return [s for s in d.get("svar", []) if isinstance(s, dict)] if isinstance(d, dict) else []


def meddela(cad, mottaget=False, status=None, status_text=None, trad=None, trad_status=None, titel=None,
            svar=None, svar_pa=None, klar=None):
    """Ändrar claude.json. mottaget: True = kvittera allt i svar.json, eller en tid = kvittera till och med den.
    status/status_text: den övergripande raden. trad + trad_status (+ titel): trådens läge. svar (+ svar_pa): nytt
    meddelande. klar: sätt status klar med texten. Returnerar {"status", "tid" (nya meddelandets tid), "mottaget"}."""
    cad = Path(cad)
    cad.mkdir(parents=True, exist_ok=True)
    if trad_status is not None and trad_status not in TRADSTATUS:
        raise ValueError(f"trådens status ska vara {'|'.join(TRADSTATUS)}, inte {trad_status!r}")
    if trad_status is not None and not trad:
        raise ValueError("trådens status kräver trad")
    ut = {}

    def andra(info):
        if not isinstance(info, dict):
            info = {}
        info.setdefault("meddelanden", [])
        tider = [s.get("tid") for s in _svar(cad)]
        alla_tider = tider + [m.get("tid") for m in info["meddelanden"] if isinstance(m, dict)] + [info.get("uppdaterad")]
        now = lagring.ny_tid(alla_tider)
        if mottaget:
            if mottaget is True:
                info["mottaget"] = max((t for t in tider if lagring.tid_datum(t)), key=lagring.tid_datum, default=None)
            else:
                ny, gammal = lagring.tid_datum(mottaget), lagring.tid_datum(info.get("mottaget"))
                if ny is None:
                    raise ValueError(f"mottaget {mottaget!r} är ingen tid")
                if gammal is None or ny > gammal:      # kvitteringen går aldrig bakåt
                    info["mottaget"] = mottaget
            info["status"], info["status_text"] = "arbetar", "Har tagit emot ditt meddelande och arbetar med det …"
        if trad and trad_status:
            t = info.setdefault("tradar", {}).setdefault(trad, {})
            t["status"] = trad_status
            if titel:
                t["titel"] = titel
        if status:
            info["status"], info["status_text"] = status, status_text or ""
        if svar:
            m = {"tid": now, "text": svar}
            if svar_pa:
                m["svar_pa"] = svar_pa
            info["meddelanden"].append(m)
            ut["tid"] = now
        if klar:
            info["status"], info["status_text"] = "klar", klar
        info["uppdaterad"] = now
        ut["status"], ut["mottaget"] = info.get("status"), info.get("mottaget")
        return info

    lagring.uppdatera_json(cad / "claude.json", andra, {"meddelanden": []})
    return ut


def trad_rot(cad, tid):
    """Trådens id för ett meddelande (användarens eller Claudes) med tiden `tid`; fråge-id:n är sina egna trådar."""
    cad = Path(cad)
    svar = {s.get("tid"): s for s in _svar(cad)}
    claude = lagring.las_json(cad / "claude.json", {}) or {}
    mina = {m.get("tid"): m for m in claude.get("meddelanden", []) if isinstance(m, dict)}
    sedda = set()
    while tid and tid not in sedda:
        sedda.add(tid)
        if tid in svar:
            s = svar[tid]
            if s.get("trad"):
                return s["trad"]
            f = s.get("fraga_id")
            return f if f and f not in ("meddelande", "plats", "ritning", "parameter", "historik") else tid
        if tid in mina:
            tid = mina[tid].get("svar_pa")
            continue
        return tid      # okänd tid: ett fråge-id eller en rot som inte finns i filerna
    return tid


def okvitterade(cad):
    """Användarposter i svar.json nyare än claude.json → mottaget."""
    cad = Path(cad)
    mott = lagring.tid_datum((lagring.las_json(cad / "claude.json", {}) or {}).get("mottaget"))
    ut = []
    for s in _svar(cad):
        d = lagring.tid_datum(s.get("tid"))
        if d and (mott is None or d > mott):
            ut.append(s)
    return ut


def _kontrollera_markering(markering):
    if not isinstance(markering, list) or not markering:
        raise ValueError("en fråga ska ha minst en markering som visar vad som ska mätas")
    for m in markering:
        if not isinstance(m, dict) or m.get("typ") not in MARKERINGAR:
            raise ValueError(f"markeringens typ ska vara {'|'.join(MARKERINGAR)}: {m!r}")
        for k in MARKERINGAR[m["typ"]]:
            v = m.get(k)
            if not (isinstance(v, list) and len(v) == 3 and all(isinstance(x, (int, float)) and not isinstance(x, bool) for x in v)):
                raise ValueError(f"markering {m['typ']}: {k} ska vara [x, y, z] i mm")


def lagg_fraga(cad, fraga):
    """Lägger till eller ersätter (samma id) en fråga i geometri.json → fragor och returnerar den."""
    if not isinstance(fraga, dict) or not isinstance(fraga.get("id"), str) or not fraga["id"].strip():
        raise ValueError("frågan ska ha ett id")
    if not isinstance(fraga.get("text"), str) or not fraga["text"].strip():
        raise ValueError("frågan ska ha en text")
    _kontrollera_markering(fraga.get("markering"))
    ut = {}

    def andra(geo):
        if not isinstance(geo, dict) or not isinstance(geo.get("fragor", []), list):
            raise lagring.Trasig("geometri.json har fel form")
        lista = geo.setdefault("fragor", [])
        gammal = next((f for f in lista if isinstance(f, dict) and f.get("id") == fraga["id"]), None)
        ny = dict(fraga)
        ny.setdefault("besvarad", False)
        ny.setdefault("grupp", (gammal or {}).get("grupp") or FRAGEGRUPP)
        lista[:] = [f for f in lista if f is not gammal] + [ny]
        geo.setdefault("parametrar", [])
        ut["fraga"] = ny
        return geo

    lagring.uppdatera_json(Path(cad) / "geometri.json", andra, {"parametrar": [], "fragor": []})
    return ut["fraga"]


def fraga_besvarad(cad, fraga_id, besvarad=True):
    ut = {}

    def andra(geo):
        if not isinstance(geo, dict):
            raise lagring.Trasig("geometri.json har fel form")
        for f in geo.get("fragor", []):
            if isinstance(f, dict) and f.get("id") == fraga_id:
                f["besvarad"] = bool(besvarad)
                ut["fraga"] = f
        return geo

    lagring.uppdatera_json(Path(cad) / "geometri.json", andra, {"parametrar": [], "fragor": []})
    if "fraga" not in ut:
        raise KeyError(f"ingen fråga med id {fraga_id!r}")
    return ut["fraga"]
