// UI-scenarierna. Varje scenario öppnar en färsk kopia av testprojektet (tester/fixtur/Testlåda: låda + lock +
// insats under lådan + fötter med fyra kroppar) och kontrollerar resultatet med kolla(…). Lägg till ett scenario per
// funktion som ska fortsätta fungera.
import AppKit
import SceneKit
import SwiftUI

enum Scenarier {
    static var projekt = URL(fileURLWithPath: "/")
    static var svarFore: Data?
    static var tradarFore = 0
    static var kommentarerKlara = false
    static var delaSvar: Result<DelningSkapad, Error>?
    static var delaLista: Result<[Delning], Error>?
    static var delaHoppa = false
    static func laddat() -> Bool {
        guard let (_, c) = vy() else { return false }
        return run.parts.count >= 4 && c.leaves.count >= 7 && !run.rebuilding
    }
    static func oppna(_ namn: String) -> [Steg] {
        [.gor { projekt = oppnaKopia(namn) }, .tills("projektet laddat (4 delar, 7 objekt i 3D-vyn)", 20) { laddat() }, .vanta(0.5)]
    }
    static func s(_ namn: String, _ steg: [Steg]) -> Scenario { Scenario(namn: namn, steg: oppna(namn) + steg) }

    /// Tiden (trådens id) för användarmeddelandet med texten.
    static func tidFor(_ p: URL, _ text: String) -> String? {
        ((json(p.appendingPathComponent("cad/svar.json"))["svar"] as? [[String: Any]]) ?? []).first { $0["svar"] as? String == text }?["tid"] as? String
    }

    static var nodFore: SCNNode?
    static var kamEfter = simd_float4x4()

    /// Under uppspelningen: locket och insatsen ligger där banan säger (30 mm upp ↔ 40 mm åt sidan), allt annat står stilla.
    static func foljerBanan(_ nar: String) {
        guard let (_, c) = vy(), let f = run.animFlytt else { kolla(false, "\(nar): animationen ska spela"); return }
        for l in c.leaves.values {
            let p = l.node.simdWorldPosition, m = f[l.del].map { SIMD3<Float>($0) } ?? .zero
            kolla(simd_distance(p, m) < 0.01, "\(nar): \(l.id) ska ligga på \(m), ligger på \(p)")
        }
        let lock = f["lock"]?.z ?? 0, ins = f["insats"]?.y ?? 0
        kolla(abs(lock / 30 + ins / 40 - 1) < 1e-4, "\(nar): delarna ska röra sig i takt: \(f)")
    }

    /// Räkningen, samma fall som webbvisarens test.
    static func animationRaknas() {
        func b(_ sek: [Double], _ paus: Double, runt: Bool = false, _ fl: [[String: SIMD3<Float>]]) -> AnimBana {
            AnimBana(id: "t", flytt: fl, kamera: fl.map { _ in nil }, sek: sek, paus: paus, runt: runt)
        }
        let a: [String: SIMD3<Float>] = ["lock": SIMD3(0, 0, 30)], c: [String: SIMD3<Float>] = ["insats": SIMD3(10, 0, 0)]
        let f = b([2, 2], 1, [a, c]), r = b([2, 2], 1, runt: true, [a, c])
        for (t, z, x) in [(0.0, 30.0, 0.0), (1, 30, 0), (1.5, 30 * (1 - 0.15625), 1.5625), (2, 15, 5), (3.5, 0, 10), (5, 15, 5), (6, 30, 0)] {
            let o = f.flytt(t)
            kolla(abs(Double(o["lock"]?.z ?? 0) - z) < 1e-4 && abs(Double(o["insats"]?.x ?? 0) - x) < 1e-4, "t=\(t): lock \(z), insats \(x), fick \(o)")
        }
        kolla(abs((r.flytt(3)["insats"]?.x ?? 0) - 10) < 1e-4 && abs((r.flytt(5)["lock"]?.z ?? 0) - 30) < 1e-4, "runt: fram till andra vyn och vidare till första")
        let l = b([1, 3, 9], 0, [a, c, [:]]).lage(2)
        kolla(l.fran == 1 && l.till == 2 && abs(l.u - 1.0 / 3) < 1e-9, "tre vyer: mitten passeras utan stopp, fick \(l)")
        kolla(!f.kameraRor, "utan kameror ska kameran stå still")
    }

