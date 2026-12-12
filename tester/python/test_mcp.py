"""mcp.sh / motor/mcp.py: MCP-servern som låter Claude prata med användaren och bygga via motorn (PLAN-motor.md steg 3).

Servern körs som en riktig stdio-process (som Claude Code startar den) med egen motor. Filprotokollet
(meddela.py, bevaka.py) ska fortsätta fungera på samma projekt.
"""
import json
import queue
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

from hjalp import HEM, kopia, stada

import lagring

TID0 = "2026-11-24T10:00:00.000+01:00"


class Mcp:
    def __init__(self):
        self.p = subprocess.Popen([str(HEM / "mcp.sh")], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True, bufsize=1)
        self.svar = {}
        self.ko = queue.Queue()
        self.nasta = 0
        threading.Thread(target=self._las, daemon=True).start()

    def _las(self):
        for rad in self.p.stdout:
            self.ko.put(json.loads(rad))

    def anrop(self, metod, params=None, timeout=60):
        self.nasta += 1
        n = self.nasta
        self.p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": n, "method": metod, "params": params or {}}) + "\n")
        self.p.stdin.flush()
        slut = time.monotonic() + timeout
        while n not in self.svar:
            self.svar.setdefault((m := self.ko.get(timeout=max(0.1, slut - time.monotonic())))["id"], m)
        return self.svar.pop(n)

    def verktyg(self, namn, timeout=60, **a):
        r = self.anrop("tools/call", {"name": namn, "arguments": a}, timeout)["result"]
        text = r["content"][0]["text"]
        return (text, True) if r["isError"] else (json.loads(text), False)

    def stang(self):
        self.p.stdin.close()
        self.p.wait(timeout=10)
        self.p.stdout.close()
        self.p.stderr.close()


