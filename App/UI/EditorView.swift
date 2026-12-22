import PhotosUI
import SwiftUI

struct DraftPage: Identifiable {
    let id = UUID()
    var file: String?
    var original: UIImage
    var image: UIImage { didSet { file = nil } }
    /// Ritagliata ma con i colori della foto, per poter tornare indietro.
    var plain: UIImage?
    var needsCrop = false
}

struct Draft: Identifiable {
    let id = UUID()
    var doc: Doc
    var pages: [DraftPage]
    var isNew = false
}

struct EditorView: View {
    @State var draft: Draft
    let saved: () -> Void
    let removed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(Store.self) private var store

    private enum Slot: Hashable { case holder, number, tax, route, from, to }
    private struct Flight: Identifiable { let id = UUID(); let slot: Slot; let text: String; let start: CGPoint; let end: CGPoint; let delay: Double }

    @State private var kindTouched = false
    @State private var cropping: DraftPage?
    @State private var scanning = false
    @State private var addPhotos = false
    /// Foto da sostituire con quella scelta in galleria.
    @State private var replacing: UUID?
    @State private var photos: [PhotosPickerItem] = []
    @State private var confirmDelete = false
    @State private var error: String?
    @State private var more = false
    @State private var busy = false
    // Effetto scansione
    @State private var reading: Set<UUID> = []
    @State private var flights: [Flight] = []
    @State private var hidden: Set<Slot> = []
    @State private var pageFrames: [UUID: CGRect] = [:]
    @State private var rowFrames: [Slot: CGRect] = [:]
    @State private var found: [(page: UUID, line: Imaging.Reading.Line)] = []

