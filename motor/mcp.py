"""MCP-server (stdio) för Claude mot Skanna-motorn – en tunn adapter ovanpå motorns HTTP-API (PLAN-motor.md, steg 3).

Starta via `mcp.sh` i Skanna-hemmet (se AGENT.md, "MCP"). Ren stdlib; JSON-RPC 2.0, ett meddelande per rad på stdin/stdout.
All logik ligger i motorn (motor/server.py → cad/chatt.py, cad/lagring.py, bygg_projekt.sh); här översätts bara
verktygsanrop till HTTP-anrop. Varje verktyg tar `projekt` (projektmappens sökväg), så en server räcker för alla projekt.

Motorn: SKANNA_MOTOR_URL (+ SKANNA_MOTOR_NYCKEL) = använd en redan startad motor; annars startas en egen i samma
process på 127.0.0.1 med slumpad port och nyckel. Lås och byggkö går via projektmappens låsfiler, så den här motorn och
appens motor (och meddela.py/bevaka.sh) kan arbeta på samma projekt samtidigt.
"""
import json
import os
import secrets
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

PROTOKOLL = ("2025-06-18", "2025-03-26", "2024-11-05")
LOGG_SLUT = 6000        # tecken av byggloggen som skickas tillbaka


class MotorFel(Exception):
    pass


