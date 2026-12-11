// Projekt ▸ Patentfigurer …: en ruta med hänvisningssiffrorna och deras benämningar (redigerbara, sparas i
// cad/patent.json), senaste ritningen (cad/patentfigurer.pdf) och knappen Rita figurerna, som kör cad/patent.py i
// bakgrunden med förlopp. Att öppna rutan ritar ingenting. Se PATENTFIGURER.md.
import AppKit
import SwiftUI

struct PatentRad: Identifiable, Equatable { let id: String; let namn: String; var siffra: String; var benamning: String }

enum PatentLage: Equatable {
    case kor(steg: String, start: Date)
    case klar(sekunder: Int, varningar: [String])
    case fel(text: String, logg: String)
}

extension Runner {
    /// Öppnar en färdig fil (PDF); testerna byter ut den så att inget program startas.
    static var oppnaFil: (URL) -> Void = { NSWorkspace.shared.open($0) }

    var patentPdfURL: URL? { cadFolder?.appendingPathComponent("patentfigurer.pdf") }
    var patentDelar: [String] { parts.filter { !hidden.contains($0.id) }.map(\.id) }

    /// Menyn: visa rutan med det som redan finns – ritar inget.
    func oppnaPatent() {
        if case .kor = patentLage {} else if case .fel = patentLage {} else { patentLage = nil }
        visaPatent = true
        laddaPatentLista()
    }

    private func patentProcess(_ extra: [String]) -> Process? {
        guard let project = output, let ut = patentPdfURL else { return nil }
        let p = Process()
        p.executableURL = Hem.url.appendingPathComponent(".venv/bin/python")
        p.arguments = [Hem.url.appendingPathComponent("cad/patent.py").path, project.path,
                       "--delar", patentDelar.joined(separator: ","), "--ut", ut.path] + extra
        var env = ProcessInfo.processInfo.environment
        env["SKANNA_HEM"] = Hem.url.path
        env["PYTHONUNBUFFERED"] = "1"
        p.environment = env
        return p
    }

    /// patent.py --lista: fyller i siffror/benämningar som saknas (snabbt, läser ingen STEP) och ger listan.
    func laddaPatentLista() {
        guard !patentDelar.isEmpty, let p = patentProcess(["--lista"]) else { patentRader = []; return }
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        p.terminationHandler = { [weak self] proc in
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let sista = String(decoding: data, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? ""
            let obj = (try? JSONSerialization.jsonObject(with: Data(sista.utf8))) as? [String: Any]
            DispatchQueue.main.async {
                guard let self else { return }
                guard proc.terminationStatus == 0, let obj, let rader = obj["rader"] as? [[String: Any]] else {
                    self.patentRader = []; return
                }
                self.patentRader = rader.compactMap { r in
                    guard let id = r["id"] as? String else { return nil }
                    return PatentRad(id: id, namn: r["namn"] as? String ?? id, siffra: r["siffra"] as? String ?? "",
                                     benamning: r["benamning"] as? String ?? "")
                }.sorted { Runner.siffervarde($0.siffra) < Runner.siffervarde($1.siffra) }
                self.patentListaLaddad = true
            }
        }
        do { try p.run() } catch { patentRader = [] }
    }

    /// En ändrad siffra/benämning i rutan skrivs direkt till cad/patent.json (övriga nycklar, t.ex. detalj, står kvar).
    func sparaPatentRad(_ rad: PatentRad) {
        guard let cad = cadFolder else { return }
        if let i = patentRader.firstIndex(where: { $0.id == rad.id }) { patentRader[i] = rad }
        let fil = cad.appendingPathComponent("patent.json")
        var data = (try? Data(contentsOf: fil)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        var siffror = data["siffror"] as? [String: String] ?? [:]
        var ben = data["benamningar"] as? [String: String] ?? [:]
        siffror[rad.id] = rad.siffra.trimmingCharacters(in: .whitespaces)
        ben[rad.id] = rad.benamning.trimmingCharacters(in: .whitespaces)
        data["siffror"] = siffror
        data["benamningar"] = ben
        if let ut = try? JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys]) {
            try? ut.write(to: fil, options: .atomic)
        }
    }

