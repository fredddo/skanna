// Sidopanelerna i arbetsytan: objektträdet (vänster) och CAD/Claude-panelen (höger).
import AppKit
import SwiftUI

/// Objektträdet (svävande panel): skanning, referensdelar, konstruktionsdelar och deras under-objekt (kroppar).
/// En vanlig macOS-lista: klick väljer, ⇧-klick väljer allt mellan, ⌘-klick lägger till/tar bort, piltangenterna flyttar.
/// Ögat tänder/släcker, pilen fäller ut. Högerklick gäller det valda; dubbelklick på en del byter namn.
struct ObjektPanel: View {
    @ObservedObject var run: Runner
    var hide: () -> Void
    /// Listans högsta höjd (dras i panelens underkant, sparas). Kortare innehåll ger en lägre panel.
    @Binding var listHojd: Double
    /// Högsta höjd listan får ta i 3D-vyn just nu (annars trycker panelen ut toppraden och chatten ur fönstret).
    var maxHojd: CGFloat = .infinity
    @AppStorage("shading") private var scanStyle = 1
    @AppStorage("skanningOppen") private var scanOpen = true
    @State private var dropTarget: String?
    @State private var innehall: CGFloat = 0

    private var synlig: CGFloat { max(60, min(innehall > 0 ? min(CGFloat(listHojd), innehall) : CGFloat(listHojd), maxHojd)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button(action: hide) { Image(systemName: "chevron.down").font(.caption.bold()).frame(width: 14) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).tips("Fäll ihop objektträdet (O)")
                Text("Objekt").font(.headline)
                Spacer()
                addMenu
            }
            .padding(.bottom, 4)
            ScrollViewReader { proxy in
                lista
                    .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, h in innehall = h }
                    .onChange(of: run.valdRad()) { _, m in
                        // efter en kort stund: raden kan just ha kommit fram när trädet fälldes ut
                        if let m { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(m) } } }
                    }
            }
            .frame(height: synlig)
            HStack(spacing: 8) {
                Button("Visa alla") { run.hidden = [] }.disabled(run.hidden.isEmpty).tips("Tänd alla lager")
                if !run.markerade.isEmpty {
                    Button(run.markerade.count > 1 ? "Bara valda" : "Bara vald") { isolera(run.markerade) }.tips("Släck allt utom det valda")
                }
                Spacer()
            }
            .buttonStyle(.link).font(.caption).padding(.top, 4)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.25)))
        .overlay(alignment: .bottom) { HojdHandtag(hojd: $listHojd, visad: { Double(synlig) }) }
        .shadow(color: .black.opacity(0.08), radius: 4, y: 1)
    }

    private var lista: some View {
        // delar med "foralder" visas under föräldern (inte på egen rad på toppnivå)
        let ids = Set(run.parts.map(\.id))
        let topp = run.parts.filter { $0.foralder.map { !ids.contains($0) } ?? true }
        let refs = topp.filter { $0.roll != "design" }
        let designs = topp.filter { $0.roll == "design" }
        return List(selection: Binding(get: { run.markerade }, set: { run.markera($0) })) {
            if run.model != nil {
                // skanningen överst, och allt som kommer ur skanningen (referensdelar) under den
                if refs.isEmpty { skanningRad(refs) }
                else { DisclosureGroup(isExpanded: $scanOpen) { ForEach(refs) { delNod($0) } } label: { skanningRad(refs) } }
            }
            if !run.parts.isEmpty || run.model != nil { snittGroup }
            if !refs.isEmpty && run.model == nil { header("Referens"); ForEach(refs) { delNod($0) } }
            if !designs.isEmpty { header("Konstruktion"); ForEach(designs) { delNod($0) } }
            if run.parts.isEmpty && run.model == nil {
                Text("Inga delar än. Lägg till en från en mall (+) eller beskriv för Claude vad du vill bygga.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                    .selectionDisabled()
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .accessibilityIdentifier("objekttrad")
        .environment(\.defaultMinListRowHeight, 22)
        .contextMenu(forSelectionType: String.self) { valda in meny(valda) } primaryAction: { valda in dubbelklick(valda) }
        .onDeleteCommand { taBortSnitt(run.markerade) }
    }

    /// Sparade snitt bland de valda raderna.
    private func valdaSnitt(_ valda: Set<String>) -> [SparadSnitt] { run.snittvyer.filter { valda.contains(Runner.snittRad($0.id)) } }

    /// ⌫ i listan: tar bort valda sparade snitt (delar raderas bara via menyn).
    private func taBortSnitt(_ valda: Set<String>) {
        let s = valdaSnitt(valda)
        guard !s.isEmpty else { return }
        for v in s { run.deleteSection(v.id) }
        run.toast = s.count == 1 ? "\(s[0].namn) borttaget" : "\(s.count) snitt borttagna"
    }

    private func skanningRad(_ refs: [PartInfo]) -> some View {
        row(id: "skanning", name: "Skanning",
            sub: ["Textur", "Form", "Trådnät", "Genomskinlig"][min(max(scanStyle, 0), 3)] + (refs.isEmpty ? "" : " · \(refs.count) lager"),
            color: .gray, icon: "camera.viewfinder") {
            Menu {
                Picker("Visa skanningen som", selection: $scanStyle) {
                    Text("Textur (foto)").tag(0); Text("Form (grå)").tag(1); Text("Trådnät").tag(2); Text("Genomskinlig").tag(3)
                }.pickerStyle(.inline)
            } label: { Image(systemName: "slider.horizontal.3") }
            .menuStyle(.borderlessButton).frame(width: 26).tips("Hur skanningen ritas")
        }
    }

    // Snitt: av/på, placera med klick, spara vyn, sparade vyer (cad/snittvyer.json)
    @AppStorage("snittOppen") private var snittOpen = true
    @State private var renaming: String?
    @State private var newName = ""

    @ViewBuilder private var snittGroup: some View {
        HStack(spacing: 2) {
            Button { snittOpen.toggle() } label: {
                Image(systemName: snittOpen ? "chevron.down" : "chevron.right").font(.caption2).frame(width: 12)
            }.buttonStyle(.plain).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Image(systemName: "square.split.diagonal").foregroundStyle(.secondary).frame(width: 12)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Snitt")
                    Text(run.sectionOn ? (run.snittPlaceras ? "klicka i modellen …" : (run.sectionLabel ?? "")) : "\(run.snittvyer.count) sparade")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if run.sectionOn {
                    Button { run.snittPlaceras = true } label: { Image(systemName: "scope") }
                        .buttonStyle(.borderless).tips("Flytta snittet: klicka i modellen där det ska gå (⌥-klick: lodrätt tvärs igenom)")
                    Button { run.request("spara-snitt") } label: { Image(systemName: "plus.square.on.square") }
                        .buttonStyle(.borderless).tips("Spara snittvyn (plan och kamera)")
                }
                Button { run.sectionOn.toggle(); run.snittPlaceras = run.sectionOn } label: {
                    Image(systemName: run.sectionOn ? "eye" : "eye.slash").frame(width: 18)
                }.buttonStyle(.plain).foregroundStyle(run.sectionOn ? Color.primary : Color.secondary).tips("Snitt av/på (X)")
            }
            .padding(.vertical, 3).padding(.horizontal, 4)
            .contentShape(Rectangle())
            .onTapGesture { snittOpen.toggle() }
        }
        if snittOpen {
            ForEach(run.snittvyer) { v in
                let on = run.sectionOn && run.aktivSnittvy == v.id
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.split.2x1").foregroundStyle(.secondary).frame(width: 12)
                    if renaming == v.id {
                        TextField("", text: $newName).textFieldStyle(.roundedBorder).font(.caption)
                            .onSubmit { run.renameSection(v.id, newName); renaming = nil }
                    } else {
                        Text(v.namn).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button { run.toggleSavedSection(v) } label: { Image(systemName: on ? "eye" : "eye.slash").frame(width: 18) }
                        .buttonStyle(.plain).foregroundStyle(on ? Color.primary : Color.secondary).tips(on ? "Släck snittet" : "Tänd snittet")
                }
                .padding(.vertical, 2).padding(.horizontal, 4).padding(.leading, 12)
                .background(RoundedRectangle(cornerRadius: 5).fill(on ? Color.accentColor.opacity(0.14) : Color.clear))
                .contentShape(Rectangle())
                .help("Klicka för att visa snittet · högerklick eller ⌫ tar bort det · dubbelklick byter namn")
                .tag(Runner.snittRad(v.id))     // ytterst: valbar i listan, så att listans meny och ⌫ når snittet
            }
            if run.snittvyer.isEmpty {
                Text(run.sectionOn ? "Spara vyn med knappen ovan." : "Slå på snittet (X) och klicka där det ska gå.")
                    .font(.caption2).foregroundStyle(.secondary).padding(.leading, 16).padding(.bottom, 2)
            }
        }
    }

    private func header(_ t: String) -> some View {
        Text(t).font(.caption).foregroundStyle(.secondary).padding(.top, 6).padding(.leading, 2)
    }

    private var addMenu: some View {
        Menu {
            Section("Ny del från mall") {
                ForEach(run.mallar) { m in Button(m.namn) { run.addPart(from: m) }.help(m.beskrivning) }
            }
            Button("Importera fil (STEP, STL, 3MF, OBJ) …  ⌥⌘I") { run.valjImport() }
            Divider()
            if !run.scripts.isEmpty {
                Menu("Öppna del-skript") { ForEach(run.scripts, id: \.self) { u in Button(u.lastPathComponent) { run.openScript(u) } } }
            }
            Button("Bygg om alla delar  ⌘B") { run.rebuild() }.disabled(!run.canEdit)
        } label: { Image(systemName: "plus") }
        .menuStyle(.borderlessButton).frame(width: 26).tips("Lägg till en del från en mall · bygg om (⌘B)")
    }

    // MARK: Trädet

    private func ute(_ nyckel: String) -> Binding<Bool> {
        Binding(get: { run.utfallda.contains(nyckel) }, set: { if $0 { run.utfallda.insert(nyckel) } else { run.utfallda.remove(nyckel) } })
    }

    /// En del: underdelar (foralder) och kroppar (komponentträdet) under en utfällbar rad.
    /// niva = hur många utfällda objekt raden ligger inuti (0 = översta nivån). Ett utfällt objekt och allt under det får
    /// en gemensam bottenplatta med en linje längs vänsterkanten, så att det syns vad som hör till vad.
    private func delNod(_ p: PartInfo, niva: Int = 0) -> AnyView {
        let subs = run.underObjekt[p.id] ?? []
        let barn = run.parts.filter { $0.foralder == p.id && $0.id != p.id }
        let color = Color(nsColor: run.color(for: p))
        guard subs.count > 1 || !barn.isEmpty else { return AnyView(delRad(p, subs: subs, barn: barn, color: color, niva: niva)) }
        let ut = run.utfallda.contains(p.id)
        return AnyView(DisclosureGroup(isExpanded: ute(p.id)) {
            ForEach(barn) { delNod($0, niva: niva + 1) }
            if subs.count > 1 { gruppNoder(p, subs: subs, sti: [], color: color, niva: niva + 1) }
        } label: { delRad(p, subs: subs, barn: barn, color: color, niva: ut ? niva + 1 : niva) })
    }

    private func delRad(_ p: PartInfo, subs: [UnderObjekt], barn: [PartInfo], color: Color, niva: Int) -> some View {
        let ut = run.utfallda.contains(p.id)
        // konstruktionsdelar: plasten först (samma som i Bambu Studio: "Lock (PETG-CF)")
        let sub = subs.count > 1 ? "\(subs.count) kroppar" : (!barn.isEmpty && !ut ? "+ " + barn.map(\.namn).joined(separator: ", ") : p.beskrivning)
        return row(id: p.id, name: p.namn, sub: p.roll == "design" ? ([run.plast(p.id)] + [sub].compactMap { $0 }).joined(separator: " · ") : sub,
                   color: color, icon: nil, renamable: true, niva: niva) { EmptyView() }
            .overlay(alignment: .top) { if dropTarget == p.id { Rectangle().fill(Color.accentColor).frame(height: 2) } }
            .draggable(p.id) { Text(p.namn).padding(4).background(RoundedRectangle(cornerRadius: 5).fill(.regularMaterial)) }
            .dropDestination(for: String.self) { items, _ in
                guard let s = items.first, run.parts.contains(where: { $0.id == s }) else { return false }
                withAnimation { run.movePart(s, to: p.id) }
                return true
            } isTargeted: { on in dropTarget = on ? p.id : (dropTarget == p.id ? nil : dropTarget) }
            .tag(p.id)
    }

    /// Kropparna i en del som ett träd efter komponenterna i den importerade filen (grupp = sti från yttersta).
    private func gruppNoder(_ p: PartInfo, subs: [UnderObjekt], sti: [String], color: Color, niva: Int) -> AnyView {
        let d = sti.count
        let inom = subs.filter { $0.grupp.count >= d && Array($0.grupp.prefix(d)) == sti }
        var grenar: [String] = []
        for s in inom where s.grupp.count > d && !grenar.contains(s.grupp[d]) { grenar.append(s.grupp[d]) }
        let blad = inom.filter { $0.grupp.count == d }
        return AnyView(Group {
            ForEach(grenar, id: \.self) { g in
                let gs = sti + [g]
                let nyckel = UnderObjekt.gruppNyckel(p.id, gs)
                let kroppar = subs.filter { $0.grupp.count > d && Array($0.grupp.prefix(d + 1)) == gs }.map(\.id)
                let synligt = kroppar.contains { !run.hidden.contains($0) }
                DisclosureGroup(isExpanded: ute(nyckel)) {
                    gruppNoder(p, subs: subs, sti: gs, color: color, niva: niva + 1)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "shippingbox").font(.caption2).foregroundStyle(.secondary).frame(width: 12)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(g).lineLimit(1)
                            Text("\(kroppar.count) kroppar").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }.opacity(synligt ? 1 : 0.45)
                        Spacer(minLength: 0)
                        Button { if synligt { run.hidden.formUnion(kroppar) } else { run.hidden.subtract(kroppar) } } label: {
                            Image(systemName: synligt ? "eye" : "eye.slash").frame(width: 18)
                        }.buttonStyle(.plain).foregroundStyle(synligt ? Color.primary : Color.secondary).tips(synligt ? "Släck gruppen" : "Tänd gruppen")
                    }
                    .background(stigMarkering(nyckel))
                    .listRowBackground(TradPlatta(niva: run.utfallda.contains(nyckel) ? niva + 1 : niva))
                    .tips("\(g)\n\(kroppar.count) kroppar")
                    .tag(nyckel)
                }
            }
            ForEach(blad) { s in row(id: s.id, name: s.namn, sub: nil, color: color.opacity(0.7), icon: nil, niva: niva) { EmptyView() } }
        })
    }

    /// Valt objekt som ligger under en ihopfälld rad: den raden tonas (listans egen markering syns inte då).
    private func stigMarkering(_ id: String) -> some View {
        let visa = run.valdRad() == id && !run.markerade.contains(id)
        return RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(visa ? 0.18 : 0)).padding(-2)
    }

    private func row<Extra: View>(id: String, name: String, sub: String?, color: Color, icon: String?, renamable: Bool = false,
                                  niva: Int = 0, @ViewBuilder extra: () -> Extra) -> some View {
        let on = !run.hidden.contains(id)
        return HStack(spacing: 6) {
            if let icon { Image(systemName: icon).foregroundStyle(.secondary).frame(width: 12) }
            else { Circle().fill(color).frame(width: 11, height: 11) }
            VStack(alignment: .leading, spacing: 0) {
                if renaming == id {
                    TextField("", text: $newName).textFieldStyle(.roundedBorder).font(.callout)
                        .onSubmit { run.renamePart(id, newName); renaming = nil }
                        .onExitCommand { renaming = nil }
                } else {
                    Text(name).lineLimit(1)
                }
                if let sub { Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            .opacity(on ? 1 : 0.45)
            Spacer(minLength: 0)
            if run.offsets[id] != nil { Image(systemName: "arrow.up.and.down.and.arrow.left.and.right").font(.caption2).foregroundStyle(.orange).tips("Flyttad tillfälligt") }
            if let o = run.partOpacity[run.opacityKey(id)], o < 0.999 { Text("\(Int(o * 100)) %").font(.caption2.monospacedDigit()).foregroundStyle(.secondary) }
            extra()
            Button { run.toggle(id) } label: { Image(systemName: on ? "eye" : "eye.slash").frame(width: 18) }
                .buttonStyle(.plain).foregroundStyle(on ? Color.primary : Color.secondary).tips(on ? "Släck" : "Tänd")
        }
        .background(stigMarkering(id))
        .listRowBackground(TradPlatta(niva: niva))
        .tips((sub.map { "\(name)\n\($0)\n\n" } ?? "")
              + (renamable ? "⇧/⌘-klick väljer flera · dubbelklick byter namn · dra för att flytta i listan · högerklick för mer"
                           : "⇧/⌘-klick väljer flera · högerklick för mer"))
        .tag(id)     // ytterst: listans val hittar raden bara på den yttersta vyn
    }

    // MARK: Högerklick och dubbelklick (gäller det valda)

    @ViewBuilder private func meny(_ valda: Set<String>) -> some View {
        let snitt = valdaSnitt(valda)
        if !snitt.isEmpty && snitt.count == valda.count {
            if snitt.count == 1, let v = snitt.first {
                Button("Visa snittet") { run.showSection(v) }
                Button("Byt namn …") { newName = v.namn; renaming = v.id }
                Divider()
            }
            Button(snitt.count > 1 ? "Ta bort \(snitt.count) snitt" : "Ta bort snittet", role: .destructive) { taBortSnitt(valda) }
        } else {
            delMeny(valda)
        }
    }

    @ViewBuilder private func delMeny(_ valda: Set<String>) -> some View {
        let delar = run.parts.filter { valda.contains($0.id) }
        if valda.count == 1, let p = delar.first {
            Button("Byt namn …") { newName = p.namn; renaming = p.id }
            if run.egnaNamn[p.id] != nil { Button("Tillbaka till Claudes namn") { run.renamePart(p.id, "") } }
            Divider()
        }
        if !valda.isEmpty {
            Button(valda.count > 1 ? "Visa bara de här (\(valda.count))" : "Visa bara den här") { isolera(valda) }
            Button(valda.count > 1 ? "Släck de här" : "Släck") { run.hidden.formUnion(dolda(valda)) }
            Button(valda.count > 1 ? "Tänd de här" : "Tänd") { run.hidden.subtract(dolda(valda)) }
        }
        Button("Visa alla") { run.hidden = [] }
        if valda.count == 1, let p = delar.first {
            if p.export != nil { Button("Öppna i Bambu Studio") { run.export(p) } }
            if run.offsets[p.id] != nil { Button("Lägg tillbaka (flyttad)") { run.offsets[p.id] = nil } }
            Button("Visa filer i Finder") { if let f = run.cadFolder { NSWorkspace.shared.activateFileViewerSelecting([f.appendingPathComponent(p.fil)]) } }
        }
        if !delar.isEmpty && delar.count == valda.count {
            Divider()
            let ids = delar.map(\.id)
            if delar.contains(where: { $0.foralder != nil }) {
                Button("Flytta ut till översta nivån") { withAnimation { run.flyttaIOTrad(ids, under: nil) } }
            }
            let kandidater = run.parts.filter { k in !valda.contains(k.id) && !delar.contains { arUnder(k.id, $0.id) } }
            if !kandidater.isEmpty {
                Menu("Lägg under") {
                    ForEach(kandidater) { k in Button(k.namn) { withAnimation { run.flyttaIOTrad(ids, under: k.id) } } }
                }
            }
            Divider()
            Button(delar.count > 1 ? "Radera \(delar.count) delar" : "Radera", role: .destructive) { for p in delar { run.raderaDel(p.id) } }
        }
    }

    /// Sant om delen `id` ligger någonstans under `over` i trädet.
    private func arUnder(_ id: String, _ over: String) -> Bool {
        var sett: Set<String> = [], f = run.parts.first { $0.id == id }?.foralder
        while let x = f, !sett.contains(x) { if x == over { return true }; sett.insert(x); f = run.parts.first { $0.id == x }?.foralder }
        return false
    }

    /// Dubbelklick (eller ↩︎) i listan: en del byter namn, annat zoomas in.
    private func dubbelklick(_ valda: Set<String>) {
        guard valda.count == 1, let id = valda.first else { return }
        if let p = run.parts.first(where: { $0.id == id }) { newName = p.namn; renaming = p.id }
        else if let v = valdaSnitt(valda).first { newName = v.namn; renaming = v.id }
        else { run.request("Valt") }
    }

    /// Ögon-nycklarna för det valda: delar, kroppar och gruppernas kroppar.
    private func dolda(_ valda: Set<String>) -> Set<String> {
        var ut = Set<String>()
        for id in valda {
            if let (del, sti) = gruppSti(id) { ut.formUnion((run.underObjekt[del] ?? []).filter { Array($0.grupp.prefix(sti.count)) == sti }.map(\.id)) }
            else { ut.insert(id) }
        }
        return ut
    }

    /// Släck allt utom det valda (delar med sina underdelar och kroppar, enstaka kroppar, grupper).
    private func isolera(_ valda: Set<String>) {
        var all = Set(run.parts.map(\.id) + ["skanning"])
        for (_, subs) in run.underObjekt { all.formUnion(subs.map(\.id)) }
        var behall = Set<String>()
        for id in valda {
            if let (del, sti) = gruppSti(id) {
                behall.insert(del)
                behall.formUnion((run.underObjekt[del] ?? []).filter { Array($0.grupp.prefix(sti.count)) == sti }.map(\.id))
                continue
            }
            let base = id.split(separator: "#").first.map(String.init) ?? id
            behall.formUnion([id, base])
            for c in run.parts where c.foralder == base { behall.insert(c.id); for s in run.underObjekt[c.id] ?? [] { behall.insert(s.id) } }
            if id == base { for s in run.underObjekt[base] ?? [] { behall.insert(s.id) } }
        }
        run.hidden = all.subtracting(behall)
    }

    private func gruppSti(_ id: String) -> (String, [String])? {
        let d = id.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
        return d.count > 1 ? (d[0], Array(d.dropFirst())) : nil
    }
}

/// Rullning med en tunn linje längs högerkanten i stället för macOS-rullningslisten (som lägger sig över ögonen).
struct TunnRullning<C: View>: View {
    let hojd: CGFloat
    var mal: String? = nil              // raden (.id) som ska synas – rullas fram när den ändras
    var krymp = false                   // lägre än `hojd` när innehållet är kortare (panelen blir precis så hög som innehållet)
    var visad: ((CGFloat) -> Void)? = nil   // den höjd som faktiskt visas
    @ViewBuilder var content: () -> C
    @State private var geo = CGRect.zero          // y = hur långt ner, height = innehållets höjd
    var synlig: CGFloat { krymp && geo.height > 0 ? min(hojd, geo.height) : hojd }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView { content().padding(.trailing, 5) }
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: CGRect.self) { g in
                    CGRect(x: 0, y: g.contentOffset.y, width: 0, height: g.contentSize.height)
                } action: { _, ny in geo = ny }
                .onChange(of: mal) { _, m in
                    // scrollTo utan ankare rullar minsta möjliga – syns raden redan händer inget
                    // efter en kort stund: raden kan just ha kommit fram när trädet fälldes ut
                    if let m { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(m) } } }
                }
        }
        .frame(height: synlig)
        .onChange(of: synlig, initial: true) { _, h in visad?(h) }
        .overlay(alignment: .topTrailing) {
            if geo.height > synlig {
                let hojd = synlig
                let del = hojd / geo.height
                let h = max(24, hojd * del)
                let y = min(hojd - h, max(0, geo.minY / max(1, geo.height - hojd) * (hojd - h)))
                Capsule().fill(Color.secondary.opacity(0.45)).frame(width: 2, height: h)
                    .offset(x: -1, y: y).allowsHitTesting(false)
            }
        }
    }
}