    private var accent: Color { draft.doc.palette.top }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    pages
                    panel { kindRow }
                    panel { mainRows }
                    if draft.doc.kind == .payment { hint("Non scrivere mai PIN e CVV, nemmeno nelle note.") }
                    if draft.doc.kind.isTicket { hint("Per il controllore porta sempre l'originale: la foto è una copia per te.") }
                    if draft.doc.kind.wearsPhoto, !draft.pages.isEmpty {
                        panel {
                            Toggle("Usa la foto come carta", isOn: Binding(get: { draft.doc.drawn != true }, set: { (on: Bool) in withAnimation(.smooth) { draft.doc.drawn = on ? nil : true } }))
                                .foregroundStyle(.secondary).frame(minHeight: 50)
                        }
                    }
                    panel { colorRow }
                    panel { moreRows }
                    if !draft.isNew { deleteButton }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 40)
                .overlay(alignment: .topLeading) { ForEach(flights) { FlightView(text: $0.text, start: $0.start, end: $0.end, delay: $0.delay, tint: accent) } }
                .coordinateSpace(.named("editor"))
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(draft.isNew ? "Nuovo" : "Modifica")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salva", systemImage: "checkmark") { save() }.disabled(busy) }
            }
        }
        .interactiveDismissDisabled(draft.isNew)
        .sensoryFeedback(.success, trigger: flights.count) { $0 == 0 && $1 > 0 }
        .task { if draft.isNew { await analyze(draft.pages.map(\.id)) } }
        .fullScreenCover(item: $cropping) { p in
            CropView(image: p.original) { img in change(p.id) { $0.plain = img; $0.image = img } }
        }
        .fullScreenCover(isPresented: $scanning) {
            DocumentScanner { imgs in
                scanning = false
                add(imgs.map { let i = Imaging.upright($0); return DraftPage(original: i, image: i) })
            }.ignoresSafeArea()
        }
        .photosPicker(isPresented: $addPhotos, selection: $photos, maxSelectionCount: 6, selectionBehavior: .ordered, matching: .images)
        .onChange(of: photos) { loadPhotos() }
        .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { (on: Bool) in if !on { error = nil } })) { Button("OK", role: .cancel) {} }
    }

    // MARK: pezzi

    private func panel<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0, content: content)
            .padding(.horizontal, 18)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 24, style: .continuous))
    }

    private func hint(_ t: String) -> some View {
        Text(t).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.top, -6)
    }

    private func row<C: View>(_ label: String, slot: Slot? = nil, line: Bool = true, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(.secondary).fixedSize()
            Spacer(minLength: 0)
            content().opacity(slot.map(hidden.contains) == true ? 0 : 1)
        }
        .frame(minHeight: 48)
        .overlay(alignment: .bottom) { if line { Divider() } }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { r in if let slot { rowFrames[slot] = r } }
    }

    private func text(_ label: String, _ value: Binding<String>, slot: Slot? = nil, hint: String = "", caps: TextInputAutocapitalization = .words, line: Bool = true) -> some View {
        row(label, slot: slot, line: line) {
            TextField(label, text: value, prompt: Text(hint)).multilineTextAlignment(.trailing).fontWeight(.medium)
                .textInputAutocapitalization(caps).autocorrectionDisabled()
        }
    }

    private var pages: some View {
        let count = draft.pages.count
        return VStack(spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 14) {
                ForEach(Array(draft.pages.enumerated()), id: \.element.id) { i, p in slot(i, p) }
                ForEach(count..<max(2, count), id: \.self) { i in
                    addMenu {
                        VStack(spacing: 6) {
                            Image(systemName: "plus").font(.title3.weight(.medium))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14, style: .continuous))
                                .aspectRatio(CardMetrics.ratio, contentMode: .fit)
                            caption(i)
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
            if count >= 2 { addMenu { Text("Aggiungi pagina").font(.subheadline.weight(.medium)).foregroundStyle(.secondary).frame(minHeight: 32) } }
        }
    }

    private func caption(_ i: Int) -> some View {
        Text(i == 0 ? "Fronte" : i == 1 ? "Retro" : "Pagina \(i + 1)").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
    }

    private func slot(_ i: Int, _ p: DraftPage) -> some View {
        Menu {
            Button("Raddrizza e pulisci", systemImage: "wand.and.sparkles") { improve(p.id) }
            Button("Scegli un'altra immagine", systemImage: "photo") { replacing = p.id; addPhotos = true }
            Button("Ritaglia a mano", systemImage: "crop") { cropping = p }
            Button("Ruota", systemImage: "rotate.right") {
                change(p.id) { $0.original = Imaging.rotated($0.original); $0.plain = $0.plain.map(Imaging.rotated); $0.image = Imaging.rotated($0.image) }
            }
            if let plain = p.plain { Button("Colori originali", systemImage: "arrow.uturn.backward") { change(p.id) { $0.image = plain; $0.plain = nil } } }
            if i > 0 { Button("Sposta prima", systemImage: "arrow.left") { withAnimation(.spring) { draft.pages.swapAt(i, i - 1) } } }
            Button("Togli", systemImage: "trash", role: .destructive) { withAnimation(.spring) { draft.pages.removeAll { $0.id == p.id } } }
        } label: {
            VStack(spacing: 6) {
                PhotoFace(image: p.image, radius: 14)
                    .aspectRatio(CardMetrics.ratio, contentMode: .fit)
                    .overlay { if reading.contains(p.id) { Sweep().clipShape(.rect(cornerRadius: 14, style: .continuous)).transition(.opacity) } }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { pageFrames[p.id] = $0 }
                caption(i)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Foto \(i + 1), modifica")
    }

    private func addMenu<L: View>(@ViewBuilder _ label: () -> L) -> some View {
        Menu {
            if DocumentScanner.available { Button("Scansiona", systemImage: "camera") { scanning = true } }
            Button("Dalla galleria", systemImage: "photo") { replacing = nil; addPhotos = true }
        } label: { label() }
        .buttonStyle(.plain)
        .accessibilityLabel("Aggiungi una foto")
    }

    private var kindRow: some View {
        row("Tipo", line: false) {
            Menu {
                Picker("Tipo", selection: Binding(get: { draft.doc.kind }, set: { k in kindTouched = true; setKind(k) })) {
                    ForEach(Kind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: draft.doc.kind.symbol)
                    Text(draft.doc.kind.title).contentTransition(.opacity)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .fontWeight(.semibold)
                .frame(minHeight: 48)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var mainRows: some View {
        let k = draft.doc.kind
        text("Intestatario", $draft.doc.holder, slot: .holder)
        if k.isTicket {
            text("Tratta", Binding(get: { draft.doc.route ?? "" }, set: { draft.doc.route = $0.isEmpty ? nil : $0 }), slot: .route)
        }
        text("Numero", $draft.doc.number, slot: .number, caps: .characters)
        if k.usesTaxCode || !draft.doc.taxCode.isEmpty { text("Codice fiscale", $draft.doc.taxCode, slot: .tax, caps: .characters) }
        if k.isTicket || draft.doc.validFrom != nil { date("Valido dal", $draft.doc.validFrom, slot: .from, start: .now) }
        date(k.isTicket ? "Fino al" : "Scadenza", $draft.doc.expiry, slot: .to,
             start: Calendar.current.date(byAdding: k.isTicket ? .month : .year, value: 1, to: .now) ?? .now, line: false)
    }

    private func date(_ label: String, _ value: Binding<Date?>, slot: Slot, start: Date, line: Bool = true) -> some View {
        row(label, slot: slot, line: line) {
            if let d = value.wrappedValue {
                HStack(spacing: 10) {
                    DatePicker(label, selection: Binding(get: { d }, set: { value.wrappedValue = $0 }), displayedComponents: .date).labelsHidden()
                    Button { withAnimation(.smooth) { value.wrappedValue = nil } } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary).frame(width: 28, height: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Togli la data")
                }
            } else {
                Button("Aggiungi") { withAnimation(.smooth) { value.wrappedValue = start } }.fontWeight(.medium).tint(accent)
            }
        }
    }

    private var colorRow: some View {
        HStack(spacing: 0) {
            if let p = draft.doc.photoTint, p.count == 2 { swatch(Tint(p[0], p[1]), on: draft.doc.tint == Tint.fromPhoto, name: "Dalla foto", auto: true) { draft.doc.tint = Tint.fromPhoto } }
            ForEach(Tint.all.indices, id: \.self) { i in
                swatch(Tint.all[i], on: draft.doc.tint == i || (draft.doc.tint == nil && draft.doc.kind.tint == i), name: "Colore \(i + 1)") { draft.doc.tint = i }
            }
        }
        .frame(minHeight: 52)
        .padding(.horizontal, -8)
    }

    private func swatch(_ t: Tint, on: Bool, name: String, auto: Bool = false, pick: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { pick() } } label: {
            Circle().fill(LinearGradient(colors: [t.top, t.bottom], startPoint: .top, endPoint: .bottom))
                .overlay { if auto { Image(systemName: "photo").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) } }
                .frame(width: on ? 30 : 21, height: on ? 30 : 21)
                .frame(maxWidth: .infinity, minHeight: 48).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var moreRows: some View {
        Button { withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { more.toggle() } } label: {
            HStack {
                Text("Altro").foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(more ? 180 : 0))
            }
            .frame(minHeight: 48).contentShape(.rect)
        }
        .buttonStyle(.plain)
        if more {
            Divider()
            text("Nome", $draft.doc.title, hint: draft.doc.kind.title, caps: .sentences)
            text("Codice a barre", codeText, hint: draft.doc.barcode?.value ?? "", caps: .characters)
            if let c = draft.doc.code {
                row("Formato") {
                    Picker("Formato", selection: Binding(get: { c.symbology }, set: { draft.doc.code?.symbology = $0 })) {
                        ForEach(Symbology.allCases, id: \.self) { Text($0.name).tag($0) }
                    }.tint(.primary)
                }
                if CodeImage.make(c) == nil {
                    Text("Questo codice non va bene per il formato scelto.").font(.footnote).foregroundStyle(.secondary).padding(.vertical, 8)
                }
            }
            TextField("Note", text: $draft.doc.notes, axis: .vertical).lineLimit(1...6).padding(.vertical, 13)
        }
    }

    private var codeText: Binding<String> {
        Binding(get: { draft.doc.code?.value ?? "" },
                set: { (v: String) in draft.doc.code = v.isEmpty ? nil : Code(value: v, symbology: draft.doc.code?.symbology ?? BarcodeEncoder.guess(v)) })
    }

    private var deleteButton: some View {
        Button("Elimina documento", role: .destructive) { confirmDelete = true }
            .frame(maxWidth: .infinity, minHeight: 48)
            .confirmationDialog("Eliminare questo documento? Non si può annullare.", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Elimina", role: .destructive) {
                    let doc = draft.doc
                    dismiss(); removed()
                    Task { try? await Task.sleep(for: .milliseconds(450)); withAnimation(.spring) { store.delete(doc) } }
                }
            }
    }

    // MARK: azioni

    private func setKind(_ k: Kind) { withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { draft.doc.kind = k } }

    private func change(_ id: UUID, _ edit: (inout DraftPage) -> Void) {
        guard let i = draft.pages.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.smooth(duration: 0.35)) { edit(&draft.pages[i]) }
    }

    private func add(_ new: [DraftPage]) {
        guard !new.isEmpty else { return }
        withAnimation(.spring) { draft.pages += new }
        Task { await analyze(new.map(\.id)) }
    }

    private func loadPhotos() {
        guard !photos.isEmpty else { return }
        let items = photos
        photos = []
        Task {
            var new: [DraftPage] = []
            for it in items {
                if let d = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: d) {
                    let i = Imaging.upright(img)
                    new.append(DraftPage(original: i, image: i, needsCrop: true))
                }
            }
            if let old = replacing, let i = draft.pages.firstIndex(where: { $0.id == old }), let one = new.first {
                replacing = nil
                withAnimation(.smooth) { draft.pages[i] = one }
                await analyze([one.id])
            } else { add(new) }
        }
    }

    private func improve(_ id: UUID) {
        change(id) { $0.needsCrop = true }
        Task { await tidy(id) }
    }

    /// Ritaglia, raddrizza e pulisce una foto, con la luce che la attraversa.
    private func tidy(_ id: UUID) async {
        guard let p = draft.pages.first(where: { $0.id == id }), p.needsCrop else { return }
        withAnimation(.smooth(duration: 0.2)) { _ = reading.insert(id) }
        var img = p.original
        if let q = await Imaging.findDocument(p.original) { img = Imaging.crop(p.original, q) }
        img = await Imaging.straighten(img)
        let clean = await Imaging.clean(img)
        change(id) { $0.needsCrop = false; $0.plain = img; $0.image = clean }
        withAnimation(.smooth(duration: 0.3)) { _ = reading.remove(id) }
    }

    /// Legge i dati. Riempie solo i campi ancora vuoti.
    private func analyze(_ ids: [UUID]) async {
        Task {
            try? await Task.sleep(for: .seconds(15))
            withAnimation(.smooth) { reading.subtract(ids) }
        }
        for id in ids {
            let began = Date.now
            withAnimation(.smooth(duration: 0.2)) { _ = reading.insert(id) }
            await tidy(id)
            withAnimation(.smooth(duration: 0.2)) { _ = reading.insert(id) }
            guard let img = draft.pages.first(where: { $0.id == id })?.image else { continue }
            let r = await Imaging.read(img)
            if draft.pages.first?.id == id {
                let t = await Imaging.tone(img)
                withAnimation(.smooth) { draft.doc.photoTint = t }
            }
            let left = 0.9 - Date.now.timeIntervalSince(began)
            if left > 0, !calm { try? await Task.sleep(for: .seconds(left)) }
            withAnimation(.smooth(duration: 0.3)) { _ = reading.remove(id) }
            if Task.isCancelled { return }
            found += r.found.map { (page: id, line: $0) }
            await fill(TextParser.parse(found.map(\.line.text)), codes: r.codes)
        }
    }

    private func fill(_ p: Parsed, codes: [Code]) async {
        // Un codice a barre senza altri indizi: è una tessera di un negozio.
        let guess: Kind? = p.kind ?? (codes.isEmpty || draft.doc.kind != .other ? nil : .loyalty)
        if !kindTouched, draft.isNew, let k = guess, k != draft.doc.kind {
            setKind(k)
            try? await Task.sleep(for: .milliseconds(120))  // le righe nuove prendono posto
        }
        if draft.doc.title.isEmpty, !p.title.isEmpty { draft.doc.title = p.title }
        if draft.doc.title.isEmpty, draft.doc.kind == .loyalty || draft.doc.kind == .membership, let front = draft.pages.first?.id {
            draft.doc.title = TextParser.cardName(found.filter { $0.page == front }.map { (text: $0.line.text, height: Double($0.line.box.height)) })
            if !draft.doc.title.isEmpty { withAnimation(.smooth) { more = true } }
        }
        if draft.doc.code == nil, let c = codes.first, !c.value.isEmpty, c.value != draft.doc.taxCode, c.value != p.taxCode,
           ![.identity, .license, .passport].contains(draft.doc.kind) { draft.doc.code = c }

        var new: [Flight] = []
        func put(_ slot: Slot, _ show: String, key: String, _ set: () -> Void) {
            guard !show.isEmpty else { return }
            if !calm, let to = rowFrames[slot] {
                new.append(Flight(slot: slot, text: show, start: origin(key), end: CGPoint(x: to.maxX - 58, y: to.midY), delay: Double(new.count) * 0.11))
                hidden.insert(slot)
            }
            set()
        }
        let d = draft.doc
        if d.holder.isEmpty { put(.holder, p.holder, key: p.holder.components(separatedBy: " ").last ?? "") { draft.doc.holder = p.holder } }
        if d.number.isEmpty { put(.number, p.number, key: p.number) { draft.doc.number = p.number } }
        if d.taxCode.isEmpty { put(.tax, p.taxCode, key: p.taxCode) { draft.doc.taxCode = p.taxCode } }
        if (d.route ?? "").isEmpty { put(.route, p.route, key: p.route) { draft.doc.route = p.route } }
        if d.validFrom == nil, let v = p.validFrom { put(.from, short(v), key: String(short(v).suffix(4))) { draft.doc.validFrom = v } }
        if d.expiry == nil, let v = p.expiry { put(.to, short(v), key: String(short(v).suffix(4))) { draft.doc.expiry = v } }
        guard !new.isEmpty else { return }
        flights = new
        for f in new {
            Task {
                try? await Task.sleep(for: .seconds(f.delay + 0.62))
                withAnimation(.smooth(duration: 0.15)) { _ = hidden.remove(f.slot); flights.removeAll { $0.id == f.id } }
            }
        }
    }

    private func short(_ d: Date) -> String { d.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year().locale(Locale(identifier: "it"))) }

    /// Il punto della foto in cui è stato letto quel dato.
    private func origin(_ key: String) -> CGPoint {
        let k = key.uppercased().replacingOccurrences(of: " ", with: "")
        let hit = found.last { $0.line.text.uppercased().replacingOccurrences(of: " ", with: "").contains(k) }
        guard let id = hit?.page ?? draft.pages.first?.id, let f = pageFrames[id] else { return CGPoint(x: 180, y: 80) }
        let b = hit?.line.box ?? CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        return CGPoint(x: f.minX + b.midX * f.width, y: f.minY + b.midY * f.height)
    }

    private func save() {
        guard !busy else { return }
        busy = true
        let d = draft
        Task {
            do {
                try await store.save(d)
                saved()
                dismiss()
            } catch {
                busy = false
                self.error = "Non sono riuscito a salvare. Controlla lo spazio libero sul telefono."
            }
        }
    }
}

/// Un dato che vola dalla foto alla sua riga.
private struct FlightView: View {
    let text: String, start: CGPoint, end: CGPoint, delay: Double, tint: Color
    @State private var gone = false
    @State private var shown = false
    var body: some View {
        Text(text).font(.system(size: 16, weight: .semibold)).lineLimit(1).fixedSize()
            .foregroundStyle(gone ? Color.primary : Color.white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(tint.opacity(gone ? 0 : 1), in: .capsule)
            .scaleEffect(gone ? 1 : 0.7)
            .opacity(shown ? 1 : 0)
            .position(gone ? end : start)
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.easeOut(duration: 0.12).delay(delay)) { shown = true }
                withAnimation(.spring(response: 0.52, dampingFraction: 0.84).delay(delay + 0.08)) { gone = true }
            }
    }
}

/// La lama di luce che attraversa la foto mentre la leggiamo.
struct Sweep: View {
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        if calm { Color.white.opacity(0.12) }
        else {
            TimelineView(.animation) { t in
                GeometryReader { g in
                    let phase = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1
                    let w: CGFloat = g.size.width * 0.55
                    LinearGradient(colors: [.white.opacity(0), Color(hex: 0xBFE6FF).opacity(0.55), .white.opacity(0.95), .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: w)
                        .offset(x: -w + CGFloat(phase) * (g.size.width + w))
                        .blendMode(.plusLighter)
                }
            }
        }
    }
}