    /// Förteckningen över hänvisningsbeteckningar till beskrivningen: en rad per siffra, i nummerordning.
    var patentForteckning: String {
        var sedda = Set<String>()
        let rader = patentRader.sorted { Runner.siffervarde($0.siffra) < Runner.siffervarde($1.siffra) }
            .filter { sedda.insert($0.siffra).inserted }
            .map { "\($0.siffra)\t\($0.benamning)" }
        return (["Hänvisningsbeteckningar", ""] + rader).joined(separator: "\n") + "\n"
    }
    static func siffervarde(_ s: String) -> (Int, String) { (Int(s.prefix { $0.isNumber }) ?? 0, s) }

    /// Rita figurerna: patent.py i bakgrunden; rutan visar förloppet, sedan listan och den nya PDF:en.
    func patentfigurer() {
        guard output != nil else { return }
        if case .kor = patentLage { visaPatent = true; return }
        guard !patentDelar.isEmpty else { patentLage = .fel(text: "Inga synliga delar att rita. Visa delarna i objektlistan först.", logg: ""); visaPatent = true; return }
        guard let p = patentProcess([]), let ut = patentPdfURL else { return }
        let start = Date()
        patentLage = .kor(steg: "Startar …", start: start)
        visaPatent = true
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        let logg = PatentLogg()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty, let steg = logg.lagg(data) else { return }
            DispatchQueue.main.async { if case .kor = self?.patentLage { self?.patentLage = .kor(steg: steg, start: start) } }
        }
        p.terminationHandler = { [weak self] proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            logg.lagg(pipe.fileHandleForReading.readDataToEndOfFile())
            let out = logg.text
            DispatchQueue.main.async {
                guard let self else { return }
                self.patentKorning = nil
                let rader = out.split(separator: "\n").map(String.init)
                if proc.terminationReason == .uncaughtSignal { self.patentLage = nil; self.toast = "Patentfigurerna avbröts"; return }
                if proc.terminationStatus == 0, FileManager.default.fileExists(atPath: ut.path) {
                    let varningar = rader.filter { $0.hasPrefix("varning: ") }.map { String($0.dropFirst(9)) }
                    self.patentLage = .klar(sekunder: Int(Date().timeIntervalSince(start)), varningar: varningar)
                    self.laddaPatentLista()
                } else {
                    let sista = rader.last { !$0.hasPrefix("steg: ") && !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "okänt fel"
                    self.patentLage = .fel(text: sista, logg: out)
                }
                self.visaPatent = true
            }
        }
        do { try p.run(); patentKorning = p } catch {
            patentLage = .fel(text: "Kunde inte starta patent.py: \(error.localizedDescription)", logg: "")
        }
    }

    func avbrytPatent() { patentKorning?.terminate() }
}

/// Samlar utdata trådsäkert och ger senaste "steg: …"-raden.
final class PatentLogg: @unchecked Sendable {
    private let las = NSLock()
    private var buf = Data()
    var text: String { las.lock(); defer { las.unlock() }; return String(decoding: buf, as: UTF8.self) }
    @discardableResult func lagg(_ d: Data) -> String? {
        las.lock(); buf.append(d); las.unlock()
        return String(decoding: d, as: UTF8.self).split(separator: "\n").last { $0.hasPrefix("steg: ") }.map { String($0.dropFirst(6)) }
    }
}

struct PatentVy: View {
    @ObservedObject var run: Runner
    @Environment(\.dismiss) private var dismiss
    @State private var visaLogg = false
    @State private var kopierad = false

