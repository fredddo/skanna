// Sparade vyer: en rad miniatyrer (som appikoner) till vänster om vykuben, och en plusknapp som sparar hela viewporten –
// kamera, synliga lager, flytt/explode, opacitet, färgschema och snitt – med en ögonblicksbild av canvasen.
import AppKit
import SwiftUI

struct VyRad: View {
    @ObservedObject var run: Runner
    @State private var bilder: [String: NSImage] = [:]
    @State private var dopas: SparadVy?
    @State private var nyttNamn = ""
    @State private var dopasAnim: VyAnimation?
    static let sida: CGFloat = 44

    var body: some View {
        HStack(spacing: 7) {
            if !run.vyer.isEmpty || !run.animationer.isEmpty {
                ScrollViewReader { sc in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(run.vyer) { v in miniatyr(v).id(v.id) }
                            ForEach(run.animationer) { a in animMiniatyr(a).id(a.id) }
                        }
                        .padding(.vertical, 4).padding(.horizontal, 2)
                    }
                    .frame(maxWidth: CGFloat(min(run.vyer.count + run.animationer.count, 6)) * (VyRad.sida + 7) + 4, maxHeight: VyRad.sida + 8)
                    .onAppear { sc.scrollTo(run.animationer.last?.id ?? run.vyer.last?.id, anchor: .trailing) }
                    .onChange(of: run.animationer.count) { _, _ in withAnimation { sc.scrollTo(run.animationer.last?.id, anchor: .trailing) } }
                    .onChange(of: run.vyer.count) { _, _ in withAnimation { sc.scrollTo(run.vyer.last?.id, anchor: .trailing) } }
                }
            }
            if run.vyer.count >= 2 {
                Button { run.animUtkast = AnimUtkast(animation: nil) } label: { knappyta("film.stack") }
                    .buttonStyle(.plain)
                    .tips("Ny animation: delarna rör sig mellan lägena i två eller flera sparade vyer")
            }
            Button { run.request("spara-vy") } label: {
                knappyta("plus")
            }
            .buttonStyle(.plain)
            .tips("Spara vyn: kamera eller bildruta, synliga lager, sprängvy (och uppspelning), snitt – med en miniatyr")
        }
        .alert("Byt namn på vyn", isPresented: Binding(get: { dopas != nil }, set: { if !$0 { dopas = nil } })) {
            TextField("Namn", text: $nyttNamn)
            Button("Spara") { if let d = dopas { run.renameVy(d.id, nyttNamn) }; dopas = nil }
            Button("Avbryt", role: .cancel) { dopas = nil }
        }
        .alert("Byt namn på animationen", isPresented: Binding(get: { dopasAnim != nil }, set: { if !$0 { dopasAnim = nil } })) {
            TextField("Namn", text: $nyttNamn)
            Button("Spara") { if let d = dopasAnim { run.dopAnimation(d.id, nyttNamn) }; dopasAnim = nil }
            Button("Avbryt", role: .cancel) { dopasAnim = nil }
        }
    }

    private func knappyta(_ ikon: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.regularMaterial)
            RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.secondary.opacity(0.35))
            Image(systemName: ikon).font(.system(size: 17, weight: .semibold)).foregroundStyle(.secondary)
        }
        .frame(width: VyRad.sida, height: VyRad.sida)
        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        .contentShape(Rectangle())
    }

    /// En animation: första vyns bild med ▶ mitt på (■ medan den spelar). Gråad när färre än två av vyerna finns kvar.
    private func animMiniatyr(_ a: VyAnimation) -> some View {
        let finns = a.finns(i: run.vyer), spelar = run.spelarAnimation == a.id, ok = finns.count >= 2
        let img = finns.first.flatMap { bilder[$0.1.id] ?? run.vyBild($0.1) }
        return Button { run.vaxlaAnimation(a) } label: {
            ZStack {
                if let img { Image(nsImage: img).resizable().aspectRatio(contentMode: .fill) } else { Color.secondary.opacity(0.25) }
                Image(systemName: !ok ? "exclamationmark.triangle.fill" : spelar ? "stop.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 26, height: 26).background(Circle().fill(spelar ? Color.accentColor : .black.opacity(0.6)))
            }
            .frame(width: VyRad.sida, height: VyRad.sida)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(spelar ? Color.accentColor : Color.black.opacity(0.18), lineWidth: spelar ? 2 : 1))
            .opacity(ok ? 1 : 0.55)
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(spelar ? "Stoppa" : "Spela") \(a.namn)")
        .tips(ok ? "\(a.namn) · \(finns.map(\.1.namn).joined(separator: " → ")) – klicka för att \(spelar ? "stoppa (Esc)" : "spela") (högerklick: ändra, byt namn, ta bort)"
                 : "\(a.namn) går inte att spela: färre än två av dess vyer finns kvar. Högerklicka för att ändra eller ta bort.")
        .contextMenu {
            Button(spelar ? "Stoppa" : "Spela") { run.vaxlaAnimation(a) }.disabled(!ok)
            Button("Ändra …") { run.animUtkast = AnimUtkast(animation: a) }
            Button("Byt namn …") { nyttNamn = a.namn; dopasAnim = a }
            Divider()
            Button("Ta bort", role: .destructive) { run.taBortAnimation(a.id) }
        }
    }

    private func miniatyr(_ v: SparadVy) -> some View {
        let img = bilder[v.id] ?? run.vyBild(v)
        return Button { run.showVy(v) } label: {
            ZStack {
                if let img {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Color.secondary.opacity(0.15)
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .frame(width: VyRad.sida, height: VyRad.sida)
            .overlay(alignment: .bottomTrailing) {
                if v.spelar == true {
                    Image(systemName: "play.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 18, height: 18).background(Circle().fill(.black.opacity(0.55))).padding(3)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.black.opacity(0.18)))
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onAppear { if bilder[v.id] == nil, let img { bilder[v.id] = img } }
        .tips("\(v.namn)\(v.foto != nil ? " · fotoläge" : "")\(v.spelar == true ? " · spelar sprängvyn" : "")\(v.snitt != nil ? " · med snitt" : "")\(v.dolda.isEmpty ? "" : " · \(v.dolda.count) dolda") – klicka för att gå hit (högerklick: byt namn, ta bort)")
        .contextMenu {
            Button("Gå till \(v.namn)") { run.showVy(v) }
            Button("Byt namn …") { nyttNamn = v.namn; dopas = v }
            Divider()
            Button("Ta bort", role: .destructive) { bilder[v.id] = nil; run.deleteVy(v.id) }
        }
    }
}