/// Samtalsfliken: byggfel överst, sedan den trådade chatten (Chatt.swift).
struct SamtalVy: View {
    @ObservedObject var run: Runner
    @State private var showLog = false
    var body: some View {
        VStack(spacing: 0) {
            if let e = run.buildError {
                VStack(alignment: .leading, spacing: 4) {
                    Label(e, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true).lineLimit(4)
                    HStack {
                        Button("Visa logg") { showLog = true }.buttonStyle(.link).font(.caption)
                        Button("Skicka till Claude") {
                            run.send(questionID: "meddelande", question: "Byggfel", text: "Bygget misslyckades:\n" + String(run.buildLog.suffix(1500)), attachment: nil)
                            run.buildError = nil
                        }.buttonStyle(.link).font(.caption)
                        Spacer()
                        Button { run.buildError = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
                .padding(8).background(RoundedRectangle(cornerRadius: 6).fill(Color.red.opacity(0.08))).padding(8)
                .popover(isPresented: $showLog) {
                    ScrollView { Text(run.buildLog).font(.system(.caption, design: .monospaced)).textSelection(.enabled).padding() }
                        .frame(width: 560, height: 360)
                }
            }
            KommentarerFranDelning(run: run)
            ChattPanel(run: run)
        }
    }
}

enum ParamStyle {
    static func icon(_ k: String?) -> String {
        switch k {
        case "användare": return "pencil.circle.fill"
        case "uppmätt": return "ruler.fill"
        case "skanning": return "cube.transparent"
        case "standard": return "book.closed"
        case "mall": return "square.grid.2x2"
        default: return "questionmark.diamond"
        }
    }
    static func color(_ k: String?) -> Color {
        switch k {
        case "användare": return .pink
        case "uppmätt": return .green
        case "skanning": return .blue
        case "standard": return .purple
        case "mall": return .gray
        default: return .orange
        }
    }
    /// Visning och förifyllning av ett mått. Aldrig avrundat så att en inmatningsruta som bara bekräftas ändrar värdet:
    /// 22,5° visas "22,5" (inte "23"), 0,125 mm "0,125"; hela tal utan decimaler i st/° och från 100 uppåt.
    static func format(_ v: Double, unit: String?) -> String {
        func kort(_ d: Int) -> String {
            var s = String(format: "%.\(d)f", v)
            if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
            return s
        }
        let s: String
        if v == v.rounded() && (unit == "st" || unit == "°" || abs(v) >= 100) { s = String(format: "%.0f", v) }
        else if unit == "st" || unit == "°" || abs(v) >= 100 { s = kort(4) }
        else if abs(v * 100 - (v * 100).rounded()) < 1e-6 { s = String(format: "%.2f", v) }
        else { s = kort(4) }
        return s.replacingOccurrences(of: ".", with: ",")
    }
}

/// Ett mått i listan; redigerbart när projektet har del-skript (eller en egen CAD-modell).
/// Inmatningsrutan vid ett måtthandtag i 3D-vyn: skriv ett värde och tryck Enter (Esc stänger).
struct MattRuta: View {
    @ObservedObject var run: Runner
    let m: MattInmatning
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(m.kort).font(.callout).foregroundStyle(.secondary)
            TextField("", text: $draft).frame(width: 70).textFieldStyle(.roundedBorder).font(.callout.monospacedDigit())
                .focused($focused)
                .onSubmit { run.setParam(m.namn, draft, unit: m.enhet); run.mattInmatning = nil }
                .onExitCommand { run.mattInmatning = nil }
            if let e = m.enhet { Text(e).font(.callout).foregroundStyle(.secondary) }
            Button { run.mattInmatning = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.accentColor.opacity(0.5)))
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
        .onAppear { draft = ParamStyle.format(m.varde, unit: m.enhet); DispatchQueue.main.async { focused = true } }
    }
}

struct ParamRow: View {
    @ObservedObject var run: Runner
    let p: CadInfo.Param
    let label: String
    let valueText: String
    let icon: String
    let color: Color
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if editing {
                TextField("", text: $draft).frame(width: 80).textFieldStyle(.roundedBorder).font(.callout.monospacedDigit())
                    .focused($focused)
                    .onSubmit { run.setParam(p.namn, draft, unit: p.enhet); editing = false }
                    .onExitCommand { editing = false }
                Button { editing = false } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary)
            } else {
                Text(valueText).font(.callout.monospacedDigit())
                    .underline(run.canEdit && p.varde != nil, color: .secondary.opacity(0.4))
                    .onTapGesture { startEdit() }
                    .tips(run.canEdit ? "Klicka för att ändra" : "Måttet kan inte ändras här (inget del-skript)")
            }
            Image(systemName: icon).foregroundStyle(color).tips(p.kalla ?? "")
        }
        .onHover { inne in
            if inne { run.relParam = p.namn } else if run.relParam == p.namn { run.relParam = nil }
        }
        .contextMenu {
            if run.canEdit && p.varde != nil { Button("Ändra …") { startEdit() } }
            if run.overrides[p.namn] != nil { Button("Återställ till skriptets värde") { run.resetParam(p.namn) } }
            Button("Kopiera värde") {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(valueText, forType: .string)
            }
        }
    }

    private func startEdit() {
        guard run.canEdit, let v = p.varde else { return }
        draft = ParamStyle.format(v, unit: p.enhet)
        editing = true
        DispatchQueue.main.async { focused = true }
    }
}

struct ClaudeBubble: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "sparkles").foregroundStyle(.purple).font(.caption)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.purple.opacity(0.10)))
    }
}


/// Bottenplattan bakom raderna i ett utfällt objekt: tonad efter djupet, med en linje längs vänsterkanten per nivå
/// (ett objekt inuti ett annat utfällt objekt får två linjer). Nivå 0 = ingen platta.
struct TradPlatta: View {
    let niva: Int
    var body: some View {
        if niva <= 0 { Color.clear } else {
            ZStack(alignment: .leading) {
                Color.accentColor.opacity(min(0.05 * Double(niva), 0.18))
                HStack(spacing: 3) {
                    ForEach(0..<min(niva, 4), id: \.self) { _ in
                        Capsule().fill(Color.accentColor.opacity(0.55)).frame(width: 2)
                    }
                }
                .padding(.leading, 3)
            }
        }
    }
}
