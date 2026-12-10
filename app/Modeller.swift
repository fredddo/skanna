// Datatyper för filprotokollet mellan appen, CLI:t och Claude (se AGENT.md).
import AppKit
import Foundation

/// Var Skanna Beta har sina skript, mallar och sin Python-miljö (Info.plist-nyckeln SkannaHem, annars standard).
enum Hem {
    static var url: URL {
        if let s = Bundle.main.object(forInfoDictionaryKey: "SkannaHem") as? String, !s.isEmpty { return URL(fileURLWithPath: s) }
        if let s = ProcessInfo.processInfo.environment["SKANNA_HEM"] { return URL(fileURLWithPath: s) }
        return URL(fileURLWithPath: NSHomeDirectory() + "/git/worldforge/local/skanna-v2")
    }
    static var byggSkript: URL { url.appendingPathComponent("bygg_projekt.sh") }
    static var mallar: URL { url.appendingPathComponent("mallar", isDirectory: true) }
    static var agentProtokoll: URL { url.appendingPathComponent("AGENT.md") }
    static var projektRot: URL {
        if let s = ProcessInfo.processInfo.environment["SKANNA_PROJEKTROT"] { return URL(fileURLWithPath: s, isDirectory: true) }
        if let s = UserDefaults.standard.string(forKey: "projektRot"), !s.isEmpty { return URL(fileURLWithPath: s, isDirectory: true) }
        let name = (Bundle.main.object(forInfoDictionaryKey: "SkannaProjektmapp") as? String) ?? "Skanna"
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(name, isDirectory: true)
    }
    static var appNamn: String { (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "Skanna" }
}

/// <projekt>/projekt.json – finns i alla projekt som appen skapar (äldre video-skanningar saknar den).
struct ProjektFil: Codable {
    var namn: String
    var typ: String                 // "modell" | "skanning"
    var skapad: String
    var kalla: String? = nil        // "video" | "guidad" | "foton" | "mall"
    var beskrivning: String? = nil
    var plan: Fotoplan? = nil       // guidad skanning: hur bilderna togs
}

/// Innehållet i <projekt>/cad/geometri.json.
struct CadInfo: Decodable {
    struct Param: Decodable, Identifiable {
        var id: String { namn }
        let namn: String
        let varde: Double?
        let text: String?
        let enhet: String?
        let kalla: String?        // "användare" | "uppmätt" | "skanning" | "standard" | "antagande" | "mall"
        let osakerhet: Double?
        let grupp: String?
    }
    struct Fraga: Decodable, Identifiable {
        let fid: String?
        let text: String
        let besvarad: Bool?
        let markering: [Markering]?
        var id: String { fid ?? text }
        enum CodingKeys: String, CodingKey { case fid = "id", text, besvarad, markering }
    }
    /// Vad frågan gäller, i modellens ram (mm): "matt" (fran→till), "punkt" (pos), "omrade" (min/max).
    struct Markering: Decodable, Hashable {
        let typ: String
        let fran: [Double]?
        let till: [Double]?
        let pos: [Double]?
        let min: [Double]?
        let max: [Double]?
        let text: String?
    }
    let status: String?           // "utkast" | "väntar på svar" | "klar"
    let beskrivning: String?
    let parametrar: [Param]?
    let mattlinjer: [Mattlinje]?
    let fragor: [Fraga]?
    let avvikelse: String?
    let last_svar: String?
}

/// Var ett mått sitter (prj.mattlinje i del-skriptet): handtaget i till-änden ändrar måttet med längdändring × faktor.
struct Mattlinje: Decodable, Hashable {
    let namn: String
    let fran: [Double]
    let till: [Double]
    let del: String?
    let faktor: Double?
}

/// <projekt>/cad/visningar/kanslighet.json (cad/kanslighet.py): hur ytorna flyttas per enhet av varje mått.
struct Kanslighet: Decodable {
    struct Matt: Decodable { let delta: Double; let delar: [String: Del]?; let fel: String? }
    struct Del: Decodable { let ytor: [String: [Double]]; let max: Double; let ny_form: Bool? }
    let stampel: String?
    let parametrar: [String: Matt]
}

/// Inmatningsrutan vid ett måtthandtag i 3D-vyn (punkt i vyns koordinater, y nedåt).
struct MattInmatning: Equatable {
    let namn: String
    let kort: String
    let varde: Double
    let enhet: String?
    let punkt: CGPoint
}

/// Claude → appen: <projekt>/cad/claude.json
struct ClaudeInfo: Decodable {
    struct Meddelande: Decodable, Identifiable, Hashable { var id: String { tid }; let tid: String; let text: String; let svar_pa: String? }
    let status: String?          // "arbetar" | "klar" | "väntar"
    let status_text: String?
    let mottaget: String?
    let meddelanden: [Meddelande]?
    /// Trådarnas läge, nyckel = trådens rot-tid: {"status": "arbetar" | "fraga" | "klar", "titel": "…"}
    let tradar: [String: TradStatus]?
    struct TradStatus: Decodable, Hashable { let status: String; let titel: String? }
}

/// Användaren → Claude: <projekt>/cad/svar.json
struct Svar: Codable, Identifiable, Hashable {
    var id: String { tid + fraga_id }
    let fraga_id: String
    let fraga: String
    let svar: String
    let bilaga: String?
    let tid: String
    var plats: [Double]? = nil
    var pa: String? = nil
    var yta: Int? = nil
    var ytatyp: String? = nil
    var del: String? = nil
    var foto: String? = nil
    var foto_px: [Double]? = nil
    var trad: String? = nil      // svar i en befintlig tråd: trådens rot (tid för första meddelandet); nil = ny tråd
    var kant: Int? = nil         // vald CAD-kant (id i <del>-ytor.json "kanter")
    var ritning: String? = nil   // ritning i 3D-vyn: "ritningar/<id>.json" (bilden ligger i bilaga)
    var fler: [Plats]? = nil     // fler pekpunkter (Peka, B, C …) – den första ligger i plats/pa/yta/…
    struct Plats: Codable, Hashable {
        let plats: [Double]; var pa: String? = nil; var yta: Int? = nil; var ytatyp: String? = nil; var del: String? = nil
        var foto: String? = nil; var foto_px: [Double]? = nil
    }
}
struct SvarFil: Codable { var svar: [Svar] }

/// Ett mått som det senast byggdes (cad/visningar/parametrar-senast.json).
struct SkriptMatt: Codable, Equatable { var varde: Double; var kalla: String?; var enhet: String? }

/// <projekt>/cad/parameterlogg.json: mått som ändrats i del-skripten (av Claude), upptäckta av appen mellan byggen.
/// "varfor" får Claude fylla i efteråt.
struct ParameterLogg: Codable {
    struct Andring: Codable { var namn: String; var fran: Double; var till: Double; var enhet: String?; var tid: String; var varfor: String? = nil }
    var andringar: [Andring]
}

/// <projekt>/cad/foton.json: bildrutor med kamerans läge i modellens ram (mm) och intrinsics.
struct FotoInfo: Decodable, Hashable {
    let bild: String
    let kamera_till_modell: [[Double]]
    let K: [[Double]]?
    let bredd: Double
    let hojd: Double
    let vy: String?
    let vinkel: Double?
    let palitlig: Bool?
}
struct FotonFil: Decodable { let foton: [FotoInfo] }

/// <projekt>/cad/delar.json
struct PartInfo: Decodable, Identifiable, Hashable {
    let id: String
    var namn: String          // användarens namn (cad/objekt.json) om det finns, annars Claudes
    let fil: String
    let roll: String        // "referens" | "design"
    let farg: String
    let export: String?
    var beskrivning: String?        // användarens text (cad/objekt.json) om den finns, annars Claudes
    var claudeBeskrivning: String? = nil   // Claudes text ur delar.json (sätts av applyObjekt)
    var bambu: BambuDict? = nil   // del-skriptets Bambu-inställningar (prj.del_(…, bambu={…})); cad/utskrift.json går före
    var skript: String? = nil     // del-skriptet i cad/skript/ som gjorde delen (Radera tar bort det om det bara gör den)
    var claudeForalder: String? = nil   // föräldern i delar.json, "" = ingen (sätts av applyObjekt; foralder kan vara användarens)
    var foralder: String? = nil   // delen visas under den här delen i objektträdet (t.ex. cellbädden under distansringen,
                                  // som skrivs ut ihop med den: barnet har då ingen egen export)
}
struct PartsFile: Decodable { let delar: [PartInfo] }

/// En mall i <SkannaHem>/mallar/*.py (headerrader "# mall:", "# beskrivning:", "# id:").
struct Mall: Identifiable, Hashable {
    let id: String
    let namn: String
    let beskrivning: String
    let fil: URL