class McpServer(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.mcp = Mcp()
        cls.init = cls.mcp.anrop("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                                "clientInfo": {"name": "test", "version": "0"}})
        cls.mcp.p.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}) + "\n")

    @classmethod
    def tearDownClass(cls):
        cls.mcp.stang()

    def setUp(self):
        self.t = Path(tempfile.mkdtemp(prefix="skanna-mcp-"))
        self.proj = self.t / "Grind"
        self.cad = self.proj / "cad"
        self.cad.mkdir(parents=True)
        (self.cad / "svar.json").write_text(json.dumps({"svar": [
            {"fraga_id": "meddelande", "fraga": "", "svar": "Gör regeln 5 mm längre", "tid": TID0}]}))
        self.pid = str(self.proj)

    def tearDown(self):
        stada(self.t)

    def claude(self):
        return json.loads((self.cad / "claude.json").read_text())

    def anvandare_skriver(self, text, **falt):
        def andra(d):
            lista = d.setdefault("svar", [])
            lista.append(dict(falt, fraga_id=falt.get("fraga_id", "meddelande"), fraga="", svar=text,
                              tid=lagring.ny_tid([s["tid"] for s in lista])))
        return lagring.uppdatera_json(self.cad / "svar.json", andra, {"svar": []})["svar"][-1]

    def test_handskakning_och_verktygslista(self):
        r = self.init["result"]
        self.assertEqual(r["protocolVersion"], "2025-06-18")
        self.assertIn("tools", r["capabilities"])
        namn = {t["name"] for t in self.mcp.anrop("tools/list")["result"]["tools"]}
        self.assertEqual(namn, {"las_meddelanden", "vanta_pa_meddelanden", "svara", "satt_trad", "satt_status",
                                "lagg_fraga", "fraga_besvarad", "las_projekt", "bygg", "byggstatus"})
        self.assertEqual(self.mcp.anrop("ping")["result"], {})
        self.assertEqual(self.mcp.anrop("finns/inte")["error"]["code"], -32601)

    def test_las_kvitterar_och_svarar_i_traden(self):
        r, fel = self.mcp.verktyg("las_meddelanden", projekt=self.pid)
        self.assertFalse(fel, r)
        self.assertEqual([m["svar"] for m in r["meddelanden"]], ["Gör regeln 5 mm längre"])
        self.assertEqual(r["meddelanden"][0]["trad_id"], TID0)
        self.assertEqual(self.claude()["mottaget"], TID0)
        self.assertEqual(self.mcp.verktyg("las_meddelanden", projekt=self.pid)[0]["meddelanden"], [])

        r, fel = self.mcp.verktyg("svara", projekt=self.pid, text="Regeln är 5 mm längre nu.", svar_pa=TID0,
                                  trad_status="klar", titel="Längre regel")
        self.assertFalse(fel, r)
        c = self.claude()
        self.assertEqual(c["meddelanden"][-1], {"tid": r["tid"], "text": "Regeln är 5 mm längre nu.", "svar_pa": TID0})
        self.assertEqual(c["tradar"][TID0], {"status": "klar", "titel": "Längre regel"})

        # svar på Claudes eget meddelande hamnar i samma tråd; användarens svar i tråden likaså
        r2, _ = self.mcp.verktyg("svara", projekt=self.pid, text="Säg till om den ska bli ännu längre.",
                                 svar_pa=r["tid"], trad_status="fraga")
        self.assertEqual(r2["trad_id"], TID0)
        self.assertEqual(self.claude()["tradar"][TID0]["status"], "fraga")
        ny = self.anvandare_skriver("Bra så", trad=TID0)
        m = self.mcp.verktyg("las_meddelanden", projekt=self.pid)[0]["meddelanden"]
        self.assertEqual([(x["tid"], x["trad_id"]) for x in m], [(ny["tid"], TID0)])

    def test_vanta_vaknar_pa_nytt_meddelande_och_timeout(self):
        self.mcp.verktyg("las_meddelanden", projekt=self.pid)
        r, _ = self.mcp.verktyg("vanta_pa_meddelanden", projekt=self.pid, sek=1)
        self.assertEqual((r["meddelanden"], r.get("timeout")), ([], True))

        ut = {}
        tr = threading.Thread(target=lambda: ut.update(r=self.mcp.verktyg("vanta_pa_meddelanden", projekt=self.pid, sek=30)))
        start = time.monotonic()
        tr.start()
        time.sleep(1.5)
        self.assertTrue(tr.is_alive(), "väntan ska blockera tills något kommer")
        self.anvandare_skriver("Och ett hål för hänglåset")
        tr.join(20)
        self.assertLess(time.monotonic() - start, 15)
        r, fel = ut["r"]
        self.assertFalse(fel, r)
        self.assertEqual([m["svar"] for m in r["meddelanden"]], ["Och ett hål för hänglåset"])
        self.assertEqual(self.claude()["mottaget"], r["meddelanden"][0]["tid"])

    def test_fraga_med_mattmarkering(self):
        _, fel = self.mcp.verktyg("lagg_fraga", projekt=self.pid, id="las-hal", text="Hur tjock är bygeln?",
                                  markering=[])
        self.assertTrue(fel)
        text, fel = self.mcp.verktyg("lagg_fraga", projekt=self.pid, id="las-hal", text="Hur tjock är bygeln?",
                                     markering=[{"typ": "matt", "fran": [0, 0], "till": [1, 2, 3]}])
        self.assertTrue(fel)
        self.assertIn("fran", text)
        (self.cad / "geometri.json").write_text(json.dumps({"status": "utkast", "parametrar": [{"namn": "Lås: b", "varde": 3}],
                                                            "fragor": [{"id": "skript", "text": "…", "grupp": "Lås"}]}))
        mark = [{"typ": "matt", "fran": [0, 0, 0], "till": [0, 0, 7.5], "text": "7,5 mm?"},
                {"typ": "punkt", "pos": [1, 2, 3], "text": "här"}]
        r, fel = self.mcp.verktyg("lagg_fraga", projekt=self.pid, id="las-hal", text="Hur tjock är bygeln?",
                                  markering=mark, titel="Hänglåset")
        self.assertFalse(fel, r)
        geo = json.loads((self.cad / "geometri.json").read_text())
        self.assertEqual([f["id"] for f in geo["fragor"]], ["skript", "las-hal"])
        f = geo["fragor"][1]
        self.assertEqual((f["markering"], f["besvarad"], f["grupp"]), (mark, False, "claude"))
        self.assertEqual(geo["parametrar"], [{"namn": "Lås: b", "varde": 3}])
        self.assertEqual(self.claude()["tradar"]["las-hal"], {"status": "fraga", "titel": "Hänglåset"})

        svar = self.anvandare_skriver("6 mm", fraga_id="las-hal")
        m = self.mcp.verktyg("las_meddelanden", projekt=self.pid)[0]["meddelanden"]
        self.assertEqual(m[-1]["tid"], svar["tid"])
        self.assertEqual(m[-1]["trad_id"], "las-hal")
        r, fel = self.mcp.verktyg("fraga_besvarad", projekt=self.pid, id="las-hal")
        self.assertFalse(fel, r)
        self.assertTrue(json.loads((self.cad / "geometri.json").read_text())["fragor"][1]["besvarad"])
        self.assertTrue(self.mcp.verktyg("fraga_besvarad", projekt=self.pid, id="finns-inte")[1])

    def test_status_och_projektlage(self):
        (self.cad / "parametrar-anvandare.json").write_text('{"Lås: b": 4}')
        r, fel = self.mcp.verktyg("las_projekt", projekt=self.pid)
        self.assertFalse(fel, r)
        self.assertEqual((r["okvitterade"], r["antal_svar"], r["parametrar_anvandare"]), (1, 1, {"Lås: b": 4}))
        self.assertTrue(self.mcp.verktyg("satt_status", projekt=self.pid, status="fraga", text="?")[1])
        self.mcp.verktyg("satt_status", projekt=self.pid, status="arbetar", text="Ritar regeln …")
        self.assertEqual((self.claude()["status"], self.claude()["status_text"]), ("arbetar", "Ritar regeln …"))
        self.mcp.verktyg("satt_status", projekt=self.pid, status="klar", text="Klart")
        self.assertEqual(self.claude()["status"], "klar")
        self.mcp.verktyg("satt_trad", projekt=self.pid, trad=TID0, status="arbetar")
        self.assertEqual(self.claude()["tradar"][TID0]["status"], "arbetar")

    def test_fel_projekt_ger_fel_inte_krasch(self):
        self.assertTrue(self.mcp.verktyg("las_meddelanden", projekt="relativ/mapp")[1])
        text, fel = self.mcp.verktyg("las_meddelanden", projekt=str(self.t / "finns-inte"))
        self.assertTrue(fel)
        self.assertIn("finns inte", text)
        self.assertTrue(self.mcp.verktyg("svara", projekt=self.pid, text="x", trad_status="klar")[1])

    def test_filprotokollet_fungerar_parallellt(self):
        bevaka = [sys.executable, str(HEM / "cad" / "bevaka.py"), self.pid, "--sek", "0.3", "--intervall", "0.1"]
        meddela = [sys.executable, str(HEM / "cad" / "meddela.py"), self.pid]
        self.assertIn("NYTT:", subprocess.run(bevaka, capture_output=True, text=True).stdout)
        self.mcp.verktyg("las_meddelanden", projekt=self.pid)
        self.assertIn("timeout", subprocess.run(bevaka, capture_output=True, text=True).stdout)
        r, _ = self.mcp.verktyg("svara", projekt=self.pid, text="via MCP", svar_pa=TID0)
        subprocess.run([*meddela, "--svar", "via meddela.py", "--svar-pa", r["tid"]], check=True, capture_output=True)
        subprocess.run([*meddela, "--trad", TID0, "--status", "klar"], check=True, capture_output=True)
        c = self.claude()
        self.assertEqual([m["text"] for m in c["meddelanden"]], ["via MCP", "via meddela.py"])
        self.assertEqual(c["tradar"][TID0]["status"], "klar")
        self.assertEqual(c["mottaget"], TID0)


class McpBygg(unittest.TestCase):
    def test_bygg_via_mcp(self):
        t, p = kopia()
        mcp = Mcp()
        try:
            mcp.anrop("initialize", {"protocolVersion": "2024-11-05"})
            r, fel = mcp.verktyg("bygg", projekt=str(p), timeout=600)
            self.assertFalse(fel, r)
            self.assertTrue(r["ok"], r["logg"])
            self.assertGreaterEqual(r["klar_till"], 1)
            s, _ = mcp.verktyg("byggstatus", projekt=str(p))
            self.assertEqual((s["kor"], s["kod"]), (False, 0))
            info, _ = mcp.verktyg("las_projekt", projekt=str(p))
            self.assertTrue(info["delar"])
        finally:
            mcp.stang()
            stada(t)


if __name__ == "__main__":
    unittest.main()