    static func alla() -> [Scenario] { [
        // Klick, ⇧-klick och ⌘-klick med riktig mus är provade för hand i testinstansen (5 dec): syntetiska musklick når
        // inte pålitligt listan i testmiljön. Här väljs raderna med tabellens eget val (samma väg som musklicken går).
        s("Objektträdet är en vanlig lista: flerval lyser upp i modellen", [
            .gor { run.utfallda = ["fotter"]; run.markera([]) }, .vanta(1.5), .gor {
                guard let t = tabell(win.contentView!) else { kolla(false, "objektträdet ska vara en NSTableView/NSOutlineView"); return }
                kolla(t.numberOfRows >= 6, "trädet ska ha minst 6 rader, har \(t.numberOfRows)")
                // raderna: snitt, snittets hjälptext, Konstruktion, Fötter, Kropp 1–4, Lock, Låda
                k1 = 4
                t.selectRowIndexes(IndexSet([k1]), byExtendingSelection: false)
            }, .vanta(0.25), .gor {
                kolla(run.markerade.count == 1 && run.markerade.first?.hasPrefix("fotter#") == true, "klick ska välja en rad (Kropp 1), valt: \(run.markerade)")
                kolla(run.traff != nil, "valet ska gälla i modellen direkt (inom 0,25 s)")
                guard let t = tabell(win.contentView!) else { return }
                t.selectRowIndexes(IndexSet(k1...(k1 + 3)), byExtendingSelection: false)   // som ⇧-klick på Kropp 4
            }, .vanta(0.25), .gor {
                kolla(run.markerade.count == 4, "fyra rader valda ska ge fyra valda, valt: \(run.markerade)")
                guard let (_, c) = vy() else { return }
                kolla(c.markeradeBlad.count == 4, "alla valda ska lysa upp i modellen, lyser: \(c.markeradeBlad)")
                guard let t = tabell(win.contentView!) else { return }
                t.deselectRow(k1 + 1)                                                          // som ⌘-klick på en vald rad
            }, .vanta(0.25), .gor {
                kolla(run.markerade.count == 3, "⌘-klick ska ta bort en rad ur valet (3), valt: \(run.markerade)")
                guard let t = tabell(win.contentView!) else { return }
                t.selectRowIndexes(IndexSet([k1 + 1]), byExtendingSelection: true)            // som ⌘-klick igen
            }, .vanta(0.25), .gor {
                kolla(run.markerade.count == 4, "⌘-klick igen ska lägga till den (4), valt: \(run.markerade)")
                guard let t = tabell(win.contentView!) else { return }
                t.selectRowIndexes(IndexSet([k1 + 5]), byExtendingSelection: false)       // som ett vanligt klick på Låda
            }, .vanta(0.25), .gor {
                kolla(run.markerade == ["lada"], "ett enkelval ska välja bara Låda, valt: \(run.markerade)")
                kolla(run.traff?.del == "lada" && run.info?.rubrik.contains("Låda") == true, "Låda ska vara valt i modellen och infoboxen")
                guard let (_, c) = vy() else { return }
                kolla(c.markeradeBlad.allSatisfy { !$0.hasPrefix("fotter") }, "fötterna ska inte lysa längre")
            },
            .gor { run.markera([]); run.utfallda = [] }, .vanta(0.3),
        ]),

        s("Sparade snitt går att välja i listan och ta bort", [
            .gor { run.markera([]); run.saveSection(SparadSnitt(id: "test-snitt", namn: "Testsnitt", axel: 1, lage: 0, tecken: 1)) },
            .vanta(1), .gor {
                guard let t = tabell(win.contentView!) else { kolla(false, "objektträdet saknas"); return }
                // raderna: snitt, det sparade snittet, Konstruktion, …
                t.selectRowIndexes(IndexSet([1]), byExtendingSelection: false)
            }, .vanta(0.3), .gor {
                kolla(run.markerade == ["snitt:test-snitt"], "snittets rad ska gå att välja, valt: \(run.markerade)")
                kolla(run.sectionOn && run.aktivSnittvy == "test-snitt", "att välja snittet ska visa det")
                kolla(run.traff == nil && run.selectedPart == nil, "ett snitt är inget objekt i modellen")
                run.deleteSection("test-snitt")       // det menyn och ⌫ gör (syntetiska tangenter når inte listan i testmiljön)
            }, .vanta(0.3), .gor {
                kolla(run.snittvyer.isEmpty, "snittet ska tas bort, kvar: \(run.snittvyer.map(\.namn))")
                kolla(run.markerade.isEmpty && run.aktivSnittvy == nil, "det borttagna snittet ska inte vara valt längre")
                let fil = run.cadFolder.flatMap { try? Data(contentsOf: $0.appendingPathComponent("snittvyer.json")) }
                kolla(fil.flatMap { try? JSONDecoder().decode([SparadSnitt].self, from: $0) }?.isEmpty == true, "snittvyer.json ska vara tom")
            },
            .gor { run.sectionOn = false; run.markera([]) }, .vanta(0.3),
        ]),

        s("Delens beskrivning går att ändra och tåla ombygge", [
            .gor { run.markera(["lock"]) }, .vanta(0.6), .gor {
                let claude = run.parts.first { $0.id == "lock" }?.beskrivning
                kolla(run.info != nil, "infoboxen ska visas för Lock")
                run.sattBeskrivning("lock", "Min egen text\nrad två")
            }, .vanta(0.6), .gor {
                kolla(run.parts.first { $0.id == "lock" }?.beskrivning == "Min egen text\nrad två", "delen ska visa min text: \(run.parts.first { $0.id == "lock" }?.beskrivning ?? "-")")
                kolla(run.loadObjektVisning().beskrivningar?["lock"] == "Min egen text\nrad två", "texten ska sparas i objekt.json")
                kolla(run.parts.first { $0.id == "lock" }?.claudeBeskrivning != nil, "Claudes text ska finnas kvar bredvid")
                run.reloadCad()
            }, .vanta(0.6), .gor {
                kolla(run.parts.first { $0.id == "lock" }?.beskrivning == "Min egen text\nrad två", "min text ska klara att delarna läses om")
                run.sattBeskrivning("lock", "")
            }, .vanta(0.6), .gor {
                let p = run.parts.first { $0.id == "lock" }
                kolla(p?.beskrivning == p?.claudeBeskrivning && run.egnaBeskrivningar.isEmpty, "tom text ska ge tillbaka Claudes beskrivning")
                kolla(run.loadObjektVisning().beskrivningar == nil, "objekt.json ska inte ha kvar någon egen beskrivning")
            },
            .gor { run.markera([]) }, .vanta(0.3),
        ]),

        s("Diktering: ett nytt avsnitt efter en paus läggs till, inget tolkat försvinner", [.gor {
            kolla(!Diktering.arNyttAvsnitt(fore: "hej jag vill", nu: "Hej jag vill ha en låda"), "en längre tolkning är samma avsnitt")
            kolla(!Diktering.arNyttAvsnitt(fore: "Hej jag vill ha en låda", nu: "Hej, jag vill ha en låda."), "skiljetecken ändrar inget")
            kolla(!Diktering.arNyttAvsnitt(fore: "Hej jag vill ha en låda", nu: "Hej jag vill ha lådan"), "en rättning av sista ordet är samma avsnitt")
            kolla(Diktering.arNyttAvsnitt(fore: "Hej jag vill ha en låda", nu: "som är röd"), "kortare och nytt första ord = nytt avsnitt")
            kolla(Diktering.arNyttAvsnitt(fore: "och sen vill jag ha en låda med lock", nu: "och lock"), "krympt till hälften = nytt avsnitt")
            kolla(Diktering.foga("Hej.", " som är röd ") == "Hej. som är röd" && Diktering.foga("", "a") == "a", "foga")
            let d = Diktering()
            var ut = ""
            d.starta { ut = $0 }                 // SKANNA_INGEN_MIK: ingen mikrofon, bara logiken
            let g = d.generation
            d.tolkat(gen: g, text: "Hej jag vill", klar: false, fel: false)
            d.tolkat(gen: g, text: "Hej jag vill ha en låda", klar: false, fel: false)
            d.tolkat(gen: g, text: "som är röd", klar: false, fel: false)
            kolla(ut == "Hej jag vill ha en låda som är röd", "texten före pausen ska vara kvar: \(ut)")
            d.tolkat(gen: g, text: "som är röd och har lock", klar: false, fel: false)
            d.tolkat(gen: g - 1, text: "gammalt", klar: true, fel: false)
            kolla(ut == "Hej jag vill ha en låda som är röd och har lock", "svar från en gammal tolkning ska inte räknas: \(ut)")
            d.stoppa()
            d.tolkat(gen: g, text: "som är röd och har lock.", klar: true, fel: false)
            kolla(ut == "Hej jag vill ha en låda som är röd och har lock.", "det sista svaret efter släpp ska med: \(ut)")
            kolla(!d.lyssnar, "inspelningen ska vara slut")
            d.slapp()
            d.tolkat(gen: g, text: "efter skickat", klar: true, fel: false)
            kolla(ut == "Hej jag vill ha en låda som är röd och har lock.", "efter att texten skickats ska inget fylla fältet igen")
        }]),

        s("Genomskinlighet på en enskild kropp, en hel del eller en komponent med barndelar", [
            .gor { run.partOpacity = [:]; run.markera(["fotter#1"]) }, .vanta(0.6), .gor {
                kolla(run.opacitetsMal == ["fotter#1"], "målet ska vara den valda kroppen: \(run.opacitetsMal)")
                run.setOpacitet(run.opacitetsMal, 0.3)
            }, .vanta(0.5), .gor {
                guard let (_, c) = vy() else { kolla(false, "3D-vyn saknas"); return }
                let t = { (id: String) in Double(c.leaves[id]?.mat.transparency ?? -1) }
                kolla(abs(t("fotter#1") - 0.3) < 1e-6, "bara den valda kroppen ska bli genomskinlig: \(t("fotter#1"))")
                kolla(abs(t("fotter#0") - 1) < 1e-6, "de andra kropparna ska vara som förut: \(t("fotter#0"))")
                kolla(abs((run.opacitet(for: "fotter#1") ?? 0) - 0.3) < 1e-6, "reglaget ska visa kroppens värde")
                run.markera(["fotter"])
            }, .vanta(0.6), .gor {
                kolla(run.opacitetsMal == ["fotter"], "målet ska vara hela delen: \(run.opacitetsMal)")
                run.setOpacitet(run.opacitetsMal, 0.5)
            }, .vanta(0.5), .gor {
                guard let (_, c) = vy() else { return }
                let t = { (id: String) in Double(c.leaves[id]?.mat.transparency ?? -1) }
                kolla((0..<4).allSatisfy { abs(t("fotter#\($0)") - 0.5) < 1e-6 }, "hela delen ska få värdet, också kroppen som hade eget: \((0..<4).map { t("fotter#\($0)") })")
                kolla(run.partOpacity["3d/fotter#1"] == nil, "kroppens eget värde ska följa med delen")
                run.markera(["lada"])
            }, .vanta(0.6), .gor {
                run.setOpacitet(run.opacitetsMal, 0.4)
            }, .vanta(0.5), .gor {
                guard let (_, c) = vy() else { return }
                let insats = c.leaves.values.first { $0.del == "insats" }
                kolla(insats.map { abs(Double($0.mat.transparency) - 0.4) < 1e-6 } == true, "barndelen (insatsen) ska följa lådan")
                kolla(c.leaves.values.filter { $0.del == "lock" }.allSatisfy { abs(Double($0.mat.transparency) - 1) < 1e-6 }, "locket ska inte påverkas")
            },
            .gor { run.partOpacity = [:]; run.markera([]) }, .vanta(0.3),
        ]),

        s("Flytta ut en del ur sin förälder i objektträdet, och in igen", [
            .gor {
                let f = { (id: String) in run.parts.first { $0.id == id }?.foralder }
                kolla(f("insats") == "lada", "insatsen ligger under lådan från början")
                run.flyttaIOTrad(["insats"], under: nil)
                kolla(f("insats") == nil, "insatsen ska ligga på översta nivån: \(f("insats") ?? "-")")
                kolla(run.loadObjektVisning().foraldrar?["insats"] == "", "placeringen ska sparas i objekt.json")
                run.reloadCad()
            }, .vanta(0.8), .gor {
                let f = { (id: String) in run.parts.first { $0.id == id }?.foralder }
                kolla(f("insats") == nil, "placeringen ska klara att delarna läses om")
                run.flyttaIOTrad(["insats"], under: "lada")
                kolla(f("insats") == "lada" && run.egnaForaldrar.isEmpty, "tillbaka under lådan = ingen egen placering kvar")
                run.flyttaIOTrad(["lada"], under: "insats")
                kolla(f("lada") == nil, "en del kan inte läggas under sin egen barndel")
                run.flyttaIOTrad(["lock"], under: "lada")
                kolla(f("lock") == "lada", "Lägg under: locket ska hamna under lådan")
                run.movePart("lock", to: "fotter")                        // dra locket till en rad på översta nivån
                kolla(f("lock") == nil, "att dra en del till en rad på översta nivån ska flytta ut den dit")
                kolla(run.egnaForaldrar.isEmpty, "inga egna placeringar ska vara kvar: \(run.egnaForaldrar)")
            },
            .gor { run.egnaForaldrar = [:]; run.saveObjektVisning(); run.reloadCad() }, .vanta(0.6),
        ]),

        s("Inforutan går att flytta men stannar inom 3D-vyn", [
            .gor {
                let kort = CGSize(width: 290, height: 200), yta = CGSize(width: 1000, height: 700)
                let i = { (x: Double, y: Double) in Inspector.inom(CGSize(width: x, height: y), kort: kort, yta: yta) }
                kolla(i(300, -200) == CGSize(width: 300, height: -200), "inom vyn ska rutan ligga där den släpptes")
                kolla(i(-50, 40) == .zero, "rutan ska inte kunna dras ut till vänster eller nedåt")
                kolla(i(5000, -5000) == CGSize(width: 690, height: -480), "rutan ska stanna inom vyn uppåt och till höger: \(i(5000, -5000))")
            },
        ]),

        s("Öppna projekt", [.gor {
            kolla(Set(run.parts.map(\.id)) == ["lada", "lock", "insats", "fotter"], "delarna: \(run.parts.map(\.id))")
            kolla(run.parts.first { $0.id == "insats" }?.foralder == "lada", "insats ska ha föräldern lada")
            kolla(run.parts.first { $0.id == "lada" }?.skript == "10-lada.py", "lada ska veta sitt skript")
            kolla(run.underObjekt["fotter"]?.count == 4, "fötterna ska ha 4 kroppar, har \(run.underObjekt["fotter"]?.count ?? 0)")
            kolla((run.cad?.parametrar ?? []).contains { $0.namn == "Låda: längd" }, "måttet Låda: längd saknas")
            kolla(run.plast("lada") == "PETG", "lådans plast från skriptet ska vara PETG, är \(run.plast("lada"))")
        }]),

        s("Vridning utan stopp runt det valda", [.gor { run.selectedPart = "lada" }, .vanta(0.3), .gor {
            guard let (scn, c) = vy(), let (q, _) = c.valtCentrum() else { kolla(false, "inget valt centrum"); return }
            let p0 = proj(q)
            var vinkel: Float = 0, overToppen = false
            var forra = simd_normalize(scn.pointOfView!.simdWorldPosition - q)
            for _ in 0..<314 {
                c.orbit(0, -10)
                let d = simd_normalize(scn.pointOfView!.simdWorldPosition - q)
                vinkel += acos(max(-1, min(1, simd_dot(d, forra)))); forra = d
                if simd_dot(c.upp, c.U) < 0 { overToppen = true }
            }
            kolla(vinkel * 180 / .pi > 1700, "upp/ner ska kunna snurra flera varv, snurrade \(Int(vinkel * 180 / .pi))°")
            kolla(overToppen, "vyn ska kunna gå över toppen (upp och ner)")
            kolla(avst(proj(q), p0) < 0.5, "det valda ska stå still på skärmen, flyttade \(avst(proj(q), p0)) px")
            for _ in 0..<20 { c.orbit(15, 3) }
            kolla(avst(proj(q), p0) < 0.5, "det valda ska stå still vid sidledsvridning, flyttade \(avst(proj(q), p0)) px")
            kolla(skillnad(c.cubeCam.simdOrientation, scn.pointOfView!.simdWorldOrientation) < 1e-4, "vykuben ska följa kameran")
        }]),

        s("Animation: rörelsen mellan sparade vyer påverkas inte av dolt, utfällt eller ombyggt", [
            .gor {
                animationRaknas()
                run.offsets = ["lock": SIMD3(0, 0, 30)]; run.request("spara-vy")
            }, .tills("första vyn sparad", 3) { run.vyer.count == 1 }, .vanta(1.1), .gor {
                run.offsets = ["insats": SIMD3(0, 40, 0)]; run.request("spara-vy")
            }, .tills("andra vyn sparad", 3) { run.vyer.count == 2 }, .gor {
                run.offsets = [:]
                let a = VyAnimation(id: "prov", namn: "Prov", steg: run.vyer.map { AnimSteg(vy: $0.id, sek: 0.8) }, paus: 0.2)
                kolla(run.sparaAnimation(a), "animationen ska gå att spara")
                kolla(run.animationer.first?.steg.map(\.vy) == a.steg.map(\.vy) && run.animationer.first?.paus == 0.2, "animationen ska läsas tillbaka likadan: \(run.animationer)")
                kolla(run.animationer.first?.steg.map(\.kopia) == run.vyer.map(Optional.some), "varje steg ska bära en kopia av sin vy")
                run.vaxlaAnimation(a)
                kolla(run.spelarAnimation == "prov" && run.explode == 0, "klick ska spela, utan sprängvy")
            }, .vanta(0.75), .gor { foljerBanan("från början"); run.hidden = ["fotter"] },
            .vanta(0.15), .gor { foljerBanan("fötterna dolda"); run.utfallda = ["fotter", "lada"] },
            .vanta(0.15), .gor { foljerBanan("utfällt i trädet"); run.hidden = ["lada"] },
            .vanta(0.3), .gor { foljerBanan("lådan dold"); run.hidden = []
                // ett ombygge: delens fil är ny, modellen laddas om
                guard let d = run.cadFolder, let f = run.parts.first(where: { $0.id == "lock" })?.fil else { return }
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: d.appendingPathComponent(f).path)
                nodFore = vy()?.1.partNodes["lock"]
            }, .tills("modellen omladdad", 8) { let n = vy()?.1.partNodes["lock"]; return n != nil && n !== nodFore }, .vanta(0.3), .gor {
                foljerBanan("efter ombygge")
                guard let (_, c) = vy() else { return }
                kolla(run.spelarAnimation == "prov", "ombygget ska inte stoppa uppspelningen")
                let pov = c.view!.pointOfView!.simdTransform
                c.orbit(40, 10)
                kamEfter = c.view!.pointOfView!.simdTransform
                kolla(simd_distance(pov.columns.3, kamEfter.columns.3) > 1, "modellen ska gå att vrida under uppspelningen")
            }, .vanta(0.3), .gor {
                guard let (_, c) = vy() else { return }
                kolla(simd_distance(kamEfter.columns.3, c.view!.pointOfView!.simdTransform.columns.3) < 1e-3, "vridningen ska ligga kvar")
                foljerBanan("efter vridning")
                run.stoppaAnimation()
                let lock = run.offsets["lock"] ?? .zero, ins = run.offsets["insats"] ?? .zero
                kolla(abs(lock.z / 30 + ins.y / 40 - 1) < 1e-3, "delarna ska stanna där de är: \(run.offsets)")
            }, .vanta(0.5), .gor {
                guard let (_, c) = vy() else { return }
                kolla(abs(Double(c.partNodes["lock"]!.childNodes.first!.simdWorldPosition.z) - (run.offsets["lock"]?.z ?? 0)) < 0.01, "och ligga kvar efter stoppet")
            },
        ]),

        s("Animation: kameran följer vyerna tills man själv vrider", [
            .gor { run.request("+X") }, .vanta(0.6), .gor { run.request("spara-vy") }, .tills("första vyn", 3) { run.vyer.count == 1 },
            .vanta(1.1), .gor { run.request("Persp") }, .vanta(0.6), .gor { run.request("spara-vy") }, .tills("andra vyn", 3) { run.vyer.count == 2 }, .gor {
                let a = VyAnimation(id: "k", namn: "Kamera", steg: run.vyer.map { AnimSteg(vy: $0.id, sek: 0.6) }, paus: 0.5)
                run.sparaAnimation(a); run.spelaAnimation(a)
            }, .vanta(1.75), .gor {                                                // paus i andra läget (0,4 + 0,5 + 0,6 … + 0,5)
                guard let (_, c) = vy() else { return }
                let m = run.vyer[1].kamera, p = c.view!.pointOfView!.simdTransform.columns.3
                kolla(simd_distance(SIMD3(p.x, p.y, p.z), SIMD3(Float(m[12]), Float(m[13]), Float(m[14]))) < 0.5, "kameran ska stå i andra vyns läge")
                c.orbit(60, 0); kamEfter = c.view!.pointOfView!.simdTransform
            }, .vanta(0.8), .gor {
                guard let (_, c) = vy() else { return }
                kolla(simd_distance(kamEfter.columns.3, c.view!.pointOfView!.simdTransform.columns.3) < 1e-3, "efter egen vridning ska animationen släppa kameran")
                kolla(run.spelarAnimation == "k", "animationen ska spela vidare")
                run.stoppaAnimation()
            },
        ]),

        s("Animation: byt namn, ändra, borttagen vy, ändring utifrån och ta bort", [
            .gor {
                let k: [Double] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 300, 1]
                let vyer = ["a", "b", "c"].map { ["id": $0, "namn": "Vy " + $0, "tid": "", "kamera": k, "mal": [0, 0, 0], "dolda": [String](),
                    "flyttade": ["lock": [0, 0, $0 == "a" ? 0 : 20]], "explode": 0, "opacitet": [String: Double](), "fargschema": "del"] as [String: Any] }
                let anim: [Any] = [["id": "x", "namn": "Öppna", "steg": [["vy": "a", "sek": 1], ["vy": "b", "sek": 1], ["vy": "c", "sek": 1]], "eget": 7], "skräp"]
                // som när Claude skriver filerna medan projektet är öppet
                try! JSONSerialization.data(withJSONObject: vyer).write(to: run.cadFolder!.appendingPathComponent("vyer.json"), options: .atomic)
                try! JSONSerialization.data(withJSONObject: anim).write(to: run.animationerURL!, options: .atomic)
            }, .tills("appen läser filerna utan omstart", 5) { run.vyer.count == 3 && run.animationer.count == 1 }, .gor {
                kolla(run.animationer[0].paus == 0.5 && run.animationer[0].lage == "fram-tillbaka", "paus och läge ska få standardvärden")
                run.dopAnimation("x", " Lyft locket ")
                kolla(run.animationer.first?.namn == "Lyft locket", "nytt namn: \(run.animationer)")
                let r = (try? Data(contentsOf: run.animationerURL!)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [Any] } ?? []
                kolla(r.count == 2 && (r[0] as? [String: Any])?["eget"] as? Int == 7, "okända poster och fält ska bevaras: \(r)")
                run.deleteVy("b")
                kolla(run.vyer.map(\.id) == ["a", "c"] && run.animationer[0].finns(i: run.vyer).map(\.1.id) == ["a", "b", "c"], "en raderad vy ska leva kvar i animationen")
                run.spelaAnimation(run.animationer[0])
                let bana = run.animBana
                run.deleteVy("c"); run.deleteVy("a")
                kolla(run.spelarAnimation == "x" && run.vyer.isEmpty, "uppspelningen ska fortsätta när vyerna raderas")
                run.stoppaAnimation()
                run.spelaAnimation(run.animationer[0])
                kolla(run.spelarAnimation == "x" && run.animBana == bana, "utan några vyer kvar ska animationen spela exakt som förut")
                run.stoppaAnimation()
                // ändra i rutan: kopiorna följer med när animationen sparas om
                var b = run.animationer[0]; b.steg.removeLast(); b.paus = 1
                kolla(run.sparaAnimation(b) && run.animationer[0].finns(i: []).map(\.1.id) == ["a", "b"], "kopiorna ska bevaras när animationen ändras")
                // finns vyn igen gäller den, inte kopian
                var v = run.animationer[0].steg[1].kopia!; v.flyttade = ["lock": [0, 0, 99]]
                kolla(run.animationer[0].finns(i: [v])[1].1.flyttade["lock"] == [0, 0, 99], "en vy som finns ska gälla före kopian")
                // äldre fil: bara "vy" och vyn borta
                let gammal = VyAnimation(["id": "g", "namn": "G", "steg": [["vy": "borta"], ["vy": "borta2"]]])!
                run.spelaAnimation(gammal)
                kolla(run.spelarAnimation == nil && run.toast?.contains("minst två") == true, "utan vy och kopia ska den inte gå att spela")
                run.taBortAnimation("x")
                kolla(run.animationer.isEmpty, "animationen ska gå att ta bort")
                try? Data("{trasig".utf8).write(to: run.animationerURL!)
                kolla(!run.sparaAnimation(VyAnimation(id: "y", namn: "Y", steg: [])), "en trasig fil ska inte skrivas över")
                kolla((try? Data(contentsOf: run.animationerURL!)) == Data("{trasig".utf8), "den trasiga filen ska vara orörd")
                try? FileManager.default.removeItem(at: run.animationerURL!)
                run.animUtkast = AnimUtkast(animation: nil)
            }, .tills("rutan för ny animation öppnas", 3) { win.attachedSheet != nil }, .gor { run.animUtkast = nil },
            .tills("och stängs", 3) { win.attachedSheet == nil },
        ]),

        s("Claudes måttfrågor och Mät ritas som mått: tunn linje, pilar, lagom text", [
            .gor {
                guard let (_, c) = vy(), let l = c.leaves["lada"] else { kolla(false, "lådan saknas"); return }
                let lo = l.lo, hi = l.hi
                let g = projekt.appendingPathComponent("cad/geometri.json")
                var d = json(g)
                d["fragor"] = [["id": "matt-test", "text": "Hur högt?", "markering": [
                    ["typ": "matt", "fran": [lo.x, lo.y, lo.z], "till": [lo.x, lo.y, hi.z], "text": "botten av vingspåren 14,1?"],
                    ["typ": "matt", "fran": [hi.x, lo.y, lo.z], "till": [hi.x, lo.y, lo.z + (hi.z - lo.z) * 0.4], "text": "skålens botten 5,8?"],
                    ["typ": "punkt", "pos": [hi.x, hi.y, hi.z], "text": "här"]]]]
                try? JSONSerialization.data(withJSONObject: d).write(to: g)
                run.reloadCad(); run.tool = .valj; run.focusQuestion = "matt-test"
            }, .vanta(0.6), .gor {
                guard let (scn, c) = vy() else { return }
                var koner = 0, klot = 0, plattor: [SCNNode] = []
                c.marksNode.enumerateHierarchy { n, _ in
                    if n.geometry is SCNCone { koner += 1 }; if n.geometry is SCNSphere { klot += 1 }; if n.geometry is SCNPlane { plattor.append(n) }
                }
                kolla(koner == 4, "två mått ska ha fyra pilspetsar, har \(koner)")
                kolla(klot == 1, "bara punkten ska vara en prick, prickar: \(klot)")
                kolla(plattor.count == 3, "tre etiketter, har \(plattor.count)")
                // storlek på skärmen: rutans höjd × skala / (avstånd · mm per px) – etiketterna vänds mot kameran först
                // när en bild ritas, så den projicerade rutan säger inget här
                let perPx = 2 * tan(Float(17 * Double.pi / 180)) / Float(scn.bounds.height)
                var rutor: [CGRect] = []
                for p in plattor {
                    guard let h0 = p.parent else { continue }
                    let (a, b) = p.boundingBox
                    let u = simd_length(h0.simdWorldPosition - scn.pointOfView!.simdWorldPosition) * perPx
                    let h = Float(b.y - a.y) * Float(h0.scale.y) / u, w = Float(b.x - a.x) * Float(h0.scale.x) / u
                    kolla(h > 12 && h < 30, "etiketten ska vara lagom hög på skärmen (12–30 px), är \(h)")
                    let q = scn.projectPoint(h0.worldPosition)
                    rutor.append(CGRect(x: q.x - CGFloat(w) / 2, y: q.y - CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
                }
                // etiketterna krockar inte
                for i in rutor.indices { for j in rutor.indices where j > i { kolla(!rutor[i].insetBy(dx: 2, dy: 2).intersects(rutor[j].insetBy(dx: 2, dy: 2)), "etiketterna \(i) och \(j) ska inte överlappa") } }
                // Mät ritar likadant
                run.focusQuestion = nil; run.tool = .mat
                run.matning = Matning(a: Traff(slag: .punkt, del: "lada", pos: [Double(c.leaves["lada"]!.lo.x), 0, 0]),
                                      b: Traff(slag: .punkt, del: "lada", pos: [Double(c.leaves["lada"]!.hi.x), 0, 0]),
                                      avstand: 10, dx: 10, dy: 0, dz: 0, vinkel: nil, text: "10,00 mm")
                c.redrawMeasure(force: true)
                var mk = 0, mp = 0
                c.measureNode.enumerateHierarchy { n, _ in if n.geometry is SCNCone { mk += 1 }; if n.geometry is SCNSphere { mp += 1 } }
                kolla(mk == 2 && mp == 0, "Mät ska ha pilar, inga runda prickar: \(mk) pilar, \(mp) prickar")
            }, .vanta(0.3), .gor { run.matning = nil; run.tool = .valj },
        ]),

        s("Raka vyer är ortografiska", [
            .gor { run.request("Topp") }, .vanta(0.6), .gor {
                guard let (scn, c) = vy(), let pov = scn.pointOfView else { return }
                kolla(simd_dot(pov.simdWorldFront, -c.U) > 0.9999, "Topp ska titta rakt ner")
                kolla(pov.camera?.usesOrthographicProjection == true, "Topp ska vara ortografisk")
                kolla(run.ortoVy == "Uppifrån", "lappen vid kuben ska säga Uppifrån, säger \(run.ortoVy ?? "inget")")
            },
            .gor { run.request("+X") }, .vanta(0.6), .gor {
                guard let (scn, c) = vy(), let pov = scn.pointOfView else { return }
                kolla(simd_dot(pov.simdWorldFront, -c.E1) > 0.9999, "+X ska titta längs −X")
                kolla(abs(simd_dot(pov.simdWorldUp, c.U) - 1) < 1e-4, "sidovyn ska vara exakt vågrät")
                kolla(pov.camera?.usesOrthographicProjection == true, "sidovyn ska vara ortografisk")
            },
            .gor { run.request("Botten") }, .vanta(0.6), .gor {
                guard let (scn, c) = vy(), let pov = scn.pointOfView else { return }
                kolla(simd_dot(pov.simdWorldFront, c.U) > 0.9999, "Botten ska titta rakt upp")
            },
            .gor { vy()?.1.orbit(10, 5) }, .vanta(0.3), .gor {
                kolla(vy()?.0.pointOfView?.camera?.usesOrthographicProjection == false, "vridning ska ge perspektiv")
                kolla(run.ortoVy == nil, "lappen ska försvinna vid vridning")
            },
            .gor { vy()?.1.orbit(0, -200) }, .gor { run.request("Hela") }, .vanta(0.6), .gor {
                guard let (_, c) = vy() else { return }
                kolla(abs(simd_dot(c.upp, c.U) - 1) < 1e-4, "⌘0 ska räta upp vyn")
            },
        ]),

        s("Z zoomar in på det valda", [.gor { run.selectedPart = "lock" }, .vanta(0.3), .gor { run.request("Valt") }, .vanta(0.8), .gor {
            guard let (scn, c) = vy(), let (q, _) = c.valtCentrum() else { kolla(false, "inget valt"); return }
            // kamerans riktning (inte bilden): animeringen kan vara mitt i när fönstret ritas sällan
            guard let pov = scn.pointOfView else { kolla(false, "ingen kamera"); return }
            let fram = -simd_normalize(simd_make_float3(pov.simdWorldTransform.columns.2)), mot = simd_normalize(q - pov.simdWorldPosition)
            kolla(simd_dot(fram, mot) > 0.9999, "kameran ska peka mot locket, vinkel \(acos(min(1, simd_dot(fram, mot))) * 180 / .pi)°")
        }]),

        s("Styrplatta: två fingrar vrider, dra flyttar, mushjul zoomar", [.gor {
            guard let (scn, c) = vy() else { kolla(false, "ingen vy"); return }
            func svep(_ dx: Int32, _ dy: Int32, fas: Int64, exakt: Bool = true, skift: Bool = false) -> NSEvent {
                let e = CGEvent(scrollWheelEvent2Source: nil, units: exakt ? .pixel : .line, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)!
                e.setIntegerValueField(.scrollWheelEventIsContinuous, value: exakt ? 1 : 0)
                e.setIntegerValueField(.scrollWheelEventScrollPhase, value: fas)
                if skift { e.flags = .maskShift }
                return NSEvent(cgEvent: e)!
            }
            func dra(_ dx: Int64, _ dy: Int64) -> NSEvent {
                let e = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: CGPoint(x: 400, y: 300), mouseButton: .left)!
                e.setIntegerValueField(.mouseEventDeltaX, value: dx); e.setIntegerValueField(.mouseEventDeltaY, value: dy)
                return NSEvent(cgEvent: e)!
            }
            UserDefaults.standard.set("styrplatta", forKey: Styrning.nyckel)
            defer { UserDefaults.standard.removeObject(forKey: Styrning.nyckel) }
            var (yaw, dist, mal) = (c.yaw, c.dist, c.target)
            scn.scrollWheel(with: svep(30, 0, fas: 1)); scn.scrollWheel(with: svep(30, 10, fas: 2))
            kolla(abs(c.yaw - yaw) > 0.1, "två fingrar ska vrida vyn")
            kolla(abs(c.dist - dist) < 1e-4, "två fingrar ska inte zooma")
            (yaw, dist, mal) = (c.yaw, c.dist, c.target)
            scn.scrollWheel(with: svep(20, 0, fas: 2, skift: true))
            kolla(abs(c.yaw - yaw) < 1e-5 && simd_length(c.target - mal) > 1e-3, "⇧ + två fingrar ska flytta vyn")
            scn.scrollWheel(with: svep(0, 0, fas: 4))
            (yaw, dist, mal) = (c.yaw, c.dist, c.target); let pitch = c.pitch
            scn.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 400, y: 300), modifierFlags: [], timestamp: 0,
                                                   windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            scn.mouseDragged(with: dra(25, 10))
            kolla(abs(c.yaw - yaw) < 1e-5 && abs(c.pitch - pitch) < 1e-5, "dra ska inte vrida i styrplattaläget")
            kolla(simd_length(c.target - mal) > 1e-3, "dra ska flytta vyn i styrplattaläget")
            (yaw, dist, mal) = (c.yaw, c.dist, c.target)
            scn.scrollWheel(with: svep(0, 3, fas: 0, exakt: false))
            kolla(abs(c.dist - dist) > 1e-4 && abs(c.yaw - yaw) < 1e-5, "ett vanligt mushjul ska zooma, inte vrida")
            UserDefaults.standard.removeObject(forKey: Styrning.nyckel)
            (yaw, dist) = (c.yaw, c.dist)
            scn.scrollWheel(with: svep(30, 10, fas: 1))
            kolla(abs(c.dist - dist) > 1e-4 && abs(c.yaw - yaw) < 1e-5, "musläget: två fingrar zoomar som förut")
        }]),

        s("Färgschemat färgar varje kropp, aldrig vitt eller svart", [
            .gor { run.fargschema = .skog }, .vanta(0.5), .gor {
                guard let (_, c) = vy() else { return }
                let skog = Set(Fargschema.skog.farger.compactMap { NSColor(hex: $0)?.hexText })
                let f = c.leaves.values.filter { $0.del == "fotter" }.compactMap { ($0.mat.diffuse.contents as? NSColor)?.hexText }
                kolla(f.count == 4 && f.allSatisfy { skog.contains($0) }, "fötterna ska ha Skogs färger, har \(f)")
                kolla(Set(f).count == 4, "fötterna ska få olika färger ur schemat")
            },
            .gor { run.fargschema = .egna }, .vanta(0.5), .gor {
                guard let (_, c) = vy() else { return }
                let f = c.leaves.values.filter { $0.del == "fotter" }.compactMap { $0.mat.diffuse.contents as? NSColor }
                kolla(f.allSatisfy { let r = $0.usingColorSpace(.sRGB)!; let l = (r.redComponent + r.greenComponent + r.blueComponent) / 3; return l > 0.05 && l < 0.95 },
                      "egna färger utan kroppsfärg ska inte bli vitt/svart")
            },
        ]),

        s("Valt objekt syns i objektträdet utan att det fälls ut; dubbelklick fäller ut", [
            .gor { run.utfallda = []; run.selectedPart = nil; run.traff = nil }, .vanta(0.3), .gor {
                guard let (_, c) = vy(), let fot = c.leaves.values.first(where: { $0.del == "fotter" && $0.multi }) else { kolla(false, "ingen fot"); return }
                c.selectObject(fot, pos: fot.center)
                kolla(run.valdRad() == "fotter", "hopfälld del: delens rad ska markeras, är \(run.valdRad() ?? "nil")")
                kolla(run.utfallda.isEmpty, "ett klick får inte fälla ut trädet")
                // komponentgrupp som i en importerad STEP: foten ligger i A/B
                let original = run.underObjekt["fotter"]
                defer { run.underObjekt["fotter"] = original }
                if var subs = original, let i = subs.firstIndex(where: { $0.id == fot.id }) {
                    subs[i].grupp = ["A", "B"]; run.underObjekt["fotter"] = subs
                }
                run.utfallda = ["fotter"]
                kolla(run.valdRad() == UnderObjekt.gruppNyckel("fotter", ["A"]), "ihopfälld grupp A ska markeras")
                run.utfallda = []
                run.fallUtTillValt()
                kolla(run.valdRad() == fot.id, "efter dubbelklick ska kroppens rad synas, är \(run.valdRad() ?? "nil")")
                kolla(run.utfallda == ["fotter", UnderObjekt.gruppNyckel("fotter", ["A"]), UnderObjekt.gruppNyckel("fotter", ["A", "B"])],
                      "dubbelklick fäller ut delen och grupperna ner till kroppen")
            },
            .gor { run.utfallda = []; run.traff = nil; run.selectedPart = "insats" }, .vanta(0.3), .gor {
                kolla(run.valdRad() == "lada", "underdel under hopfälld låda: lådans rad ska markeras, är \(run.valdRad() ?? "nil")")
                run.fallUtTillValt()
                kolla(run.valdRad() == "insats", "efter utfällning ska insatsens rad markeras")
            },
            .gor { run.utfallda = []; run.traff = nil; run.selectedPart = nil }, .vanta(0.3),
        ]),

        s("Klick i objektträdet markerar i modellen; dubbelklick i modellen fäller ut trädet", [
            .gor { run.utfallda = ["fotter"]; run.selectedPart = nil; run.traff = nil; run.tool = .valj }, .vanta(0.3), .gor {
                guard let fot = vy()?.1.leaves.values.filter({ $0.del == "fotter" && $0.multi }).sorted(by: { $0.id < $1.id }).last
                else { kolla(false, "ingen fot"); return }
                run.selectPart(fot.id)
            }, .vanta(0.4), .gor {
                guard let (_, c) = vy(), let fot = c.leaves.values.filter({ $0.del == "fotter" && $0.multi }).sorted(by: { $0.id < $1.id }).last else { return }
                kolla(run.traff?.objekt == fot.id, "kroppens rad ska välja kroppen, traff är \(String(describing: run.traff?.objekt))")
                kolla(run.valdRad() == fot.id, "kroppens rad ska vara markerad i trädet, är \(run.valdRad() ?? "nil")")
                kolla((fot.mat.emission.contents as? NSColor) != NSColor.black, "kroppen ska lysa upp i modellen")
                kolla(c.leaves.values.filter { $0.del == "fotter" && $0.id != fot.id }.allSatisfy { ($0.mat.emission.contents as? NSColor) == NSColor.black },
                      "bara den valda kroppen ska lysa upp")
                kolla(run.info?.rubrik.hasPrefix(run.kroppNamn("fotter", fot.id) ?? "?") == true, "infoboxen ska gälla kroppen")
                run.selectPart("fotter")
            }, .vanta(0.4), .gor {
                kolla(run.traff?.del == "fotter" && run.traff?.objekt == nil && run.valdRad() == "fotter", "delens rad ska välja hela delen")
                run.selectPart("fotter")
            }, .vanta(0.4), .gor {
                kolla(run.traff == nil && run.valdRad() == nil, "samma rad igen ska avmarkera")
                run.utfallda = []; run.hidden = ["lada", "lock", "insats"]   // fötterna syns inte annars bakom lådan
            }, .vanta(0.4), .gor {
                guard let (_, c) = vy(), let fot = c.leaves.values.first(where: { $0.del == "fotter" && $0.multi }) else { return }
                let (a, b) = fot.node.boundingBox
                let w = fot.node.convertPosition(SCNVector3((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2), to: nil)
                let p = proj(V3(Float(w.x), Float(w.y), Float(w.z)))
                kolla(c.dubbelklick(NSPoint(x: p.x, y: p.y)), "dubbelklick på en kropp ska tas om hand")
                kolla(run.traff?.objekt != nil && run.utfallda.contains("fotter"), "dubbelklick ska välja kroppen och fälla ut delen")
                kolla(run.valdRad() == run.traff?.objekt, "kroppens rad ska vara markerad, är \(run.valdRad() ?? "nil")")
            },
            .gor { run.utfallda = []; run.traff = nil; run.selectedPart = nil; run.hidden = [] }, .vanta(0.3),
        ]),

        s("Måtthandtag bara i Mät-läget", [
            .gor {
                // testlådan har inga måttlinjer: ge lådans bredd en (återställs sist)
                let j = #"{"parametrar":[{"namn":"Låda: bredd","varde":40,"enhet":"mm","grupp":"Låda"}],"mattlinjer":[{"namn":"Låda: bredd","fran":[0,-20,10],"till":[0,20,10],"del":"lada"}]}"#
                sparadCad = run.cad
                run.cad = try? JSONDecoder().decode(CadInfo.self, from: Data(j.utf8))
                run.tool = .valj; run.selectedPart = "lada"
            }, .vanta(0.5), .gor {
                kolla(vy()?.1.beraknaHandtag().isEmpty == true, "Välj ska inte visa måtthandtag")
            },
            .gor { run.tool = .mat }, .vanta(0.5), .gor {
                kolla(vy()?.1.beraknaHandtag().isEmpty == false, "Mät ska visa den valda delens måtthandtag")
            },
            .gor { run.selectedPart = nil }, .vanta(0.5), .gor {
                kolla(vy()?.1.beraknaHandtag().isEmpty == true, "utan vald del ska Mät inte visa några handtag")
            },
            .gor { run.selectedPart = nil; run.tool = .valj; run.cad = sparadCad }, .vanta(0.3),
        ]),

        s("Chattens plats anger kroppens eget namn först", [
            .gor { run.utfallda = []; run.traff = nil; run.pick = nil }, .vanta(0.3), .gor {
                guard let (_, c) = vy(), let fot = c.leaves.values.first(where: { $0.del == "fotter" && $0.multi }),
                      let original = run.underObjekt["fotter"] else { kolla(false, "ingen fot"); return }
                defer { run.underObjekt["fotter"] = original; run.traff = nil }
                c.selectObject(fot, pos: fot.center)
                let eget = original.first { $0.id == fot.id }?.namn ?? "?"
                kolla(run.chatAnchor?.text == eget, "etiketten ska vara kroppens namn \(eget), är \(run.chatAnchor?.text ?? "nil")")
                kolla(run.chatAnchor?.point.target == eget, "platsen till Claude ska ha kroppens namn")
                kolla(run.info?.rubrik.hasPrefix(eget + " · ") == true, "infoboxen ska börja med kroppens namn, är \(run.info?.rubrik ?? "nil")")
                // samma komponent i två grupper: gruppen där de skiljer sig läggs till
                var subs = original
                for i in subs.indices { subs[i] = UnderObjekt(id: subs[i].id, del: subs[i].del, namn: "Tallrik", ytor: subs[i].ytor,
                                                              grupp: ["paket:\(i + 1)", "Variant B"]) }
                run.underObjekt["fotter"] = subs
                let i = subs.firstIndex { $0.id == fot.id } ?? 0
                kolla(run.kroppNamn("fotter", fot.id) == "Tallrik – paket:\(i + 1)", "lika namn ska skiljas åt med gruppen, är \(run.kroppNamn("fotter", fot.id) ?? "nil")")
                kolla(run.platsNamn("lada", nil) == run.parts.first { $0.id == "lada" }?.namn, "en del med en kropp ska heta som delen")
            },
        ]),

        s("Sprängvy håller ihop hopfällda delar", [
            .gor { run.explode = 1 }, .vanta(0.8), .gor {
                guard let (_, c) = vy() else { return }
                let f = c.leaves.values.filter { $0.del == "fotter" }.map { $0.node.simdPosition }
                kolla(f.count == 4 && f.allSatisfy { simd_length($0 - f[0]) < 0.01 }, "hopfällda fötter ska flyttas som en enhet")
                kolla(simd_length(f[0]) > 1, "fötterna ska flyttas isär från mitten")
                let l = c.partNodes["lada"]?.simdPosition ?? .zero, i = c.partNodes["insats"]?.simdPosition ?? .one
                kolla(simd_length(l - i) < 0.01, "insatsen ska följa lådan när lådan är hopfälld")
            },
            .gor { run.utfallda = ["fotter", "lada"] }, .vanta(0.8), .gor {
                guard let (_, c) = vy() else { return }
                let f = c.leaves.values.filter { $0.del == "fotter" }.map { $0.node.simdPosition }
                kolla(f.contains { simd_length($0 - f[0]) > 1 }, "utfällda fötter ska dras isär var för sig")
                let l = c.partNodes["lada"]?.simdPosition ?? .zero, i = c.partNodes["insats"]?.simdPosition ?? .zero
                kolla(simd_length(l - i) > 1, "utfälld låda: insatsen ska sprängas för sig")
            },
            .gor { run.hidden = ["lada"] }, .vanta(0.4), .gor {
                kolla(vy()?.1.partNodes["insats"]?.isHidden == true, "döljs lådan ska insatsen också döljas")
            },
            .gor { run.hidden = []; run.explode = 0 }, .vanta(0.8), .gor {
                kolla(vy()?.1.partNodes["lada"].map { simd_length($0.simdPosition) < 0.01 } == true, "explode 0 ska lägga ihop delarna")
            },
        ]),

        s("Sprängvy drar isär staplade delar bara längs sin axel", [
            .gor {
                typealias G = [String: (V3, V3)]
                func b(_ x: Float, _ y: Float, _ z0: Float, _ z1: Float, _ r: Float = 10) -> (V3, V3) { (V3(x - r, y - r, z0), V3(x + r, y + r, z1)) }
                // fjäderben: lodrätt, lite sidoförskjutet, en stång genom fjädern (samma mitt)
                let ben: G = ["fot": b(0, 0, 0, 10), "fjader": b(0.5, 0, 10, 60, 15), "stang": b(0, 0.3, 10, 60, 3), "topp": b(0, 0, 60, 70)]
                if let s = ModelView.Coordinator.stapel(ben, storlek: 40) {
                    kolla(s.axel == V3(0, 0, 1), "fjäderbenet ska sprängas längs Z, är \(s.axel)")
                    kolla(s.steg["fot"]! < s.steg["fjader"]! && s.steg["fjader"]! != s.steg["stang"]! && s.steg["topp"]! > s.steg["stang"]!,
                          "delarna ska få var sitt steg i höjdordning, är \(s.steg)")
                } else { kolla(false, "fjäderbenet ska ses som en stapel") }
                // liggande axel med lager: längs X
                let axel: G = ["l1": (V3(0, -5, -5), V3(4, 5, 5)), "axel": (V3(0, -2, -2), V3(100, 2, 2)), "l2": (V3(96, -5, -5), V3(100, 5, 5))]
                kolla(ModelView.Coordinator.stapel(axel, storlek: 50)?.axel == V3(1, 0, 0), "liggande axel ska sprängas längs X")
                // fyra fötter i hörnen: ingen stapel
                let fotter: G = ["a": b(-40, -40, 0, 10, 5), "b": b(40, -40, 0, 10, 5), "c": b(-40, 40, 0, 10, 5), "d": b(40, 40, 0, 10, 5)]
                kolla(ModelView.Coordinator.stapel(fotter, storlek: 57) == nil, "utspridda delar ska sprängas från mitten")
            },
        ]),

        s("Radera del och ångra", [
            .gor {
                run.raderaDel("fotter")
                let skript = projekt.appendingPathComponent("cad/skript/20-fotter.py")
                kolla(!run.parts.contains { $0.id == "fotter" }, "fötterna ska försvinna ur listan")
                kolla(!finns(skript), "fötternas eget skript ska tas bort")
                let b = json(projekt.appendingPathComponent("cad/objekt.json"))["borttagna"] as? [String] ?? []
                kolla(b.contains("fotter"), "objekt.json ska ha fötterna under borttagna")
            },
            .vanta(0.3), .gor { run.undo() }, .vanta(0.5), .gor {
                kolla(finns(projekt.appendingPathComponent("cad/skript/20-fotter.py")), "ångra ska lägga tillbaka skriptet")
                kolla(run.parts.contains { $0.id == "fotter" }, "ångra ska ta tillbaka fötterna")
                kolla(run.borttagna.isEmpty, "ångra ska tömma borttagna")
            },
            .tills("ombygget efter ångra blir klart", 90) { !run.rebuilding },
            .gor {
                run.raderaDel("lock")
                kolla(finns(projekt.appendingPathComponent("cad/skript/10-lada.py")), "skript som gör fler delar ska ligga kvar")
                kolla(!run.parts.contains { $0.id == "lock" } && run.parts.contains { $0.id == "lada" }, "bara locket ska försvinna")
            },
        ]),

        s("Utskriftsinställningar sparas och går att ångra", [
            .gor {
                run.setUtskrift("lock", "wall_loops", "4")
                run.setUtskrift("lock", "filament.nozzle_temperature", "240")
                let d = (json(projekt.appendingPathComponent("cad/utskrift.json"))["delar"] as? [String: Any])?["lock"] as? [String: Any] ?? [:]
                kolla(d["wall_loops"] as? String == "4", "wall_loops ska sparas: \(d)")
                kolla((d["filament"] as? [String: String])?["nozzle_temperature"] == "240", "filament ska sparas nästlat: \(d)")
                run.loadUtskrift()
                kolla(run.utskrift["lock"]?["filament.nozzle_temperature"] == "240", "filament ska läsas tillbaka")
                kolla(run.utskriftOvriga("lock").contains { $0.0 == "filament.nozzle_temperature" }, "filament ska synas bland tilläggen")
                kolla(run.utskriftVarde("lada", "plast") == ("PETG", "skript"), "lådans plast ska komma från skriptet")
                kolla(Utskrift.mening("filament.nozzle_temperature", "240") == "munstycke 240 °C", "löptexten för temperatur")
                kolla(Utskrift.mening("reduce_crossing_wall", "1") == "undvik att korsa väggar: på", "löptexten för på/av")
            },
            .gor {
                run.setUtskrift("lock", "stodplast", "PLA")
                kolla(run.utskrift["lock"]?["stodplast"] == "PLA", "stödplasten ska sparas")
                kolla(!run.utskriftOvriga("lock").contains { $0.0 == "stodplast" }, "stödplasten har en egen rad, inte bland tilläggen")
            },
            .vanta(1.0), .gor { run.undo() }, .vanta(0.5), .gor {
                kolla(run.utskrift["lock"] == nil, "ångra ska ta bort lockets ändringar, är \(run.utskrift["lock"] ?? [:])")
            },
        ]),

        s("Byt namn på projekt", [
            .gor { run.bytNamnPaProjekt(projekt, till: "Omdöpt låda") },
            .tills("mappen byter namn", 10) { finns(projekt.deletingLastPathComponent().appendingPathComponent("Omdöpt låda")) },
            .vanta(0.5), .gor {
                let ny = projekt.deletingLastPathComponent().appendingPathComponent("Omdöpt låda")
                kolla(!finns(projekt), "den gamla mappen ska vara borta")
                kolla(json(ny.appendingPathComponent("projekt.json"))["namn"] as? String == "Omdöpt låda", "projekt.json ska få det nya namnet")
                kolla(run.output?.lastPathComponent == "Omdöpt låda", "det öppna projektet ska följa med, är \(run.output?.lastPathComponent ?? "-")")
            },
        ]),

        s("Historik är en flik", [.gor { UserDefaults.standard.set(0, forKey: "hogerflik"); run.visaHistorik = true }, .vanta(0.4), .gor {
            kolla(UserDefaults.standard.integer(forKey: "hogerflik") == 2, "⌘Y ska öppna historikfliken")
            kolla(!run.visaHistorik, "inget eget historikfönster ska öppnas")
        }]),

        s("Peka ger skrivfokus", [.gor {
            run.tool = .peka
            let f = run.skrivFokus
            run.pekaKlick(Runner.PickPoint(pos: [1, 2, 3], target: "lada"))
            kolla(run.skrivFokus == f + 1, "en ny punkt ska ge chattrutan fokus")
            kolla(run.pekpunkter.count == 1, "punkten ska läggas till")
            run.pekaKlick(Runner.PickPoint(pos: [1, 2, 3.5], target: "lada"))
            kolla(run.pekpunkter.isEmpty, "klick på samma punkt ska ta bort den")
            run.tool = .valj
        }]),

        s("Esc rensar Peka-punkter även med fokus i chattrutan", [
            .gor {
                win.makeKey(); run.tool = .peka
                run.pekaKlick(Runner.PickPoint(pos: [1, 2, 3], target: "lada"))
                run.pekaKlick(Runner.PickPoint(pos: [20, 2, 3], target: "lada"))
            }, .vanta(0.5), .gor {
                kolla(win.firstResponder is NSTextView, "chattrutan ska ha fokus efter klicket")
                kolla(run.pekpunkter.count == 2, "två punkter ska finnas")
                tangent(true, tecken: "\u{1b}", kod: 53)
            }, .vanta(0.2), .gor {
                kolla(run.pekpunkter.isEmpty, "Esc ska rensa punkterna, \(run.pekpunkter.count) kvar")
                // gamla nålar från skickade meddelanden (aktiv tråd) ska också bort, men meddelandena finnas kvar
                let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
                let svar: [[String: Any]] = [["fraga_id": "chatt", "fraga": "Chatt", "svar": "Här är det fel", "tid": f.string(from: Date().addingTimeInterval(-60)),
                                              "plats": [5, 5, 5], "fler": [["plats": [6, 6, 6]]]]]
                try? JSONSerialization.data(withJSONObject: ["svar": svar]).write(to: projekt.appendingPathComponent("cad/svar.json"))
                run.reloadCad()
            }, .tills("den gamla nålen syns i Peka", 3) { run.pins.filter { $0.typ == "pin" }.count == 2 }, .gor {
                tangent(true, tecken: "\u{1b}", kod: 53)
            }, .vanta(0.2), .gor {
                kolla(run.pins.isEmpty, "Esc ska ta bort de gamla nålarna, kvar: \(run.pins.count)")
                kolla(run.answers.contains { $0.svar == "Här är det fel" }, "meddelandet ska finnas kvar i chatten")
                run.pekaKlick(Runner.PickPoint(pos: [1, 2, 3], target: "lada"))
                kolla(run.pins.count == 1, "en ny punkt ska synas som vanligt")
                run.reloadCad()
                kolla(run.pins.count == 1, "de rensade nålarna ska inte komma tillbaka")
                run.pekpunkter = []; run.tool = .valj
            },
        ]),

        s("Håll mellanslag = prata", [
            .gor { win.makeKey(); run.tool = .rita; tangent(true, tecken: " ", kod: 49) }, .vanta(0.2),
            .gor { kolla(run.mikHall, "mellanslag nere i Rita ska starta mikrofonen") },
            .gor { tangent(false, tecken: " ", kod: 49) }, .vanta(0.2),
            .gor { kolla(!run.mikHall, "släppt mellanslag ska stoppa mikrofonen"); run.tool = .valj },
        ]),

        s("Chatten ser obesvarade meddelanden", [.gor {
            let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
            let tid = f.string(from: Date().addingTimeInterval(-600)), mott = f.string(from: Date().addingTimeInterval(-500))
            let cad = projekt.appendingPathComponent("cad")
            try? JSONSerialization.data(withJSONObject: ["svar": [["fraga_id": "meddelande", "fraga": "", "svar": "Hur högt är locket?", "tid": tid]]])
                .write(to: cad.appendingPathComponent("svar.json"))
            try? JSONSerialization.data(withJSONObject: ["status": "klar", "mottaget": mott, "meddelanden": [] as [Any]])
                .write(to: cad.appendingPathComponent("claude.json"))
            run.loadAnswers(); run.reloadCad()
        }, .vanta(0.5), .gor {
            let t = run.chatThreads(closedLocal: []).threads
            kolla(t.count == 1 && t.first?.status == .vantar, "meddelandet ska stå som Väntar på Claude: \(t.map { "\($0.title) \($0.status)" })")
        }]),

        s("Claude väntar på svar öppnar rätt tråd med fokus", [.gor {
            UserDefaults.standard.set(0, forKey: "hogerflik")
            let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
            let t1 = f.string(from: Date().addingTimeInterval(-900)), t2 = f.string(from: Date().addingTimeInterval(-800))
            let t3 = f.string(from: Date().addingTimeInterval(-700)), t4 = f.string(from: Date().addingTimeInterval(-600))
            let cad = projekt.appendingPathComponent("cad")
            try? JSONSerialization.data(withJSONObject: ["svar": [
                ["fraga_id": "meddelande", "fraga": "", "svar": "Gör locket tjockare", "tid": t1],
                ["fraga_id": "meddelande", "fraga": "", "svar": "Var ska kontakten sitta?", "tid": t3]]])
                .write(to: cad.appendingPathComponent("svar.json"))
            try? JSONSerialization.data(withJSONObject: ["status": "fraga", "status_text": "Väntar på dig", "mottaget": t4, "meddelanden": [
                ["tid": t2, "text": "Klart, 3 mm.", "svar_pa": t1],
                ["tid": t4, "text": "Vilken sida vill du ha kontakten på?", "svar_pa": t3]]])
                .write(to: cad.appendingPathComponent("claude.json"))
            run.loadAnswers(); run.reloadCad()
        }, .vanta(0.5), .gor {
            win.makeKey()
            let id = run.oppnaClaudesTrad()
            kolla(id == Scenarier.tidFor(projekt, "Var ska kontakten sitta?"), "tråden där Claude senast skrev ska öppnas, fick \(id ?? "-")")
            let th = run.chatThreads(closedLocal: []).threads.first { $0.id == id }
            kolla(th?.status == .fraga, "den öppnade tråden ska visas som aktiv fråga, är \(String(describing: th?.status))")
        }, .vanta(0.8), .gor {
            kolla(win.firstResponder is NSTextView, "trådens svarsfält ska ha fokus, har \(String(describing: win.firstResponder))")
            kolla(!run.fokusTradVantar, "fokusbegäran ska vara förbrukad")
            if let th = run.chatThreads(closedLocal: []).threads.first(where: { $0.id == run.fokusTrad }) {
                run.chatSend(thread: th, text: "Vänster sida")
            }
            kolla(run.fokusTrad == nil, "när du svarat ska tråden följa vanliga regler igen")
        }]),

        s("Ändrat mått byggs om", [
            .gor { run.setParam("Låda: längd", "70") },
            .tills("ombygget startar", 10) { run.rebuilding }, .tills("ombygget blir klart", 120) { !run.rebuilding }, .vanta(1),
            .gor {
                let v = run.cad?.parametrar?.first { $0.namn == "Låda: längd" }?.varde
                kolla(v == 70, "Låda: längd ska vara 70 efter ombygget, är \(v.map { "\($0)" } ?? "-")")
                kolla(run.buildError == nil, "bygget ska gå utan fel: \(run.buildError ?? "")")
            },
        ]),

        s("Meddelanden går via motorn och tappar inget", [.gor {
            let cad = projekt.appendingPathComponent("cad")
            try? JSONSerialization.data(withJSONObject: ["svar": [
                ["fraga_id": "meddelande", "fraga": "", "svar": "Gammalt", "tid": "2026-11-20T10:00:00+01:00", "framtida_falt": 1],
                ["fraga_id": "meddelande", "fraga": "", "svar": "Trasig post", "tid": "2026-11-20T10:01:00+01:00", "yta": "inte ett tal"]],
                "egen_nyckel": true]).write(to: cad.appendingPathComponent("svar.json"))
            run.loadAnswers()
            kolla(run.answers.count == 1, "en trasig post ska hoppas över, inte tömma samtalet: \(run.answers.count) poster")
            run.send(questionID: "meddelande", question: "", text: "Ett", attachment: nil)
            run.send(questionID: "meddelande", question: "", text: "Två", attachment: nil)
            let rot = json(cad.appendingPathComponent("svar.json"))
            let poster = rot["svar"] as? [[String: Any]] ?? []
            kolla(poster.count == 4, "alla poster ska finnas kvar (2 gamla + 2 nya): \(poster.count)")
            kolla(rot["egen_nyckel"] as? Bool == true && (poster.first?["framtida_falt"] as? Int) == 1, "okända fält ska bevaras")
            let tider = poster.compactMap { $0["tid"] as? String }
            kolla(Set(tider).count == tider.count, "tiderna ska vara unika: \(tider)")
            kolla(run.answers.count == 3, "appen ska visa 3 läsbara meddelanden: \(run.answers.count)")
            kolla((try? Motor.delad.anrop("GET", "/v1/halsa"))?["ok"] as? Bool == true, "motorn ska svara (annars gick testet via reserven)")
        }]),

        s("Tråd som Claude arbetar med visas inte som klar", [.gor {
            let cad = projekt.appendingPathComponent("cad")
            let t1 = isoText(Date().addingTimeInterval(-60))
            try? JSONSerialization.data(withJSONObject: ["svar": [["fraga_id": "meddelande", "fraga": "", "svar": "Gör hål i locket", "tid": t1]]])
                .write(to: cad.appendingPathComponent("svar.json"))
            try? JSONSerialization.data(withJSONObject: ["status": "arbetar", "mottaget": t1, "meddelanden": [] as [Any],
                                                         "tradar": [t1: ["status": "arbetar", "titel": "Hål"]]])
                .write(to: cad.appendingPathComponent("claude.json"))
            var geo = json(cad.appendingPathComponent("geometri.json")); geo["last_svar"] = t1
            try? JSONSerialization.data(withJSONObject: geo).write(to: cad.appendingPathComponent("geometri.json"))
            run.loadAnswers(); run.reloadCad()
        }, .vanta(0.3), .gor {
            let th = run.chatThreads(closedLocal: []).threads.first
            kolla(th?.status == .arbetar, "läst men obesvarad tråd med status arbetar ska visas som arbetar: \(String(describing: th?.status))")
        }]),

        s("Objektpanelens höjd går att dra", [.gor {
            kolla(HojdHandtag.ny(start: 300, drag: 120) == 420, "dra nedåt ska göra panelen högre")
            kolla(HojdHandtag.ny(start: 300, drag: -500) == 80, "panelen ska inte bli lägre än 80 punkter")
            kolla(HojdHandtag.ny(start: 1300, drag: 500) == 1400, "panelen ska inte bli högre än 1400 punkter")
            kolla(HojdHandtag.standard == 420, "standardhöjden ska vara densamma som förut (420)")
        }]),

        s("Testinstansen ser bara sina egna projekt", [.gor {
            run.refreshScans()
            let hem = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
            let skyddade = ["Downloads", "Desktop", "Documents"].map { hem + "/" + $0 + "/" }
            let riktiga = run.scans.map(\.id.standardizedFileURL.path).filter { p in skyddade.contains { p.hasPrefix($0) } }
            kolla(!run.scans.isEmpty, "testprojektet ska finnas i listan")
            kolla(riktiga.isEmpty, "användarens riktiga skanningar (Hämtade filer, Skrivbord, Dokument) ska inte visas: \(riktiga)")
        }]),

        s("Obesvarade trådar jämförs som tidpunkter (millisekunder, tidszon)", [.gor {
            let cad = projekt.appendingPathComponent("cad")
            // två väntande trådar: den äldre har millisekunder och +02:00, den nyare +01:00 – som text sorteras de fel
            let gammal = "2026-11-20T10:00:00.250+02:00", ny = "2026-11-20T09:30:00+01:00"
            try? JSONSerialization.data(withJSONObject: ["svar": [
                ["fraga_id": "meddelande", "fraga": "", "svar": "Nyare fråga", "tid": ny],
                ["fraga_id": "meddelande", "fraga": "", "svar": "Äldre fråga", "tid": gammal]]])
                .write(to: cad.appendingPathComponent("svar.json"))
            try? JSONSerialization.data(withJSONObject: ["status": "väntar", "meddelanden": [] as [Any]])
                .write(to: cad.appendingPathComponent("claude.json"))
            run.loadAnswers(); run.reloadCad()
        }, .vanta(0.3), .gor {
            let aktiva = run.chatThreads(closedLocal: []).threads
            let o = obesvaradeTradar(aktiva)
            kolla(o.count == 2 && o.first?.lastTid == "2026-11-20T10:00:00.250+02:00", "äldsta obesvarade tråden ska komma först: \(o.map(\.lastTid))")
            kolla(tystaTradar(aktiva).count == 2, "tider med millisekunder ska ge varningen \"lyssnar Claude?\" efter 3 min")
            kolla(tystaTradar(aktiva, nu: tidDatum("2026-11-20T10:01:00+02:00")!).isEmpty, "efter 1 min ska ingen tråd räknas som tyst")
        }]),

        s("Måttinmatning tolkar minus, komma och grader", [.gor {
            kolla(Runner.tolkaTal("\u{2212}12,5") == -12.5, "−12,5 ska bli −12,5")
            kolla(Runner.tolkaTal("22,5°", enhet: "°") == 22.5, "22,5° ska bli 22,5")
            kolla(Runner.tolkaTal("12.5 mm", enhet: "mm") == 12.5, "12.5 mm ska bli 12,5")
            kolla(Runner.tolkaTal("M3") == nil && Runner.tolkaTal("2 x 4") == nil, "text som inte är ett tal ska avvisas")
            kolla(ParamStyle.format(22.5, unit: "°") == "22,5", "22,5° ska visas 22,5, inte \(ParamStyle.format(22.5, unit: "°"))")
            kolla(ParamStyle.format(0.125, unit: "mm") == "0,125" && ParamStyle.format(12.5, unit: "mm") == "12,50", "mm-visning")
        }]),

        s("Kommentarer från delning: trasig post hoppar över, inget till Claude", [.gor {
            let cad = projekt.appendingPathComponent("cad")
            svarFore = try? Data(contentsOf: cad.appendingPathComponent("svar.json"))
            tradarFore = run.chatThreads(closedLocal: []).threads.count
            try? JSONSerialization.data(withJSONObject: ["kommentarer": [
                ["id": "k1", "tid": "2026-11-24T10:00:00.000+01:00", "text": "Hålet i locket är för litet", "punkt": [1.0, 2.0, 3.0],
                 "del": "lock", "kropp": 0, "delning": "D1", "fran": "Anna", "mottagen": "2026-11-24T11:00:00.000+01:00"],
                ["id": "k2", "tid": "2026-11-24T10:05:00.000+01:00", "text": 42, "delning": "D1"],          // trasig: text är inte text
                "skräp",                                                                                      // trasig: ingen post
                ["id": "k3", "tid": "2026-11-24T10:10:00.000+01:00", "text": "Snygg låda", "punkt": ["a", 2, 3],  // punkten kan inte läsas
                 "del": "lada", "delning": "D1", "fran": "Bo"],
                ["id": "k4", "text": "Utan tid och plats", "delning": "D2", "framtida_falt": true]]])
                .write(to: cad.appendingPathComponent("kommentarer.json"))
            kommentarerKlara = false
            run.laddaKommentarer { kommentarerKlara = true }
        }, .tills("kommentarerna lästa", 20) { kommentarerKlara }, .gor {
            kolla(Runner.kommentarerFranFil(projekt).count == 3, "reserven (filen direkt) ska läsa 3 av 5 poster: \(Runner.kommentarerFranFil(projekt).count)")
            let k = run.delKommentarer
            kolla(k.count == 3, "3 läsbara kommentarer ska visas, inte \(k.count): \(k.map(\.text))")
            kolla(Set(k.map(\.text)) == ["Hålet i locket är för litet", "Snygg låda", "Utan tid och plats"], "fel kommentarer: \(k.map(\.text))")
            kolla(k.first { $0.kid == "k3" }?.punkt == nil, "en oläslig punkt ska bli ingen punkt, inte en trasig")
            kolla(k.first?.kid == "k3", "nyaste först: \(k.map { $0.kid ?? "-" })")
            guard let k1 = k.first(where: { $0.kid == "k1" }) else { kolla(false, "k1 saknas"); return }
            run.visaKommentar(k1)
            kolla(run.kommentarNal == k1.id, "klick ska visa kommentarens nål")
            kolla(run.selectedPart == "lock", "klick ska välja delen: \(run.selectedPart ?? "ingen")")
            kolla(run.kommentarMarks.first?.pos == [1, 2, 3] && run.kommentarMarks.count == 1, "nålen ska stå i kommentarens punkt: \(run.kommentarMarks)")
            kolla(run.pekpunkter.isEmpty, "kommentarens nål ska inte bli en pekpunkt (som följer med nästa meddelande till Claude)")
        }, .vanta(0.8), .gor {
            let cad = projekt.appendingPathComponent("cad")
            let texter = ["Hålet i locket är för litet", "Snygg låda", "Utan tid och plats"]
            let tradar = run.chatThreads(closedLocal: []).threads
            kolla(tradar.count == tradarFore, "kommentarer ska inte bli chattrådar: \(tradarFore) → \(tradar.count)")
            kolla(!tradar.contains { th in th.entries.contains { e in texter.contains { e.text.contains($0) } } }, "kommentarer ska inte finnas i chatten")
            kolla(!run.answers.contains { a in texter.contains { a.svar.contains($0) } }, "kommentarer ska inte finnas bland svaren")
            kolla((try? Data(contentsOf: cad.appendingPathComponent("svar.json"))) == svarFore, "svar.json ska vara orörd")
            run.visaKommentar(run.delKommentarer.first { $0.kid == "k1" }!)
            kolla(run.kommentarNal == nil && run.kommentarMarks.isEmpty, "klick igen ska ta bort nålen")
        }]),

        s("Dela modell: Skapa länk ger en delning (hoppar över utan motoranropen)", [.gor {
            delaSvar = nil; delaHoppa = false; delaLista = nil
            run.skapaDelning(med: [], fran: "Testare") { delaSvar = $0 }
        }, .tills("svar från motorn på /v1/dela", 90) { delaSvar != nil }, .gor {
            switch delaSvar! {
            case .failure(let e) where Runner.felText(e).contains("okänt anrop"):
                delaHoppa = true
                print("    (hoppar över: motorn har inte /v1/dela än – \(Runner.felText(e)))")
            case .failure(let e):
                kolla(false, "Skapa länk misslyckades: \(Runner.felText(e))")
                delaHoppa = true
            case .success(let d):
                kolla(!d.id.isEmpty, "delningen ska ha ett id")
                kolla(d.kopieras?.contains("#d=\(d.id)&k=") == true, "länken ska innehålla id och nyckel: \(d.kopieras ?? "-")")
                kolla(d.baraLokal, "utan inställningar finns ingen publiceringsplats – bara den lokala länken: \(d.lank ?? "-")")
                kolla(d.lokalLank?.hasPrefix("http://127.0.0.1:") == true, "lokal_lank ska gå till motorn: \(d.lokalLank ?? "-")")
                kolla(finns(TMP.appendingPathComponent("delat/d/\(d.id).skd")), "paketet ska ligga i testets delat-mapp (inte i Skanna-hemmet)")
                run.hamtaDelningar { delaLista = $0 }
            }
        }, .tills("projektets delningar", 20) { delaHoppa || delaLista != nil }, .gor {
            guard !delaHoppa, case .success(let d)? = delaSvar else { return }
            let lista = (try? delaLista?.get()) ?? []
            kolla(lista.contains { $0.id == d.id && !$0.aterkallad && $0.med.isEmpty }, "delningen ska finnas i listan: \(lista.map(\.id))")
            kolla(run.harDelningar, "cad/delningar.json ska finnas")
            kolla(lista.first { $0.id == d.id }?.uppdaterad == nil, "en ny delning är inte uppdaterad")
            delaLista = nil
            run.uppdateraDelning(d.id) { r in
                if case .failure(let e) = r { kolla(false, "Uppdatera misslyckades: \(Runner.felText(e))") }
                run.hamtaDelningar { delaLista = $0 }
            }
        }, .tills("uppdatera delningen", 30) { delaHoppa || delaLista != nil }, .gor {
            guard !delaHoppa, case .success(let d)? = delaSvar else { return }
            let lista = (try? delaLista?.get()) ?? []
            kolla(lista.count { $0.id == d.id } == 1 && lista.first { $0.id == d.id }?.uppdaterad != nil,
                  "Uppdatera ska behålla delningen (samma id) och märka den uppdaterad")
            kolla(finns(TMP.appendingPathComponent("delat/d/\(d.id).skd")), "paketet ska finnas kvar under samma id")
            delaLista = nil
            run.aterkallaDelning(d.id) { _ in run.hamtaDelningar { delaLista = $0 } }
        }, .tills("sluta dela", 20) { delaHoppa || delaLista != nil }, .gor {
            guard !delaHoppa, case .success(let d)? = delaSvar else { return }
            let lista = (try? delaLista?.get()) ?? []
            kolla(lista.first { $0.id == d.id }?.aterkallad == true, "delningen ska vara återkallad")
            kolla(!finns(TMP.appendingPathComponent("delat/d/\(d.id).skd")), "paketet ska vara borttaget")
            kolla(run.answers.isEmpty || !run.answers.contains { $0.svar.contains(d.id) }, "delningen ska inte skrivas i svar.json")
        }]),

        s("Projekt ▸ Patentfigurer …: rutan öppnas utan att rita, siffror och benämningar går att ändra, sedan rita", [
            .gor { run.patentLage = nil; run.patentRader = []; run.oppnaPatent() },
            .tills("listan inläst", 20) { !run.patentRader.isEmpty }, .gor {
                let pdf = projekt.appendingPathComponent("cad/patentfigurer.pdf")
                kolla(run.visaPatent, "rutan ska öppnas")
                kolla(run.patentLage == nil && !finns(pdf), "att öppna rutan ska inte rita något")
                kolla(run.patentRader.first?.siffra == "10", "listan ska börja på 10: \(run.patentRader)")
                kolla(run.patentRader.allSatisfy { !$0.benamning.isEmpty }, "varje siffra ska ha en benämning: \(run.patentRader)")
                guard var r = run.patentRader.first else { return }
                r.siffra = "30a"; r.benamning = "bärande låda"
                run.sparaPatentRad(r)
                let fil = json(projekt.appendingPathComponent("cad/patent.json"))
                kolla((fil["siffror"] as? [String: String])?[r.id] == "30a", "ändrad siffra ska sparas i patent.json: \(fil)")
                kolla((fil["benamningar"] as? [String: String])?[r.id] == "bärande låda", "ändrad benämning ska sparas: \(fil)")
                kolla(run.patentForteckning.contains("30a\tbärande låda"), "förteckningen ska ha den nya raden: \(run.patentForteckning)")
                run.patentfigurer()
            },
            .tills("figurerna ritade", 90) { if case .kor = run.patentLage { return false }; return run.patentLage != nil }, .gor {
                let cad = projekt.appendingPathComponent("cad")
                guard case .klar = run.patentLage else { kolla(false, "patent.py ska lyckas: \(String(describing: run.patentLage))"); return }
                kolla((try? Data(contentsOf: cad.appendingPathComponent("patentfigurer.pdf")))?.starts(with: Array("%PDF".utf8)) == true, "PDF:en ska finnas")
                let txt = (try? String(contentsOf: cad.appendingPathComponent("patentfigurer-hanvisningar.txt"), encoding: .utf8)) ?? ""
                kolla(txt.contains("30a\tbärande låda"), "förteckningen ska skrivas bredvid PDF:en med den ändrade raden: \(txt)")
                kolla(run.patentRader.contains { $0.siffra == "30a" }, "ritningen ska inte skriva över ändrade siffror: \(run.patentRader)")
                run.visaPatent = false; run.patentLage = nil
            }]),

        Scenario(namn: "Vykubens sidor", steg: [.gor {
            kolla(ModelView.Coordinator.cubeMaterials(1).count == 6 && ModelView.Coordinator.cubeMaterials(-1).count == 6, "kuben ska ha sex sidor")
        }]),
    ] }
}