    static func alla() -> [Mall] {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: Hem.mallar, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "py" }
        return files.compactMap { u in
            guard let text = try? String(contentsOf: u, encoding: .utf8) else { return nil }
            var meta: [String: String] = [:]
            for line in text.split(separator: "\n").prefix(12) where line.hasPrefix("# ") {
                let s = line.dropFirst(2)
                if let i = s.firstIndex(of: ":") {
                    meta[String(s[..<i]).trimmingCharacters(in: .whitespaces)] = String(s[s.index(after: i)...]).trimmingCharacters(in: .whitespaces)
                }
            }
            guard let namn = meta["mall"] else { return nil }
            return Mall(id: meta["id"] ?? u.deletingPathExtension().lastPathComponent, namn: namn, beskrivning: meta["beskrivning"] ?? "", fil: u)
        }.sorted { $0.namn < $1.namn }
    }
}

/// En rad i projektlistan.
struct ProjektPost: Identifiable, Hashable {
    enum Typ { case skanning, modell, bilder, tom }
    let id: URL
    let name: String
    let date: Date
    let model: URL?
    let typ: Typ
    let bildantal: Int
}

/// En del i 3D-vyn: CAD-ytor (json) eller STL, med färg.
struct PartSpec: Equatable {
    let id: String; let url: URL; let color: NSColor; let stamp: Date
    var palett: [NSColor] = []       // färgschemats färger, roterade så att delen börjar på sin egen – kropparna tar var sin
    var egna = false                 // "Delarnas egna färger": kroppar med egen färg (t.ex. från Fusion) visas i den
    /// Färgen för kropp n i delen.
    func kroppsfarg(_ n: Int, egen: String? = nil) -> NSColor {
        if egna, let e = egen.flatMap(NSColor.init(hex:)) { return e }
        if n == 0 { return color }
        if !palett.isEmpty { return palett[n % palett.count] }
        // Allt grått / egna utan kroppsfärger: växla ljusare/mörkare, men aldrig mot vitt/svart
        let steg = 0.12 * Double(((n + 1) / 2 - 1) % 3 + 1)
        return n % 2 == 1 ? (color.blended(withFraction: steg, of: .white) ?? color) : (color.blended(withFraction: steg, of: .black) ?? color)
    }
}

