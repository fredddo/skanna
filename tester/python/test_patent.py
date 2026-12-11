"""cad/patent.py: patentfigurer – vy, snitt med snedstreck, detalj, siffror som står kvar, A4-PDF."""
import json
import re
import shutil
import tempfile
import unittest
from pathlib import Path

import hjalp  # noqa: F401  (lägger cad/ på sys.path)
import patent


def _projekt():
    from build123d import Box, Cylinder, Pos, export_step
    d = Path(tempfile.mkdtemp(prefix="patent-"))
    cad = d / "cad"
    cad.mkdir()
    platta = Box(60, 40, 6) - Cylinder(5, 10)                  # platta med hål i mitten
    kloss = Pos(0, 0, 8) * Box(20, 20, 10)
    export_step(platta, str(cad / "platta.step"))
    export_step(kloss, str(cad / "kloss.step"))
    (cad / "delar.json").write_text(json.dumps({"delar": [
        {"id": "platta", "namn": "Platta"}, {"id": "kloss", "namn": "Kloss"},
        {"id": "dold", "namn": "Dold"}]}))
    (cad / "objekt.json").write_text(json.dumps({"dolda": ["dold"]}))
    (cad / "snittvyer.json").write_text(json.dumps([{"axel": 1, "lage": 0.0, "tecken": -1, "namn": "Snitt Y = 0"}]))
    return d


class Patent(unittest.TestCase):
    def setUp(self):
        self.d = _projekt()
        self.addCleanup(shutil.rmtree, self.d, True)

    def test_pdf_med_vy_snitt_och_detalj(self):
        ut = self.d / "fig.pdf"
        patent.main([str(self.d), "--ut", str(ut)])
        data = ut.read_bytes()
        self.assertTrue(data.startswith(b"%PDF"))
        self.assertEqual(len(re.findall(rb"/Type\s*/Page\b", data)), 3)       # Fig. 1 vy, Fig. 2 snitt, Fig. 3 detalj
        s = json.loads((self.d / "cad" / "patent.json").read_text())
        self.assertEqual(s["siffror"], {"platta": "10", "kloss": "12"})        # synliga delar, i ordning
        self.assertEqual(s["benamningar"], {"platta": "platta", "kloss": "kloss"})
        self.assertEqual(len(s["detalj"]), 3)
        txt = (self.d / "fig-hanvisningar.txt").read_text()
        self.assertEqual(txt, "Hänvisningsbeteckningar\n\n10\tplatta\n12\tkloss\n")

    def test_siffror_star_kvar_och_nya_tar_nasta_lediga(self):
        (self.d / "cad" / "patent.json").write_text(json.dumps({"siffror": {"kloss": "10"}}))
        patent.main([str(self.d), "--ut", str(self.d / "fig.pdf")])
        s = json.loads((self.d / "cad" / "patent.json").read_text())["siffror"]
        self.assertEqual(s, {"kloss": "10", "platta": "12"})

    def test_snittytan_snedstrecka_med_hal(self):
        delar = patent.las_delar(self.d / "cad")
        fig = patent.snittfigur("s", delar, {"axel": 1, "lage": 0.0, "tecken": -1})
        ytor = {pid: poly for pid, poly, _ in fig.snittytor}
        self.assertEqual(set(ytor), {"platta", "kloss"})
        # plattans snitt: 60×6 minus hålet (10 bred) = 300 mm²
        self.assertAlmostEqual(ytor["platta"].area, 300.0, delta=1.0)
        self.assertAlmostEqual(ytor["kloss"].area, 200.0, delta=1.0)
        vinklar = [v for _, _, v in fig.snittytor]
        self.assertNotEqual(vinklar[0], vinklar[1])                              # intilliggande delar skiljs åt
        self.assertTrue(patent.snedstreck(ytor["platta"], 45, 2.0))

    def test_dolda_kanter_ritas_inte(self):
        from build123d import Box, Pos
        # en liten kloss helt bakom en stor: syns inte framifrån → inga av dess kanter i vyn
        fram, bak = Box(40, 2, 40), Pos(0, 20, 0) * Box(10, 2, 10)
        fig = patent.vyfigur("v", [("fram", "", fram), ("bak", "", bak)], (0, 1, 0))
        pts = [p for p, _ in fig.linjer]
        inre = [p for p in pts if (abs(p[:, 0]) < 6).all() and (abs(p[:, 1]) < 6).all()]
        self.assertEqual(inre, [])

    def test_kant_som_inte_klarar_langdparameter_ritas_anda(self):
        # V5 Alu 2: en projicerad spline gav StdFail_NotDone i position_at (längdläge) och hela körningen dog
        class Kant:
            def position_at(self, t, position_mode=None):
                if position_mode is None:
                    raise RuntimeError("CPnts_AbscissaPoint::Parameter() - no result")
                return (t, 2 * t, 0)
        p = patent.punkter(Kant(), 5)
        self.assertEqual(p.shape, (5, 3))
        self.assertAlmostEqual(p[-1][1], 2.0)

    def test_forlopp_skrivs_rad_for_rad(self):
        import contextlib
        import io
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            patent.main([str(self.d), "--ut", str(self.d / "fig.pdf")])
        rader = buf.getvalue().splitlines()
        self.assertTrue(any(r.startswith("steg: ") for r in rader))
        self.assertTrue(rader[-1].endswith("fig.pdf"))

    def test_lista_ritar_inget_och_laser_ingen_step(self):
        import contextlib
        import io
        (self.d / "cad" / "kloss.step").write_text("inte en STEP")              # skulle krascha om den lästes
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            patent.main([str(self.d), "--lista", "--ut", str(self.d / "fig.pdf")])
        d = json.loads(buf.getvalue().splitlines()[-1])
        self.assertEqual([(r["id"], r["siffra"], r["benamning"]) for r in d["rader"]],
                         [("platta", "10", "platta"), ("kloss", "12", "kloss")])
        self.assertFalse(d["pdf"]["finns"])
        self.assertFalse((self.d / "fig.pdf").exists())

    def test_benamning_ur_delnamn(self):
        for namn, ben in [("7.1 Bussning borrplatta", "bussning borrplatta"), ("4.2 Handtagsbultar M6 (×4)", "handtagsbultar"),
                          ("9 Borr Ø108", "borr"), ("Överskal", "överskal"), ("ESP32-kort", "ESP32-kort")]:
            self.assertEqual(patent.benamning_ur_namn(namn), ben)

    def test_forteckning_en_rad_per_siffra_i_nummerordning(self):
        data = {"siffror": {"a": "12", "b": "10", "c": "12", "d": "10a"}, "benamningar": {"a": "stift", "b": "platta", "c": "stift", "d": "fläns"}}
        self.assertEqual(patent.forteckning(data, ["a", "b", "c", "d"]), [("10", "platta"), ("10a", "fläns"), ("12", "stift")])


if __name__ == "__main__":
    unittest.main()
