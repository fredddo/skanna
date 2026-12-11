// Projekt ▸ Patentfigurer (PDF): cad/patent.py körs i bakgrunden och en ruta visar förloppet (steg för steg), sedan var
// PDF:en ligger, siffrorna per del och knappar för att öppna/visa – eller felet med loggen. Se PATENTFIGURER.md.
import AppKit
import SwiftUI

struct PatentSiffra: Identifiable, Equatable { let id: String; let siffra: String; let namn: String }

enum PatentLage: Equatable {
    case kor(steg: String, start: Date)
    case klar(pdf: URL, siffror: [PatentSiffra], varningar: [String], sekunder: Int)
    case fel(text: String, logg: String)
}

extension Runner {
    /// Öppnar en färdig fil (PDF); testerna byter ut den så att inget program startas.
    static var oppnaFil: (URL) -> Void = { NSWorkspace.shared.open($0) }

    func patentfigurer() {
        guard let project = output, let cad = cadFolder else { return }
        if case .kor = patentLage { visaPatent = true; return }           // redan igång: visa bara rutan
        let ids = parts.filter { !hidden.contains($0.id) }.map(\.id)
        guard !ids.isEmpty else { patentLage = .fel(text: "Inga synliga delar att rita. Visa delarna i objektlistan först.", logg: ""); visaPatent = true; return }
        let ut = cad.appendingPathComponent("patentfigurer.pdf")
        let start = Date()
        patentLage = .kor(steg: "Startar …", start: start)
        visaPatent = true
        let p = Process()
        p.executableURL = Hem.url.appendingPathComponent(".venv/bin/python")
        p.arguments = [Hem.url.appendingPathComponent("cad/patent.py").path, project.path,
                       "--delar", ids.joined(separator: ","), "--ut", ut.path]
        var env = ProcessInfo.processInfo.environment
        env["SKANNA_HEM"] = Hem.url.path
        env["PYTHONUNBUFFERED"] = "1"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        let logg = PatentLogg()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { return }
            let steg = logg.lagg(data)
            if let steg { DispatchQueue.main.async { if case .kor = self?.patentLage { self?.patentLage = .kor(steg: steg, start: start) } } }
        }
        p.terminationHandler = { [weak self] proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            logg.lagg(pipe.fileHandleForReading.readDataToEndOfFile())
            let out = logg.text
            DispatchQueue.main.async {
                guard let self else { return }
                self.patentProcess = nil
                let rader = out.split(separator: "\n").map(String.init)
                if proc.terminationReason == .uncaughtSignal {
                    self.patentLage = nil; self.visaPatent = false; self.toast = "Patentfigurerna avbröts"; return
                }
                if proc.terminationStatus == 0, FileManager.default.fileExists(atPath: ut.path) {
                    let siffror: [PatentSiffra] = rader.compactMap { r in
                        let d = r.split(separator: "\t", maxSplits: 1).map(String.init)
                        guard d.count == 2, let ob = d[1].lastIndex(of: "("), d[1].hasSuffix(")") else { return nil }
                        let id = String(d[1][d[1].index(after: ob)..<d[1].index(before: d[1].endIndex)])
                        return PatentSiffra(id: id, siffra: d[0], namn: d[1][..<ob].trimmingCharacters(in: .whitespaces))
                    }
                    let varningar = rader.filter { $0.hasPrefix("varning: ") }.map { String($0.dropFirst(9)) }
                    self.patentLage = .klar(pdf: ut, siffror: siffror, varningar: varningar, sekunder: Int(Date().timeIntervalSince(start)))
                    self.visaPatent = true
                } else {
                    let sista = rader.last { !$0.hasPrefix("steg: ") && !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "okänt fel"
                    self.patentLage = .fel(text: sista, logg: out)
                    self.visaPatent = true
                }
            }
        }
        do { try p.run(); patentProcess = p } catch {
            patentLage = .fel(text: "Kunde inte starta patent.py: \(error.localizedDescription)", logg: "")
        }
    }

    func avbrytPatent() { patentProcess?.terminate() }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Patentfigurer", systemImage: "doc.richtext").font(.title3.bold())
            switch run.patentLage {
            case .kor(let steg, let start):
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(steg).font(.callout)
                        TimelineView(.periodic(from: start, by: 1)) { ctx in
                            Text("\(Int(ctx.date.timeIntervalSince(start))) s – stora sammanställningar tar ett par minuter")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text("Du kan stänga rutan och fortsätta arbeta; den öppnas igen när figurerna är klara.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Avbryt", role: .destructive) { run.avbrytPatent() }
                    Spacer()
                    Button("Stäng") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            case .klar(let pdf, let siffror, let varningar, let sekunder):
                Label("Klart på \(sekunder) s", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sparad som").font(.caption).foregroundStyle(.secondary)
                    Text(pdf.path).font(.caption.monospaced()).textSelection(.enabled).lineLimit(3)
                }
                if !siffror.isEmpty {
                    Text("Hänvisningssiffror (ändras i cad/patent.json)").font(.caption.bold()).foregroundStyle(.secondary)
                    ScrollView {
                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                            ForEach(siffror.sorted { (Int($0.siffra.filter(\.isNumber)) ?? 0) < (Int($1.siffra.filter(\.isNumber)) ?? 0) }) { s in
                                GridRow { Text(s.siffra).monospacedDigit().bold(); Text(s.namn).foregroundStyle(.secondary) }
                            }
                        }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 200)
                }
                if !varningar.isEmpty {
                    ForEach(varningar, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                }
                HStack {
                    Button("Visa i Finder") { NSWorkspace.shared.activateFileViewerSelecting([pdf]) }
                    Button("Ändra siffror …") {
                        NSWorkspace.shared.open(pdf.deletingLastPathComponent().appendingPathComponent("patent.json"))
                    }
                    Button("Hur numreringen fungerar") { NSWorkspace.shared.open(Hem.url.appendingPathComponent("PATENTFIGURER.md")) }
                        .buttonStyle(.link)
                    Spacer()
                    Button("Stäng") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Öppna PDF") { Runner.oppnaFil(pdf); dismiss() }.keyboardShortcut(.defaultAction)
                }
            case .fel(let text, let logg):
                Label("Patentfigurerna gick inte att rita", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                Text(text).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if !logg.isEmpty {
                    DisclosureGroup("Logg", isExpanded: $visaLogg) {
                        ScrollView { Text(String(logg.suffix(6000))).font(.caption.monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 180)
                    }.font(.caption)
                }
                HStack {
                    if !logg.isEmpty {
                        Button("Skicka till Claude") {
                            run.send(questionID: "meddelande", question: "Patentfigurer", text: "Patentfigurerna gick inte att rita:\n" + String(logg.suffix(1500)), attachment: nil)
                            dismiss()
                        }
                    }
                    Button("Försök igen") { run.patentfigurer() }
                    Spacer()
                    Button("Stäng") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            case nil:
                Text("Inga patentfigurer igång.").foregroundStyle(.secondary)
                HStack { Spacer(); Button("Stäng") { dismiss() } }
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