struct ViewRequest: Equatable { let name: String; let id = UUID() }

extension NSColor {
    convenience init?(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(calibratedRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
}

let bildandelser: Set<String> = ["heic", "jpg", "jpeg", "png", "tif", "tiff", "dng"]

/// Nu som ISO-tid med millisekunder och lokal tidszon ("2026-11-24T10:00:00.123+01:00").
func isoNu() -> String { isoText(Date()) }

private let isoMedMs: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; f.timeZone = .current; return f
}()
private let isoUtanMs: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; f.timeZone = .current; return f
}()
private let tidLas = NSLock()
private var tidCache: [String: Date] = [:]

func isoText(_ d: Date) -> String { tidLas.lock(); defer { tidLas.unlock() }; return isoMedMs.string(from: d) }

/// En tid i protokollet (med eller utan millisekunder, valfri tidszon) som tidpunkt. Tider jämförs alltid så här,
/// aldrig som text (texten jämförs fel över sommartid/vintertid och mellan olika format).
func tidDatum(_ s: String?) -> Date? {
    guard let s, !s.isEmpty else { return nil }
    tidLas.lock(); defer { tidLas.unlock() }
    if let d = tidCache[s] { return d }
    let d = isoMedMs.date(from: s) ?? isoUtanMs.date(from: s)
    if let d { if tidCache.count > 5000 { tidCache.removeAll() }; tidCache[s] = d }
    return d
}

/// Är tiden a senare än b? Tider som inte går att läsa räknas som äldst.
func tidEfter(_ a: String?, _ b: String?) -> Bool { (tidDatum(a) ?? .distantPast) > (tidDatum(b) ?? .distantPast) }

/// Nu, men garanterat senare än alla tider i listan (unik tid för en ny post).
func unikTid(efter tider: [String]) -> String {
    let senast = tider.compactMap(tidDatum).max() ?? .distantPast
    let nu = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 * 1000).rounded(.down) / 1000)   // det som skrivs (ms)
    return isoText(nu > senast ? nu : senast.addingTimeInterval(0.001))
}
