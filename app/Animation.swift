// Animationer mellan sparade vyer (cad/animationer.json): delarnas flyttar ("flyttade" i vyerna) interpoleras, och kameran
// om vyerna har olika kamera. Går aldrig via sprängvyn: rörelsen beror bara på vyerna, inte på vad som är dolt, utfällt
// eller ombyggt medan den spelar. Samma räkning som webb/visare/js/animation.js (samma testfall i båda).
import AppKit
import SceneKit
import SwiftUI

/// Ett steg: en sparad vy och tiden (s) till nästa steg. Sista stegets tid används bara när animationen går runt.
/// `kopia` är vyn som den var när animationen sparades eller vyn raderades. Den gäller bara när vyn inte längre finns i
/// vyer.json, så animationen överlever att vyer städas bort men följer ändringar i vyer som finns kvar.
struct AnimSteg: Equatable { var vy: String; var sek: Double; var kopia: SparadVy? = nil }

extension SparadVy {
    /// Vyn ur ett stegs `kopia`; saknade fält får tomma värden. Utan `flyttade` och `kamera` finns inget att spela.
    static func ur(kopia d: [String: Any], id: String) -> SparadVy? {
        guard d["flyttade"] is [String: Any] || d["kamera"] is [Any] else { return nil }
        let bas: [String: Any] = ["namn": "Borttagen vy", "tid": "", "kamera": [Double](), "mal": [Double](), "dolda": [String](),
                                  "flyttade": [String: Any](), "explode": 0, "opacitet": [String: Any](), "fargschema": ""]
        let hel = bas.merging(d) { $1 }.merging(["id": id]) { $1 }
        return (try? JSONSerialization.data(withJSONObject: hel)).flatMap { try? JSONDecoder().decode(SparadVy.self, from: $0) }
    }
    var somKopia: [String: Any]? {
        (try? JSONEncoder().encode(self)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}

struct VyAnimation: Identifiable, Equatable {
    static let framTillbaka = "fram-tillbaka", runt = "runt"
    static let sekStandard = 2.0, pausStandard = 0.5
    var id: String
    var namn: String
    var steg: [AnimSteg]
    var paus = VyAnimation.pausStandard      // vila i ändlägena (fram-tillbaka: första och sista vyn; runt: första vyn)
    var lage = VyAnimation.framTillbaka

    /// Läser en post; nil om den inte går att använda. Saknade eller orimliga tider får standardvärden.
    init?(_ d: [String: Any]) {
        guard let id = d["id"] as? String, !id.isEmpty, let s = d["steg"] as? [Any] else { return nil }
        self.id = id
        namn = (d["namn"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Animation"
        steg = s.compactMap { x in
            guard let o = x as? [String: Any], let vy = o["vy"] as? String else { return nil }
            return AnimSteg(vy: vy, sek: VyAnimation.tal(o["sek"], VyAnimation.sekStandard, 0.1, 60),
                            kopia: (o["kopia"] as? [String: Any]).flatMap { SparadVy.ur(kopia: $0, id: vy) })
        }
        paus = VyAnimation.tal(d["paus"], VyAnimation.pausStandard, 0, 30)
        lage = d["lage"] as? String == VyAnimation.runt ? VyAnimation.runt : VyAnimation.framTillbaka
    }
    init(id: String, namn: String, steg: [AnimSteg], paus: Double = VyAnimation.pausStandard, lage: String = VyAnimation.framTillbaka) {
        self.id = id; self.namn = namn; self.steg = steg; self.paus = paus; self.lage = lage
    }
    static func tal(_ x: Any?, _ std: Double, _ lo: Double, _ hi: Double) -> Double {
        guard let n = x as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return std }
        return min(hi, max(lo, n.doubleValue))
    }
    /// Stegen som går att spela: vyn om den finns, annars stegets kopia. Färre än två = animationen går inte att spela.
    func finns(i vyer: [SparadVy]) -> [(AnimSteg, SparadVy)] {
        steg.compactMap { s in (vyer.first { $0.id == s.vy } ?? s.kopia).map { (s, $0) } }
    }
}

/// En uträknad animation: flyttar och kameror per steg, och läget vid en viss tid. Ändras inte medan den spelar.
struct AnimBana: Equatable {
    struct Kam: Equatable { var mal: V3; var pos: V3; var hoger: V3; var upp: V3 }
    var id: String
    var flytt: [[String: V3]]
    var kamera: [Kam?]
    var sek: [Double]            // tid från steg i till nästa (runt: den sista går till steg 0)
    var paus: Double
    var runt: Bool

    init(id: String, flytt: [[String: V3]], kamera: [Kam?], sek: [Double], paus: Double, runt: Bool) {
        self.id = id; self.flytt = flytt; self.kamera = kamera; self.sek = sek; self.paus = paus; self.runt = runt
    }
    init?(_ a: VyAnimation, vyer: [SparadVy]) {
        let s = a.finns(i: vyer)
        guard s.count >= 2 else { return nil }
        self.init(id: a.id,
                  flytt: s.map { $0.1.flyttade.compactMapValues { $0.count == 3 ? V3(Float($0[0]), Float($0[1]), Float($0[2])) : nil } },
                  kamera: s.map { v in
                      let k = v.1.kamera.map(Float.init), m = v.1.mal.map(Float.init)
                      guard k.count == 16, m.count == 3, v.1.foto == nil else { return nil }
                      return Kam(mal: V3(m[0], m[1], m[2]), pos: V3(k[12], k[13], k[14]), hoger: V3(k[0], k[1], k[2]), upp: V3(k[4], k[5], k[6]))
                  },
                  sek: s.map(\.0.sek), paus: a.paus, runt: a.lage == VyAnimation.runt)
    }

    var strackor: [Double] { runt ? sek : Array(sek.dropLast()) }
    var gang: Double { strackor.reduce(0, +) }
    var period: Double { runt ? paus + gang : 2 * (paus + gang) }
    /// Rör sig kameran? (alla vyer har en kamera och de skiljer sig)
    var kameraRor: Bool {
        let k = kamera.compactMap { $0 }
        guard k.count == kamera.count, let f = k.first else { return false }
        return k.contains { simd_distance($0.pos, f.pos) > 1e-3 || simd_distance($0.mal, f.mal) > 1e-3 || simd_distance($0.upp, f.upp) > 1e-4 }
    }

    static func mjuk(_ x: Double) -> Double { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }

    /// Läget vid tiden t (s från start): mellan steg `fran` och `till`, andelen u. Mjuk start och stopp gäller hela vägen
    /// mellan ändlägena – mellanliggande vyer passeras utan stopp.
    func lage(_ t: Double) -> (fran: Int, till: Int, u: Double) {
        let T = gang, n = flytt.count
        let ph = t <= 0 || period <= 0 ? 0 : t.truncatingRemainder(dividingBy: period)
        var s: Double
        if ph < paus { s = 0 }
        else if ph < paus + T { s = AnimBana.mjuk((ph - paus) / T) * T }
        else if ph < 2 * paus + T { s = T }
        else { s = (1 - AnimBana.mjuk((ph - 2 * paus - T) / T)) * T }
        for (i, d) in strackor.enumerated() {
            if s <= d || i == strackor.count - 1 { return (i, (i + 1) % n, min(1, max(0, s / d))) }
            s -= d
        }
        return (0, 0, 0)
    }

    /// Flytten per del-/kropps-id vid tiden t; en del som saknas i en vy har flytten noll där.
    func flytt(_ t: Double) -> [String: V3] {
        let (a, b, u) = lage(t)
        var ut: [String: V3] = [:]
        for k in Set(flytt[a].keys).union(flytt[b].keys) {
            let p = flytt[a][k] ?? .zero, q = flytt[b][k] ?? .zero
            ut[k] = p + (q - p) * Float(u)
        }
        return ut
    }
}

// MARK: - Appens tillstånd

extension Runner {
    var animationerURL: URL? { cadFolder?.appendingPathComponent("animationer.json") }

    /// Läser om vyer.json och animationer.json när de ändrats på disk (Claude kan skriva dem medan appen är öppen).
    /// En fil som inte går att läsa just nu lämnar det som redan visas orört.
    func laddaVyer(tvinga: Bool = false) {
        guard let f = cadFolder else { vyer = []; animationer = []; vyStamp = [:]; return }
        func andrad(_ namn: String) -> Data?? {
            let u = f.appendingPathComponent(namn)
            let d = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date ?? .distantPast
            if !tvinga, vyStamp[u.path] == d { return nil }
            vyStamp[u.path] = d
            return .some(try? Data(contentsOf: u))
        }
        if let d = andrad("vyer.json") {
            if let d { if let v = try? JSONDecoder().decode([SparadVy].self, from: d) { if v != vyer { vyer = v } } else if tvinga { vyer = [] } }
            else if !vyer.isEmpty { vyer = [] }
        }
        if let d = andrad("animationer.json") {
            if let d { if let r = try? JSONSerialization.jsonObject(with: d) as? [Any] { satt(r.compactMap { ($0 as? [String: Any]).flatMap(VyAnimation.init) }) } else if tvinga { animationer = [] } }
            else { satt([]) }
        }
    }
    private func satt(_ a: [VyAnimation]) {
        guard a != animationer else { return }
        animationer = a
        if let s = spelarAnimation, !a.contains(where: { $0.id == s }) { stoppaAnimation() }
    }

    /// Ändrar animationer.json under projektets skrivlås, utgående från det som står i filen nu: poster och fält som appen
    /// inte känner till bevaras. En trasig fil skrivs aldrig över.
    @discardableResult
    func andraAnimationer(_ fn: (inout [Any]) -> Void) -> Bool {
        guard let u = animationerURL, let o = output else { return false }
        let mapp = o.appendingPathComponent(".skanna")
        try? FileManager.default.createDirectory(at: mapp, withIntermediateDirectories: true)
        let fd = open(mapp.appendingPathComponent("skriv.las").path, O_RDWR | O_CREAT, 0o644)
        if fd >= 0 { flock(fd, LOCK_EX) }
        defer { if fd >= 0 { flock(fd, LOCK_UN); close(fd) } }
        var rader: [Any] = []
        if let d = try? Data(contentsOf: u) {
            guard let r = try? JSONSerialization.jsonObject(with: d) as? [Any] else {
                toast = "cad/animationer.json går inte att läsa – inget sparades"; return false
            }
            rader = r
        }
        fn(&rader)
        guard let d = try? JSONSerialization.data(withJSONObject: rader, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              (try? d.write(to: u, options: .atomic)) != nil else { toast = "Kunde inte spara animationen"; return false }
        laddaVyer(tvinga: true)
        return true
    }
    private static func index(_ r: [Any], _ id: String) -> Int? { r.firstIndex { ($0 as? [String: Any])?["id"] as? String == id } }

    /// Spara en ny eller ändrad animation.
    @discardableResult
    func sparaAnimation(_ a: VyAnimation) -> Bool {
        if spelarAnimation == a.id { stoppaAnimation() }
        laddaVyer()
        let gamla = animationer.first { $0.id == a.id }
        defer { stadaVyBilder(gamla) }
        return andraAnimationer { r in
            let i = Runner.index(r, a.id)
            var p = i.flatMap { r[$0] as? [String: Any] } ?? ["id": a.id, "tid": isoNu()]
            p["namn"] = a.namn; p["paus"] = a.paus; p["lage"] = a.lage
            p["steg"] = a.steg.map { s in
                var o: [String: Any] = ["vy": s.vy, "sek": s.sek]
                if let k = (vyer.first { $0.id == s.vy } ?? s.kopia)?.somKopia { o["kopia"] = k }
                return o
            }
            if let i { r[i] = p } else { r.append(p) }
        }
    }
    func dopAnimation(_ id: String, _ namn: String) {
        let n = namn.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        andraAnimationer { r in if let i = Runner.index(r, id), var p = r[i] as? [String: Any] { p["namn"] = n; r[i] = p } }
    }
    func taBortAnimation(_ id: String) {
        if spelarAnimation == id { stoppaAnimation() }
        let gammal = animationer.first { $0.id == id }
        andraAnimationer { r in if let i = Runner.index(r, id) { r.remove(at: i) } }
        stadaVyBilder(gammal)
    }
    /// Innan en vy raderas: stegen som använder den får en kopia av den som den är nu. false = det gick inte att spara.
    func kopieraVyTillAnimationer(_ v: SparadVy) -> Bool {
        guard let k = v.somKopia else { return false }
        return andraAnimationer { r in
            for i in r.indices {
                guard var p = r[i] as? [String: Any], var steg = p["steg"] as? [Any] else { continue }
                for j in steg.indices {
                    if var s = steg[j] as? [String: Any], s["vy"] as? String == v.id { s["kopia"] = k; steg[j] = s }
                }
                p["steg"] = steg; r[i] = p
            }
        }
    }
    /// Miniatyrer av raderade vyer behålls så länge en animation använder dem.
    private func stadaVyBilder(_ a: VyAnimation?) {
        guard let dir = vyBilder else { return }
        for id in Set(a?.steg.map(\.vy) ?? []) where !id.contains("/") && !vyer.contains(where: { $0.id == id }) && animationer(med: id).isEmpty {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(id + ".png"))
        }
    }
    func nyttAnimId() -> String {
        let fmt = DateFormatter(); fmt.dateFormat = "yyyyMMdd-HHmmss"
        let bas = "anim-" + fmt.string(from: Date())
        var id = bas, n = 2
        while animationer.contains(where: { $0.id == id }) { id = "\(bas)-\(n)"; n += 1 }
        return id
    }

    /// Spela: första vyns lager, färger, opacitet och snitt gäller hela tiden; bara flyttarna och kameran rör sig.
    func spelaAnimation(_ a: VyAnimation) {
        guard let bana = AnimBana(a, vyer: vyer), var forsta = a.finns(i: vyer).first?.1 else {
            toast = "\(a.namn) behöver minst två sparade vyer som finns kvar"; return
        }
        forsta.explode = 0; forsta.sprangflyttade = nil; forsta.spelar = nil; forsta.foto = nil
        showVy(forsta)
        animBana = bana; animFlytt = nil
        spelarAnimation = a.id
    }
    /// Stoppa: delarna blir stående där de är (R lägger tillbaka dem).
    func stoppaAnimation(behall: Bool = true) {
        guard spelarAnimation != nil else { return }
        let f = animFlytt
        spelarAnimation = nil; animBana = nil; animFlytt = nil
        if behall, let f { offsets = f }
    }
    func vaxlaAnimation(_ a: VyAnimation) { if spelarAnimation == a.id { stoppaAnimation() } else { spelaAnimation(a) } }

    /// Animationer som använder en vy.
    func animationer(med vy: String) -> [VyAnimation] { animationer.filter { a in a.steg.contains { $0.vy == vy } } }
}

// MARK: - Uppspelning i 3D-vyn

extension ModelView.Coordinator {
    /// Kamerans läge som målpunkt, riktning och avstånd. Rakt uppifrån/underifrån avgör kamerans högeraxel vridningen.
    func kamLage(_ k: AnimBana.Kam) -> (mal: V3, yaw: Float, pitch: Float, dist: Float, omvand: Bool) {
        let v = k.pos - k.mal, l = max(simd_length(v), 1e-3), d = v / l
        let s = max(-1, min(1, simd_dot(d, U)))
        var y = atan2(simd_dot(d, E2), simd_dot(d, E1))
        let omvand = abs(s) < 0.999 && simd_dot(k.upp, U) < 0
        if abs(s) >= 0.999 { y = atan2(-simd_dot(k.hoger, E1), simd_dot(k.hoger, E2)) }
        return (k.mal, y, asin(s), l, omvand)
    }

    func setAnimation(_ bana: AnimBana?) {
        guard bana != animBana else { return }
        animTimer?.invalidate(); animTimer = nil
        animBana = bana
        guard bana != nil else {
            sectionNode.isHidden = false
            layoutKey = ""
            applyLayout(animated: false)
            return
        }
        animStart = CACurrentMediaTime() + 0.4      // första vyn glider in först
        animKamera = nil; animSnittDold = false
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.animSteg() }
        RunLoop.main.add(t, forMode: .common)
        animTimer = t
    }

    func animSteg(_ nu: Double = CACurrentMediaTime()) {
        guard let bana = animBana, let run, run.spelarAnimation == bana.id, nu >= animStart else { return }
        let t = nu - animStart
        let f = bana.flytt(t)
        run.animFlytt = f.mapValues(d3)
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0
        placeraFlytt(f)
        SCNTransaction.commit()
        if bana.kameraRor { animeraKamera(bana, t) }
        if sectionOn, !animSnittDold {
            // snittytorna räknas om i varje bild så länge modellen är lätt nog; annars göms de tills animationen stoppas
            let t0 = CACurrentMediaTime()
            rebuildSectionFill(force: true)
            if CACurrentMediaTime() - t0 > 0.025 { animSnittDold = true; sectionNode.isHidden = true }
        }
        if run.matning != nil { redrawMeasure(force: true) }
    }

    /// Delarna på sina flyttar, utan sprängvy.
    func placeraFlytt(_ f: [String: V3]) {
        for (del, n) in partNodes where leaves[del] == nil { n.simdPosition = f[del] ?? .zero }
        for leaf in leaves.values { leaf.node.simdPosition = f[leaf.multi ? leaf.id : leaf.del] ?? .zero }
    }

    /// Kameran följer vyerna tills användaren själv vrider, panorerar eller zoomar; sedan är den användarens.
    private func animeraKamera(_ bana: AnimBana, _ t: Double) {
        guard snapped == nil, let pov = view?.pointOfView else { return }
        if let k = animKamera {
            guard !k.fri else { return }
            if simd_distance(k.satt.columns.3, pov.simdTransform.columns.3) > 1e-2 || simd_distance(k.satt.columns.2, pov.simdTransform.columns.2) > 1e-4 {
                animKamera?.fri = true; return
            }
        }
        let (i, j, u) = bana.lage(t)
        guard let ka = bana.kamera[i], let kb = bana.kamera[j] else { return }
        let a = kamLage(ka), b = kamLage(kb), w = Float(u)
        var dy = b.yaw - a.yaw
        while dy > .pi { dy -= 2 * .pi }
        while dy < -.pi { dy += 2 * .pi }
        let y = a.yaw + dy * w, p = a.pitch + (b.pitch - a.pitch) * w, d = a.dist * pow(b.dist / a.dist, w)
        let mal = a.mal + (b.mal - a.mal) * w
        let bak = dir(y, p), s: Float = (w < 0.5 ? a.omvand : b.omvand) ? -1 : 1
        let hoger = (-sin(y) * E1 + cos(y) * E2) * s, uppat = simd_cross(bak, hoger), pos = mal + bak * d
        target = mal
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0
        pov.simdTransform = simd_float4x4(columns: (SIMD4(hoger, 0), SIMD4(uppat, 0), SIMD4(bak, 0), SIMD4(pos, 1)))
        SCNTransaction.commit()
        syncFromPov()
        vridKub(pov.simdWorldOrientation)
        animKamera = (pov.simdTransform, false)
    }
}

// MARK: - Rutan: välj vyer i ordning, tider, paus och lage

struct AnimationsRuta: View {
    @ObservedObject var run: Runner
    @Environment(\.dismiss) private var stang
    struct Rad: Identifiable { let id = UUID(); var vy: String; var sek: Double; var kopia: SparadVy? = nil }
    let gammal: VyAnimation?
    @State private var namn: String
    @State private var rader: [Rad]
    @State private var paus: Double
    @State private var lage: String

    init(run: Runner, _ u: AnimUtkast) {
        self.run = run; gammal = u.animation
        _namn = State(initialValue: u.animation?.namn ?? "Animation \(run.animationer.count + 1)")
        // steg som varken har en vy eller en kopia följer inte med när animationen sparas om
        _rader = State(initialValue: (u.animation?.finns(i: run.vyer).map { Rad(vy: $0.0.vy, sek: $0.0.sek, kopia: $0.0.kopia) } ?? []))
        _paus = State(initialValue: u.animation?.paus ?? VyAnimation.pausStandard)
        _lage = State(initialValue: u.animation?.lage ?? VyAnimation.framTillbaka)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(gammal == nil ? "Ny animation" : "Ändra animationen").font(.title3.bold())
            Text("Delarna rör sig mellan lägena i de sparade vyerna. Klicka på vyerna i den ordning de ska spelas.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Text("Namn"); TextField("Namn", text: $namn).textFieldStyle(.roundedBorder) }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(run.vyer) { v in
                        Button { rader.append(Rad(vy: v.id, sek: VyAnimation.sekStandard)) } label: {
                            VStack(spacing: 3) { bild(v, 56); Text(v.namn).font(.caption).lineLimit(1).frame(width: 78) }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Lägg till \(v.namn) sist")
                    }
                }.padding(.vertical, 2)
            }
            Divider()
            if rader.isEmpty {
                Text("Inga vyer valda än. Minst två behövs.").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            } else {
                ScrollView {
                    VStack(spacing: 6) { ForEach(Array(rader.enumerated()), id: \.element.id) { i, r in rad(i, r) } }
                }.frame(minHeight: 80, maxHeight: 240)
            }
            Divider()
            HStack(spacing: 18) {
                Picker("Uppspelning", selection: $lage) {
                    Text("Fram och tillbaka").tag(VyAnimation.framTillbaka); Text("Runt").tag(VyAnimation.runt)
                }.pickerStyle(.segmented).fixedSize()
                tid("Paus i ändlägena", $paus, 0...30, 0.25)
            }
            if rader.count >= 2, rader.dropFirst().allSatisfy({ flytt($0) == flytt(rader[0]) }) {
                Label("Delarna ligger likadant i alla valda vyer – bara kameran kan röra sig. Flytta delar (G) och spara en vy till.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Avbryt") { stang() }.keyboardShortcut(.cancelAction)
                Button("Spara") { spara() }.keyboardShortcut(.defaultAction)
                    .disabled(rader.count < 2 || namn.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20).frame(width: 610)
    }

    private func vy(_ r: Rad) -> SparadVy? { run.vyer.first { $0.id == r.vy } ?? r.kopia }
    private func flytt(_ r: Rad) -> [String: [Double]] { (vy(r)?.flyttade ?? [:]).filter { $0.value.contains { abs($0) > 1e-9 } } }
    private func spara() {
        let a = VyAnimation(id: gammal?.id ?? run.nyttAnimId(), namn: namn.trimmingCharacters(in: .whitespaces),
                            steg: rader.map { AnimSteg(vy: $0.vy, sek: $0.sek, kopia: $0.kopia) }, paus: paus, lage: lage)
        if run.sparaAnimation(a) { stang(); run.toast = "\(a.namn) sparad – klicka på miniatyren med ▶ för att spela" }
    }
    private func rad(_ i: Int, _ r: Rad) -> some View {
        let v = vy(r), borta = !run.vyer.contains { $0.id == r.vy }
        let sist = i == rader.count - 1
        return HStack(spacing: 8) {
            Text("\(i + 1)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 20, alignment: .trailing)
            if let v { bild(v, 30) }
            Text(v?.namn ?? "borttagen vy").lineLimit(1)
            if borta { Text("finns bara här").font(.caption).foregroundStyle(.secondary).help("Vyn är raderad ur vyraden. Animationen har en egen kopia av den.") }
            Spacer(minLength: 8)
            if !sist || lage == VyAnimation.runt {
                tid(sist ? "till första" : "till nästa", Binding(get: { r.sek }, set: { n in if let k = rader.firstIndex(where: { $0.id == r.id }) { rader[k].sek = n } }), 0.1...60, 0.5)
            }
            Button { rader.swapAt(i, i - 1) } label: { Image(systemName: "arrow.up") }.disabled(i == 0).help("Flytta upp")
            Button { rader.swapAt(i, i + 1) } label: { Image(systemName: "arrow.down") }.disabled(sist).help("Flytta ner")
            Button { rader.removeAll { $0.id == r.id } } label: { Image(systemName: "xmark") }.help("Ta bort steget")
        }.buttonStyle(.borderless)
    }
    private func tid(_ text: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ steg: Double) -> some View {
        let b = Binding(get: { v.wrappedValue }, set: { v.wrappedValue = min(r.upperBound, max(r.lowerBound, $0)) })
        return HStack(spacing: 4) {
            Text(text).foregroundStyle(.secondary).fixedSize()
            TextField("", value: b, format: .number.precision(.fractionLength(0...2))).textFieldStyle(.roundedBorder).frame(width: 48).multilineTextAlignment(.trailing)
            Text("s").foregroundStyle(.secondary)
            Stepper("", value: b, in: r, step: steg).labelsHidden()
        }
    }
    private func bild(_ v: SparadVy, _ s: CGFloat) -> some View {
        Group { if let i = run.vyBild(v) { Image(nsImage: i).resizable().aspectRatio(contentMode: .fill) } else { ZStack { Color.secondary.opacity(0.15); Image(systemName: "photo").foregroundStyle(.secondary) } } }
            .frame(width: s, height: s).clipShape(RoundedRectangle(cornerRadius: s * 0.22, style: .continuous))
    }
}

/// Det som öppnar rutan: en ny animation (nil) eller en som ska ändras.
struct AnimUtkast: Identifiable { let id = UUID(); var animation: VyAnimation? }