    private var pdf: URL? { run.patentPdfURL.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } }
    private var kor: Bool { if case .kor = run.patentLage { return true }; return false }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Patentfigurer", systemImage: "doc.richtext").font(.title3.bold())
            status
            ritning
            Divider()
            lista
            HStack {
                Button("Hur numreringen fungerar") { NSWorkspace.shared.open(Hem.url.appendingPathComponent("PATENTFIGURER.md")) }
                    .buttonStyle(.link).font(.caption)
                Spacer()
                Button("Stäng") { dismiss() }.keyboardShortcut(.cancelAction)
                if kor {
                    Button("Avbryt ritningen", role: .destructive) { run.avbrytPatent() }
                } else {
                    Button(pdf == nil ? "Rita figurerna" : "Rita om figurerna") { run.patentfigurer() }
                        .keyboardShortcut(.defaultAction).disabled(run.patentDelar.isEmpty)
                }
            }
        }
        .padding(20)
        .frame(width: 640)
    }

    @ViewBuilder private var status: some View {
        switch run.patentLage {
        case .kor(let steg, let start):
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ritar: \(steg)").font(.callout)
                    TimelineView(.periodic(from: start, by: 1)) { ctx in
                        Text("\(Int(ctx.date.timeIntervalSince(start))) s – stora sammanställningar tar ett par minuter. Du kan stänga rutan; den öppnas igen när det är klart.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .klar(let sekunder, let varningar):
            Label("Figurerna ritade på \(sekunder) s", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            ForEach(varningar, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
        case .fel(let text, let logg):
            VStack(alignment: .leading, spacing: 6) {
                Label("Figurerna gick inte att rita", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                Text(text).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if !logg.isEmpty {
                    DisclosureGroup("Logg", isExpanded: $visaLogg) {
                        ScrollView { Text(String(logg.suffix(6000))).font(.caption.monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 160)
                    }.font(.caption)
                    Button("Skicka felet till Claude") {
                        run.send(questionID: "meddelande", question: "Patentfigurer", text: "Patentfigurerna gick inte att rita:\n" + String(logg.suffix(1500)), attachment: nil)
                        run.patentLage = nil
                    }.font(.caption)
                }
            }
            .padding(8).background(RoundedRectangle(cornerRadius: 6).fill(Color.red.opacity(0.08)))
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private var ritning: some View {
        if let pdf {
            let tid = (try? FileManager.default.attributesOfItem(atPath: pdf.path)[.modificationDate] as? Date) ?? nil
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Senaste ritningen" + (tid.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(pdf.path).font(.caption.monospaced()).textSelection(.enabled).lineLimit(2)
                }
                Spacer()
                Button("Visa i Finder") { NSWorkspace.shared.activateFileViewerSelecting([pdf]) }
                Button("Öppna PDF") { Runner.oppnaFil(pdf) }
            }
        } else if !kor {
            Text("Ingen ritning ännu. Rita figurerna ger cad/patentfigurer.pdf (vy, sparade snitt och en detalj) av de synliga delarna.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var lista: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Hänvisningssiffror").font(.headline)
                Text("Ritningen visar bara siffrorna; benämningen står i beskrivningen. Ändra båda så att de stämmer med byråns text – sparas direkt i cad/patent.json och gäller nästa ritning. Samma siffra på flera delar = samma element.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(kopierad ? "Kopierad ✓" : "Kopiera förteckningen") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(run.patentForteckning, forType: .string)
                kopierad = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { kopierad = false }
            }.disabled(run.patentRader.isEmpty)
        }
        if run.patentRader.isEmpty {
            Text(run.patentDelar.isEmpty ? "Inga synliga delar." : (run.patentListaLaddad ? "Inga synliga delar med STEP-fil att rita." : "Läser …"))
                .font(.caption).foregroundStyle(.secondary)
        } else {
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    GridRow {
                        Text("Siffra"); Text("Benämning i beskrivningen"); Text("Del i appen")
                    }.font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(run.patentRader) { rad in     // sorterad vid inläsning – raderna hoppar inte medan man skriver
                        GridRow {
                            TextField("", text: falt(rad, \.siffra)).frame(width: 56).monospacedDigit()
                            TextField("benämning", text: falt(rad, \.benamning)).frame(minWidth: 240)
                            Text(rad.namn).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }.textFieldStyle(.roundedBorder).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 120, maxHeight: 320)
        }
    }

    private func falt(_ rad: PatentRad, _ kp: WritableKeyPath<PatentRad, String>) -> Binding<String> {
        Binding(get: { run.patentRader.first { $0.id == rad.id }?[keyPath: kp] ?? "" },
                set: { v in
                    guard var r = run.patentRader.first(where: { $0.id == rad.id }) else { return }
                    r[keyPath: kp] = v
                    run.sparaPatentRad(r)
                })
    }
}
