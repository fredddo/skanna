"""Claude → Skanna.app: status och svar som visas i appen (skriver <projekt>/cad/claude.json).

  meddela.py <projekt> --mottaget                      # kvittera allt i svar.json som mottaget + status "arbetar"
  meddela.py <projekt> --status arbetar "Mäter läppen …"
  meddela.py <projekt> --svar "Läppen är inlagd …" --svar-pa TID   # TID = rot-tid eller ett meddelande i tråden
  meddela.py <projekt> --svar "Hej!"                   # utan --svar-pa: fristående meddelande (ingen tråd)
  meddela.py <projekt> --klar ["Klart – modellen är uppdaterad"]
  meddela.py <projekt> --trad TID --status arbetar|fraga|klar [--titel "Hål i locket"]   # trådens läge

Logiken ligger i chatt.py (samma som motorn/MCP använder). Filen skrivs atomiskt under projektets lås (flera trådar/agenter samtidigt går bra). Varje meddelande får en unik tid
med millisekunder; skriv ut den (står sist på raden) om du vill svara på ditt eget meddelande senare.
"""
import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import chatt  # noqa: E402

ap = argparse.ArgumentParser()
ap.add_argument("scan")
ap.add_argument("--mottaget", action="store_true")
ap.add_argument("--status", nargs="+", metavar="STATUS [TEXT]")
ap.add_argument("--trad", metavar="TID")
ap.add_argument("--titel")
ap.add_argument("--svar")
ap.add_argument("--svar-pa")
ap.add_argument("--klar", nargs="?", const="Klart.")
a = ap.parse_args()

if a.trad and (not a.status or a.status[0] not in ("arbetar", "fraga", "klar")):
    ap.error("--trad kräver --status arbetar|fraga|klar")
if not a.trad and a.status and len(a.status) != 2:
    ap.error("--status tar STATUS och TEXT")

cad = Path(a.scan).expanduser() / "cad"
if a.trad:
    ut = chatt.meddela(cad, mottaget=a.mottaget, trad=a.trad, trad_status=a.status[0], titel=a.titel,
                       svar=a.svar, svar_pa=a.svar_pa, klar=a.klar)
else:
    st = a.status or [None, None]
    ut = chatt.meddela(cad, mottaget=a.mottaget, status=st[0], status_text=st[1], svar=a.svar, svar_pa=a.svar_pa,
                       klar=a.klar)
print(cad / "claude.json", ut.get("status"), ut.get("tid", ""))
