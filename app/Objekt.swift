// Objektträdets eget tillstånd per projekt (cad/objekt.json): vilka lager som är släckta, ordningen och användarens namn.
// Sparas när det ändras och läses när projektet öppnas – också efter att Claude byggt om något.
import Foundation

struct ObjektVisning: Codable {
    var dolda: [String] = []
    var ordning: [String] = []
    var namn: [String: String] = [:]
    var borttagna: [String]? = nil        // raderade delar (Radera i objektträdet): visas inte, skrivs inte ut
    var beskrivningar: [String: String]? = nil   // användarens beskrivning av delar (infoboxen), går före Claudes
    var foraldrar: [String: String]? = nil       // användarens placering i trädet: del → förälder ("" = översta nivån)
}

extension Runner {
    private var objektURL: URL? { cadFolder?.appendingPathComponent("objekt.json") }

    func loadObjektVisning() -> ObjektVisning {
        objektURL.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(ObjektVisning.self, from: $0) } ?? ObjektVisning()
    }

    func saveObjektVisning() {
        guard let u = objektURL, FileManager.default.fileExists(atPath: u.deletingLastPathComponent().path) else { return }
        let v = ObjektVisning(dolda: hidden.sorted(), ordning: objektOrdning, namn: egnaNamn,
                              borttagna: borttagna.isEmpty ? nil : borttagna.sorted(),
                              beskrivningar: egnaBeskrivningar.isEmpty ? nil : egnaBeskrivningar,
                              foraldrar: egnaForaldrar.isEmpty ? nil : egnaForaldrar)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let d = try? enc.encode(v), d != (try? Data(contentsOf: u)) { try? d.write(to: u, options: .atomic) }
    }

    /// Delarna med användarens namn och i användarens ordning (nya delar sist, i Claudes ordning).
    func applyObjekt(_ list: [PartInfo]) -> [PartInfo] {
        let rank = Dictionary(objektOrdning.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = Set(list.map(\.id))
        // användarens placering: bara om föräldern finns och det inte blir en ring (a under b under a)
        let claude = { (p: PartInfo) -> String? in p.claudeForalder.map { $0.isEmpty ? nil : $0 } ?? p.foralder }
        var forald = Dictionary(list.map { ($0.id, claude($0)) }, uniquingKeysWith: { a, _ in a })
        for (id, f) in egnaForaldrar where ids.contains(id) {
            let ny: String? = f.isEmpty ? nil : f
            if let ny, !ids.contains(ny) { continue }
            let fore = forald[id] ?? nil
            forald[id] = ny
            if Runner.arRing(id, forald) { forald[id] = fore }
        }
        return list.filter { !borttagna.contains($0.id) }.enumerated().map { (i, p) -> (Int, PartInfo) in
            var q = p
            q.claudeForalder = claude(p) ?? ""
            q.foralder = forald[p.id] ?? nil
            if let n = egnaNamn[p.id], !n.isEmpty { q.namn = n }
            q.claudeBeskrivning = p.beskrivning
            if let b = egnaBeskrivningar[p.id], !b.isEmpty { q.beskrivning = b }
            return (rank[p.id] ?? (100_000 + i), q)
        }.sorted { $0.0 < $1.0 }.map(\.1)
    }

    func renamePart(_ id: String, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let old = parts.first { $0.id == id }?.namn ?? id
        guard n != old else { return }
        if n.isEmpty { egnaNamn[id] = nil } else { egnaNamn[id] = n }
        historikNotera("Bytte namn: \(old) → \(n.isEmpty ? "Claudes namn" : n)")
        saveObjektVisning()
        reloadCad()
        send(questionID: "parameter", question: "Namn", text: "Bytte namn på delen \(id): \(old) → \(n.isEmpty ? "(Claudes namn)" : n) (i appen)", attachment: nil)
        reloadCad()
    }

    /// Användarens beskrivning av en del (infoboxen). Tom text eller Claudes egen text tar bort den egna.
    func sattBeskrivning(_ id: String, _ text: String) {
        guard let p = parts.first(where: { $0.id == id }) else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let ny: String? = t.isEmpty || t == p.claudeBeskrivning?.trimmingCharacters(in: .whitespacesAndNewlines) ? nil : t
        guard ny != egnaBeskrivningar[id] else { return }
        egnaBeskrivningar[id] = ny
        historikNotera(ny == nil ? "Tillbaka till Claudes beskrivning av \(p.namn)" : "Ändrade beskrivningen av \(p.namn)")
        saveObjektVisning()
        reloadCad()
        send(questionID: "parameter", question: "Beskrivning",
             text: ny.map { "Ändrade beskrivningen av delen \(id) (i appen) till:\n\($0)" } ?? "Tog bort min egen beskrivning av delen \(id) – din gäller igen (i appen)",
             attachment: nil)
    }

    /// Radera en del: den försvinner direkt (cad/objekt.json "borttagna"), och gör dess del-skript bara den delen läggs
    /// skriptet undan, så att den inte kommer tillbaka vid nästa bygge. Går att ångra (⌘Z); Claude får veta.
    func raderaDel(_ id: String) {
        guard let p = parts.first(where: { $0.id == id }) else { return }
        noteChange("Radera \(p.namn)", immediate: true)
        let barn = parts.filter { $0.foralder == id }.map(\.id)
        var skriptBort: String?
        if let s = p.skript, let dir = scriptFolder,
           !parts.contains(where: { $0.skript == s && $0.id != id && !barn.contains($0.id) }),
           FileManager.default.fileExists(atPath: dir.appendingPathComponent(s).path) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(s))   // ögonblicksbilden har innehållet (⌘Z)
            skriptBort = s
        }
        borttagna.formUnion([id] + barn)
        if selectedPart.map({ $0 == id || barn.contains($0) }) == true { selectedPart = nil }
        markerade = markerade.filter { m in m != id && !barn.contains(m) && !m.hasPrefix(id + "#") && !m.hasPrefix(id + "\u{1F}") }
        saveObjektVisning()
        parts = applyObjekt(parts)
        settleUndo()
        historikNotera("Raderade \(p.namn)")
        toast = "\(p.namn) raderad – ⌘Z ångrar"
        let skriptText = skriptBort.map { " Del-skriptet cad/skript/\($0) är borttaget (gjorde bara den delen)." }
            ?? " Delens skript ligger kvar (det gör fler delar, eller är okänt) – delen är bara dold via cad/objekt.json \"borttagna\"; ta bort den ur skriptet om användaren vill."
        send(questionID: "parameter", question: "Radera", text: "Användaren raderade delen \(p.namn) (\(id))\(barn.isEmpty ? "" : " med \(barn.joined(separator: ", "))") i appen.\(skriptText)", attachment: nil)
    }

    /// Sant om delen via sina föräldrar hamnar under sig själv.
    static func arRing(_ id: String, _ forald: [String: String?]) -> Bool {
        var sett: Set<String> = [id], f = forald[id] ?? nil
        while let x = f { if sett.contains(x) { return true }; sett.insert(x); f = forald[x] ?? nil }
        return false
    }

    /// Flytta delar till en annan plats i objektträdet: under `forald`, eller till översta nivån (nil). Sparas i
    /// cad/objekt.json ("foraldrar") och skrivs inte över när Claude bygger om. Går att ångra (⌘Z).
    func flyttaIOTrad(_ valda: [String], under forald: String?) {
        let ids = Set(parts.map(\.id))
        var nu = Dictionary(parts.map { ($0.id, $0.foralder) }, uniquingKeysWith: { a, _ in a })
        var flyttade: [PartInfo] = []
        for id in valda where ids.contains(id) && id != forald {
            guard let p = parts.first(where: { $0.id == id }), p.foralder != forald else { continue }
            let fore = nu[id] ?? nil
            nu[id] = forald
            if Runner.arRing(id, nu) { nu[id] = fore; continue }
            flyttade.append(p)
        }
        guard !flyttade.isEmpty else { return }
        noteChange("Flytta i objektträdet", immediate: true)
        for p in flyttade {
            // samma som i delar.json = ingen egen placering
            if (forald ?? "") == (p.claudeForalder ?? "") { egnaForaldrar[p.id] = nil } else { egnaForaldrar[p.id] = forald ?? "" }
        }
        let var_ = forald.flatMap { f in parts.first { $0.id == f }?.namn }
        let namn = flyttade.map(\.namn).joined(separator: ", ")
        historikNotera(var_.map { "Lade \(namn) under \(String($0))" } ?? "Flyttade ut \(namn) till översta nivån")
        saveObjektVisning()
        parts = applyObjekt(parts)
        if let f = forald { utfallda.insert(f) }
        send(questionID: "parameter", question: "Objektträdet",
             text: "Användaren flyttade \(flyttade.map { "\($0.namn) (\($0.id))" }.joined(separator: ", ")) i objektträdet "
                + (forald.map { "till under \($0)" } ?? "ut till översta nivån") + " (sparas i cad/objekt.json \"foraldrar\", går före foralder i delar.json).",
             attachment: nil)
    }

    /// Dra-och-släpp i objektträdet: lägg `id` där `target` ligger (före om man drar uppåt, efter om man drar nedåt).
    /// Ligger target på en annan nivå (t.ex. en del på översta nivån och id under en annan del) flyttas id dit.
    func movePart(_ id: String, to target: String) {
        guard id != target else { return }
        if let t = parts.first(where: { $0.id == target }), let p = parts.first(where: { $0.id == id }), t.foralder != p.foralder {
            flyttaIOTrad([id], under: t.foralder)
            guard parts.first(where: { $0.id == id })?.foralder == t.foralder else { return }   // gick inte (ring)
        }
        var order = parts.map(\.id)
        guard let from = order.firstIndex(of: id), let to = order.firstIndex(of: target) else { return }
        order.remove(at: from)
        let t = order.firstIndex(of: target)!
        order.insert(id, at: from < to ? t + 1 : t)
        objektOrdning = order
        historikNotera("Ändrad ordning i objektlistan")
        saveObjektVisning()
        parts = applyObjekt(parts)
    }
}
