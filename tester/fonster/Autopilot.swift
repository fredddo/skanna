// Fönstertestet (tester/testa.sh steg 6): hela appen med sitt riktiga fönster (Window-scenen i SkannaApp.swift), utanför
// skärmen. Testriggen i tester/ui har ett eget fönster, och fel som beror på hur appens fönster räknar ut sin storlek syns
// inte där. testa.sh lägger in anropet av autopilot(run) i en kopia av SkannaApp.swift; i den vanliga appen finns det inte.
//
// Regression: ett objektträd som nådde sin maxhöjd gjorde 3D-vyn högre, då växte trädets maxhöjd … tills AppKit avbröt
// layouten med ett undantag och appen kraschade (när trädet fälldes ut eller man dubbelklickade i modellen).
import AppKit
import SceneKit

private var startad = false

func autopilot(_ run: Runner) {
    guard !startad else { return }
    startad = true
    let w = NSApp.windows.first { $0.identifier?.rawValue.contains("huvud") ?? false } ?? NSApp.windows[0]
    let hojder: [CGFloat] = [949, 948, 901, 860, 820]
    func flytta(_ h: CGFloat) { w.setFrame(NSRect(x: -5000, y: 0, width: 1512, height: h), display: true) }
    func scn(_ v: NSView) -> SCNView? {
        if let s = v as? SCNView, s.delegate is ModelView.Coordinator { return s }
        for c in v.subviews { if let s = scn(c) { return s } }
        return nil
    }
    func klar(_ fel: String?) -> Never {
        print(fel.map { "FEL: \($0)" } ?? "KLAR")
        fflush(stdout)
        exit(fel == nil ? 0 : 1)
    }
    flytta(hojder[0])
    run.select(URL(fileURLWithPath: ProcessInfo.processInfo.environment["SKANNA_TESTPROJEKT"]!))
    var n = 0, vantat = 0, fore: CGFloat = 0
    func steg() {
        guard let v = w.contentView.flatMap(scn), let c = v.delegate as? ModelView.Coordinator, c.leaves.count >= 7 else {
            vantat += 1
            if vantat > 60 { klar("projektet laddades inte") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { steg() }
            return
        }
        guard n < hojder.count * 3 else { klar(nil) }
        switch n % 3 {
        case 0:     // kort träd
            run.utfallda = []; run.traff = nil; run.selectedPart = nil; run.snittvyer = []
            flytta(hojder[n / 3])
        case 1:     // dubbelklick i modellen fäller ut trädet
            fore = v.frame.height
            let fot = c.leaves.values.filter { $0.del == "fotter" && $0.multi }.sorted { $0.id < $1.id }[0]
            let mall = run.underObjekt["fotter"]![0]
            run.underObjekt["fotter"]! += (0..<60).map { i in UnderObjekt(id: "extra\(i)", del: mall.del, namn: mall.namn, ytor: mall.ytor, grupp: mall.grupp) }
            c.selectObject(fot, pos: fot.center)
            run.fallUtTillValt()
        default:
            if !run.utfallda.contains("fotter") { klar("trädet fälldes inte ut") }
            if abs(v.frame.height - fore) > 0.6 { klar("3D-vyn ändrade höjd av trädet: \(fore) → \(v.frame.height)") }
            run.underObjekt["fotter"]!.removeAll { $0.id.hasPrefix("extra") }
        }
        n += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { steg() }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { steg() }
}