class Motor:
    def __init__(self, url=None, nyckel=None):
        if url:
            self.bas, self.nyckel = url.rstrip("/"), nyckel or ""
            self.srv = None
        else:
            sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
            from motor.server import starta
            self.nyckel = secrets.token_hex(16)
            self.srv = starta(0, self.nyckel)
            threading.Thread(target=self.srv.serve_forever, daemon=True).start()
            self.bas = f"http://127.0.0.1:{self.srv.server_address[1]}"

    def anrop(self, metod, sokvag, kropp=None, timeout=60, **q):
        url = self.bas + sokvag
        if q:
            url += "?" + urllib.parse.urlencode({k: v for k, v in q.items() if v is not None})
        data = json.dumps(kropp).encode("utf-8") if kropp is not None else None
        req = urllib.request.Request(url, data=data, method=metod,
                                     headers={"X-Skanna-Nyckel": self.nyckel, "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                return json.loads(r.read() or b"{}")
        except urllib.error.HTTPError as e:
            try:
                text = json.loads(e.read()).get("fel")
            except ValueError:
                text = None
            raise MotorFel(text or f"motorn svarade {e.code}")
        except (urllib.error.URLError, OSError) as e:
            raise MotorFel(f"når inte motorn på {self.bas}: {e}")


def _projekt(a):
    p = a.get("projekt")
    if not isinstance(p, str) or not p.strip():
        raise MotorFel("projekt saknas (projektmappens sökväg)")
    p = Path(p).expanduser()
    if not p.is_absolute():
        raise MotorFel(f"projekt ska vara en absolut sökväg: {p}")
    return str(p)


# ---- verktygen ----------------------------------------------------------------------------------------------------
def _med_trad(m, pid, poster):
    for s in poster:
        if isinstance(s, dict) and s.get("tid"):
            s["trad_id"] = m.anrop("GET", "/v1/trad", projekt=pid, tid=s["tid"])["trad"]
    return poster


def _meddelanden(m, pid, poster, kvittera):
    _med_trad(m, pid, poster)
    ut = {"meddelanden": poster}
    if poster and kvittera:
        # svar.json fylls på i tidsordning (motorn delar ut stigande unika tider); kvitteringen går aldrig bakåt
        ut["kvitterat_till"] = m.anrop("POST", "/v1/claude", {"projekt": pid, "mottaget": poster[-1]["tid"]})["mottaget"]
    return ut


def las_meddelanden(m, a):
    pid = _projekt(a)
    poster = m.anrop("GET", "/v1/vanta", projekt=pid, sek=0)["svar"]
    return _meddelanden(m, pid, poster, a.get("kvittera", True))


def vanta_pa_meddelanden(m, a):
    pid = _projekt(a)
    sek = min(max(float(a.get("sek") or 240), 1), 3400)
    slut = time.monotonic() + sek
    while True:
        kvar = slut - time.monotonic()
        bit = max(0, min(300, kvar))
        poster = m.anrop("GET", "/v1/vanta", timeout=bit + 30, projekt=pid, sek=round(bit, 1))["svar"]
        if poster or time.monotonic() >= slut:
            ut = _meddelanden(m, pid, poster, a.get("kvittera", True))
            if not poster:
                ut["timeout"] = True
            return ut


def svara(m, a):
    pid = _projekt(a)
    text = a.get("text")
    if not isinstance(text, str) or not text.strip():
        raise MotorFel("text saknas")
    kropp = {"projekt": pid, "svar": text, "svar_pa": a.get("svar_pa")}
    trad = None
    if a.get("svar_pa"):
        trad = m.anrop("GET", "/v1/trad", projekt=pid, tid=a["svar_pa"])["trad"]
    if a.get("trad_status"):
        if not trad:
            raise MotorFel("trad_status kräver svar_pa (ett meddelande i tråden)")
        kropp.update(trad=trad, trad_status=a["trad_status"], titel=a.get("titel"))
    r = m.anrop("POST", "/v1/claude", kropp)
    return {"tid": r.get("tid"), "trad_id": trad}


def satt_trad(m, a):
    pid = _projekt(a)
    if not a.get("trad"):
        raise MotorFel("trad saknas (rotens tid, ett meddelande i tråden eller ett fråge-id)")
    trad = m.anrop("GET", "/v1/trad", projekt=pid, tid=a["trad"])["trad"]
    m.anrop("POST", "/v1/claude", {"projekt": pid, "trad": trad, "trad_status": a.get("status"), "titel": a.get("titel")})
    return {"trad_id": trad, "status": a.get("status")}


def satt_status(m, a):
    pid = _projekt(a)
    st, text = a.get("status"), a.get("text") or ""
    if st == "klar":
        return m.anrop("POST", "/v1/claude", {"projekt": pid, "klar": text or "Klart."})
    if st != "arbetar":
        raise MotorFel("status ska vara arbetar eller klar (frågor ställs i en tråd, inte i den övergripande raden)")
    return m.anrop("POST", "/v1/claude", {"projekt": pid, "status": st, "status_text": text})


def lagg_fraga(m, a):
    pid = _projekt(a)
    fraga = {k: a[k] for k in ("id", "text", "markering") if k in a}
    r = m.anrop("POST", "/v1/fraga", {"projekt": pid, "fraga": fraga})
    m.anrop("POST", "/v1/claude", {"projekt": pid, "trad": fraga.get("id"), "trad_status": "fraga", "titel": a.get("titel")})
    return r


def fraga_besvarad(m, a):
    pid = _projekt(a)
    return m.anrop("POST", "/v1/fraga/besvarad", {"projekt": pid, "id": a.get("id"), "besvarad": a.get("besvarad", True)})


def las_projekt(m, a):
    pid = _projekt(a)
    d = m.anrop("GET", "/v1/projekt", projekt=pid)
    svar = d.pop("svar", [])
    claude = d.get("claude") or {}
    if isinstance(claude, dict):
        claude = {k: v for k, v in claude.items() if k != "meddelanden"}
        claude["antal_meddelanden"] = len((d.get("claude") or {}).get("meddelanden", []))
    d["claude"] = claude
    d["antal_svar"] = len(svar)
    d["okvitterade"] = len(m.anrop("GET", "/v1/vanta", projekt=pid, sek=0)["svar"])
    return d


def _bygg_ut(s):
    logg = s.get("logg") or ""
    return {"kor": s.get("kor"), "begaran": s.get("begaran"), "klar_till": s.get("klar_till"), "kod": s.get("kod"),
            "logg": logg[-LOGG_SLUT:], "logg_avkortad": len(logg) > LOGG_SLUT}


def bygg(m, a):
    pid = _projekt(a)
    n = m.anrop("POST", "/v1/bygg", {"projekt": pid})["begaran"]
    if a.get("vanta", True) is False:
        return {"begaran": n}
    slut = time.monotonic() + min(float(a.get("sek") or 1800), 3600)
    while True:
        s = m.anrop("GET", "/v1/bygg", projekt=pid)
        if s.get("klar_till", 0) >= n:
            ut = _bygg_ut(s)
            ut["ok"] = s.get("kod") == 0
            return ut
        if time.monotonic() > slut:
            return dict(_bygg_ut(s), timeout=True)
        time.sleep(1)


def byggstatus(m, a):
    return _bygg_ut(m.anrop("GET", "/v1/bygg", projekt=_projekt(a)))


PROJEKT = {"type": "string", "description": "Projektmappens absoluta sökväg (mappen med cad/ och projekt.json)."}
KVITTERA = {"type": "boolean", "default": True,
            "description": "Kvittera de lästa meddelandena (claude.json → mottaget), som meddela.py --mottaget."}
PUNKT = {"type": "array", "items": {"type": "number"}, "minItems": 3, "maxItems": 3}

VERKTYG = [
    ("las_meddelanden", las_meddelanden,
     "Läser användarens okvitterade meddelanden i projektet (cad/svar.json nyare än mottaget) och kvitterar dem. "
     "Varje post har trad_id = trådens id att svara i.",
     {"projekt": PROJEKT, "kvittera": KVITTERA}, ["projekt"]),
    ("vanta_pa_meddelanden", vanta_pa_meddelanden,
     "Väntar (long-poll) tills användaren skriver något i projektet, högst sek sekunder, och returnerar då "
     "meddelandena som las_meddelanden. Returnerar direkt om det redan finns okvitterade. timeout: true = inget kom; "
     "anropa igen för att fortsätta lyssna.",
     {"projekt": PROJEKT, "sek": {"type": "number", "default": 240, "maximum": 3400}, "kvittera": KVITTERA}, ["projekt"]),
    ("svara", svara,
     "Skriver ett meddelande till användaren i appens chatt. svar_pa = tid för ett meddelande i tråden (användarens "
     "eller ditt eget) så hamnar svaret i rätt tråd; utan svar_pa blir det fristående. trad_status sätter trådens läge "
     "samtidigt: arbetar, fraga (du väntar på svar) eller klar.",
     {"projekt": PROJEKT, "text": {"type": "string"}, "svar_pa": {"type": "string"},
      "trad_status": {"type": "string", "enum": ["arbetar", "fraga", "klar"]}, "titel": {"type": "string"}},
     ["projekt", "text"]),
    ("satt_trad", satt_trad,
     "Sätter en tråds läge (arbetar | fraga | klar) och valfritt titel. trad = rotens tid, tid för valfritt meddelande "
     "i tråden, eller ett fråge-id.",
     {"projekt": PROJEKT, "trad": {"type": "string"}, "status": {"type": "string", "enum": ["arbetar", "fraga", "klar"]},
      "titel": {"type": "string"}}, ["projekt", "trad", "status"]),
    ("satt_status", satt_status,
     "Sätter den övergripande statusraden: arbetar (med text om vad du gör) eller klar (när alla trådar är hanterade).",
     {"projekt": PROJEKT, "status": {"type": "string", "enum": ["arbetar", "klar"]}, "text": {"type": "string"}},
     ["projekt", "status"]),
    ("lagg_fraga", lagg_fraga,
     "Lägger (eller ersätter, samma id) en fråga i geometri.json med markering i 3D-vyn som visar exakt vad som ska "
     "mätas; frågan blir en egen tråd i läget fraga. Koordinater i mm i modellens ram. Markeringstyper: "
     "matt {fran, till, text}, punkt {pos, text}, omrade {min, max, text}.",
     {"projekt": PROJEKT, "id": {"type": "string", "description": "kort id, t.ex. faste-hal"},
      "text": {"type": "string"}, "titel": {"type": "string"},
      "markering": {"type": "array", "minItems": 1, "items": {"type": "object", "properties": {
          "typ": {"type": "string", "enum": ["matt", "punkt", "omrade"]}, "text": {"type": "string"},
          "fran": PUNKT, "till": PUNKT, "pos": PUNKT, "min": PUNKT, "max": PUNKT}, "required": ["typ"]}}},
     ["projekt", "id", "text", "markering"]),
    ("fraga_besvarad", fraga_besvarad,
     "Markerar en fråga i geometri.json som besvarad (eller obesvarad igen med besvarad: false).",
     {"projekt": PROJEKT, "id": {"type": "string"}, "besvarad": {"type": "boolean", "default": True}}, ["projekt", "id"]),
    ("las_projekt", las_projekt,
     "Läser projektets läge: projekt.json, geometri.json (status, beskrivning, parametrar/mått, frågor), delar.json, "
     "användarens egna mått (parametrar-anvandare.json), Claudes status och trådlägen och antal okvitterade meddelanden.",
     {"projekt": PROJEKT}, ["projekt"]),
    ("bygg", bygg,
     "Bygger projektet (bygg_projekt.sh i motorns kö; väntar på ett pågående bygge av appen) och returnerar kod och "
     "slutet av loggen. vanta: false = köa och returnera direkt.",
     {"projekt": PROJEKT, "vanta": {"type": "boolean", "default": True}, "sek": {"type": "number", "default": 1800}},
     ["projekt"]),
    ("byggstatus", byggstatus, "Visar om ett bygge pågår och resultatet av det senaste (kod, logg).",
     {"projekt": PROJEKT}, ["projekt"]),
]
FUNK = {v[0]: v[1] for v in VERKTYG}


def verktygslista():
    return [{"name": n, "description": d, "inputSchema": {"type": "object", "properties": p, "required": r}}
            for n, _f, d, p, r in VERKTYG]


# ---- JSON-RPC över stdio ------------------------------------------------------------------------------------------
class Server:
    def __init__(self, motor, ut=None):
        self.motor = motor
        self.ut = ut or sys.stdout
        self.skrivlas = threading.Lock()

    def skicka(self, obj):
        rad = json.dumps(obj, ensure_ascii=False)
        with self.skrivlas:
            self.ut.write(rad + "\n")
            self.ut.flush()

    def kor_verktyg(self, id_, namn, a):
        try:
            if namn not in FUNK:
                raise MotorFel(f"okänt verktyg {namn}")
            res = FUNK[namn](self.motor, a if isinstance(a, dict) else {})
            self.skicka({"jsonrpc": "2.0", "id": id_, "result": {
                "content": [{"type": "text", "text": json.dumps(res, ensure_ascii=False, indent=1)}], "isError": False}})
        except Exception as e:  # noqa: BLE001 – felet ska tillbaka till Claude, inte döda servern
            text = str(e) if isinstance(e, MotorFel) else f"{type(e).__name__}: {e}"
            self.skicka({"jsonrpc": "2.0", "id": id_, "result": {"content": [{"type": "text", "text": text}], "isError": True}})

    def hantera(self, msg):
        if not isinstance(msg, dict):
            return
        metod, id_ = msg.get("method"), msg.get("id")
        if metod is None or id_ is None:
            return      # svar eller notifiering (notifications/initialized, cancelled …)
        p = msg.get("params") or {}
        if metod == "initialize":
            v = p.get("protocolVersion")
            self.skicka({"jsonrpc": "2.0", "id": id_, "result": {
                "protocolVersion": v if v in PROTOKOLL else PROTOKOLL[0],
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "skanna", "version": "1"},
                "instructions": "Skanna-motorn: chatt (läs/vänta/svara/frågor med måttmarkering) och byggen per projekt. "
                                "Ange projektmappens absoluta sökväg i varje anrop. Protokollet beskrivs i AGENT.md."}})
        elif metod == "ping":
            self.skicka({"jsonrpc": "2.0", "id": id_, "result": {}})
        elif metod == "tools/list":
            self.skicka({"jsonrpc": "2.0", "id": id_, "result": {"tools": verktygslista()}})
        elif metod == "tools/call":
            threading.Thread(target=self.kor_verktyg, args=(id_, p.get("name"), p.get("arguments") or {}), daemon=True).start()
        else:
            self.skicka({"jsonrpc": "2.0", "id": id_, "error": {"code": -32601, "message": f"okänd metod {metod}"}})

    def kor(self, in_=None):
        for rad in in_ or sys.stdin:
            rad = rad.strip()
            if not rad:
                continue
            try:
                msg = json.loads(rad)
            except ValueError:
                self.skicka({"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "ogiltig JSON"}})
                continue
            for m in msg if isinstance(msg, list) else [msg]:
                self.hantera(m)


def main():
    motor = Motor(os.environ.get("SKANNA_MOTOR_URL"), os.environ.get("SKANNA_MOTOR_NYCKEL"))
    print(f"skanna-mcp: motor {motor.bas}", file=sys.stderr, flush=True)
    Server(motor).kor()
    return 0


if __name__ == "__main__":
    sys.exit(main())
