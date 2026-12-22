import PhotosUI
import SwiftUI

struct DraftPage: Identifiable {
    let id = UUID()
    var file: String?
    var original: UIImage
    var image: UIImage { didSet { file = nil } }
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
    let removed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    @Namespace private var chips
    @State private var kindTouched = false
    @State private var cropping: DraftPage?
    @State private var scanning = false
    @State private var addPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var confirmDelete = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section { pages.listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
                Section { kinds.listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
                Section {
                    field("Nome", draft.doc.kind.title, $draft.doc.title)
                    field("Intestatario", "", $draft.doc.holder).textInputAutocapitalization(.words)
                    field("Numero", "", $draft.doc.number).textInputAutocapitalization(.characters)
                    if draft.doc.kind.usesTaxCode || !draft.doc.taxCode.isEmpty {
                        field("Codice fiscale", "", $draft.doc.taxCode).textInputAutocapitalization(.characters)
                    }
                } footer: {
                    if draft.doc.kind == .payment { Text("Non scrivere mai PIN e CVV, nemmeno nelle note.") }
                }
                Section {
                    Toggle("Scadenza", isOn: Binding(get: { draft.doc.expiry != nil },
                                                      set: { on in withAnimation { draft.doc.expiry = on ? Calendar.current.date(byAdding: .year, value: 1, to: .now) : nil } }))
                    if let e = draft.doc.expiry {
                        DatePicker("Data", selection: Binding(get: { e }, set: { draft.doc.expiry = $0 }), displayedComponents: .date)
                    }
                }
                Section {
                    field("Codice a barre", draft.doc.barcode?.value ?? "", Binding(
                        get: { draft.doc.code?.value ?? "" },
                        set: { v in draft.doc.code = v.isEmpty ? nil : Code(value: v, symbology: draft.doc.code.map(\.symbology) ?? BarcodeEncoder.guess(v)) }))
                    if draft.doc.code != nil {
                        Picker("Formato", selection: Binding(get: { draft.doc.code?.symbology ?? .code128 }, set: { draft.doc.code?.symbology = $0 })) {
                            ForEach(Symbology.allCases, id: \.self) { Text($0.name).tag($0) }
                        }
                        if let c = draft.doc.code, CodeImage.make(c) == nil {
                            Text("Questo numero non va bene per il formato scelto.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Colore") { tints }
                Section { TextField("Note", text: $draft.doc.notes, axis: .vertical).lineLimit(1...6) }
                if !draft.isNew {
                    Section {
                        Button("Elimina documento", role: .destructive) { confirmDelete = true }.frame(maxWidth: .infinity)
                            .confirmationDialog("Eliminare questo documento? Non si può annullare.", isPresented: $confirmDelete, titleVisibility: .visible) {
                                Button("Elimina", role: .destructive) {
                                    let doc = draft.doc
                                    dismiss(); removed()
                                    Task { try? await Task.sleep(for: .milliseconds(450)); withAnimation(.spring) { store.delete(doc) } }
                                }
                            }
                    }
                }
            }
            .navigationTitle(draft.isNew ? "Nuovo" : "Modifica")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salva", systemImage: "checkmark") { save() } }
            }
        }
        .interactiveDismissDisabled(draft.isNew)
        .task { await analyze() }
        .fullScreenCover(item: $cropping) { p in
            CropView(image: p.original) { img in change(p.id) { $0.image = img } }
        }
        .fullScreenCover(isPresented: $scanning) {
            DocumentScanner { imgs in
                scanning = false
                add(imgs.map { let i = Imaging.upright($0); return DraftPage(original: i, image: i) })
            }.ignoresSafeArea()
        }
        .photosPicker(isPresented: $addPhotos, selection: $photos, maxSelectionCount: 6, selectionBehavior: .ordered, matching: .images)
        .onChange(of: photos) {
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
                add(new)
            }
        }
        .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK", role: .cancel) {} }
    }

    private func field(_ label: String, _ hint: String, _ text: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField(label, text: text, prompt: Text(hint)).multilineTextAlignment(.trailing).autocorrectionDisabled()
        }
    }

    // MARK: pagine

    private var pages: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(Array(draft.pages.enumerated()), id: \.element.id) { i, p in
                    Menu {
                        Button("Ritaglia", systemImage: "crop") { cropping = p }
                        Button("Ruota", systemImage: "rotate.right") { change(p.id) { $0.original = Imaging.rotated($0.original); $0.image = Imaging.rotated($0.image) } }
                        if i > 0 { Button("Sposta prima", systemImage: "arrow.left") { withAnimation(.spring) { draft.pages.swapAt(i, i - 1) } } }
                        Button("Togli", systemImage: "trash", role: .destructive) { withAnimation(.spring) { draft.pages.removeAll { $0.id == p.id } } }
                    } label: {
                        Image(uiImage: p.image).resizable().scaledToFit()
                            .frame(height: 140)
                            .clipShape(.rect(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Pagina \(i + 1)")
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
                Menu {
                    if DocumentScanner.available { Button("Scansiona", systemImage: "camera") { scanning = true } }
                    Button("Dalla galleria", systemImage: "photo") { addPhotos = true }
                } label: {
                    Image(systemName: "plus").font(.title2.weight(.medium)).foregroundStyle(.secondary)
                        .frame(width: draft.pages.isEmpty ? 222 : 72, height: 140)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Aggiungi una foto")
            }
            .padding(.horizontal, 4)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private var kinds: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(Kind.allCases) { k in
                        let on = k == draft.doc.kind
                        Button { kindTouched = true; setKind(k) } label: {
                            Label(k.title, systemImage: k.symbol).font(.subheadline.weight(.semibold))
                                .foregroundStyle(on ? .white : .secondary)
                                .padding(.horizontal, 14).frame(height: 44)
                                .background { if on { Capsule().fill(Tint.all[k.tint].top).matchedGeometryEffect(id: "chip", in: chips) } }
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        .id(k)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .onChange(of: draft.doc.kind, initial: true) { _, k in withAnimation(.smooth) { reader.scrollTo(k, anchor: .center) } }
        }
    }

    private var tints: some View {
        HStack(spacing: 0) {
            ForEach(Tint.all.indices, id: \.self) { i in
                let on = (draft.doc.tint ?? draft.doc.kind.tint) == i
                Button { withAnimation(.snappy) { draft.doc.tint = i } } label: {
                    Circle().fill(LinearGradient(colors: [Tint.all[i].top, Tint.all[i].bottom], startPoint: .top, endPoint: .bottom))
                        .frame(width: on ? 30 : 22, height: on ? 30 : 22)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Colore \(i + 1)")
            }
        }
    }

    private func setKind(_ k: Kind) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { draft.doc.kind = k }
    }

    private func change(_ id: UUID, _ edit: (inout DraftPage) -> Void) {
        guard let i = draft.pages.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.smooth(duration: 0.3)) { edit(&draft.pages[i]) }
    }

    private func add(_ new: [DraftPage]) {
        withAnimation(.spring) { draft.pages += new }
        Task { await analyze(only: Set(new.map(\.id))) }
    }

    /// Ritaglia le foto della galleria e legge i dati. Riempie solo i campi ancora vuoti.
    private func analyze(only: Set<UUID>? = nil) async {
        guard draft.isNew || only != nil else { return }
        var lines: [String] = []
        for p in draft.pages where only?.contains(p.id) ?? true {
            var img = p.image
            if p.needsCrop {
                change(p.id) { $0.needsCrop = false }
                if let q = await Imaging.findDocument(p.original) {
                    img = Imaging.crop(p.original, q)
                    change(p.id) { $0.image = img }
                }
            }
            let r = await Imaging.read(img)
            lines += r.lines
            let found = TextParser.parse(lines)
            withAnimation(.smooth) {
                if !kindTouched, draft.isNew, let k = found.kind { draft.doc.kind = k }
                if draft.doc.holder.isEmpty { draft.doc.holder = found.holder }
                if draft.doc.number.isEmpty { draft.doc.number = found.number }
                if draft.doc.taxCode.isEmpty { draft.doc.taxCode = found.taxCode }
                if draft.doc.expiry == nil { draft.doc.expiry = found.expiry }
                if draft.doc.code == nil, let c = r.codes.first, c.value != draft.doc.taxCode, !c.value.isEmpty,
                   ![.identity, .license, .passport].contains(draft.doc.kind) { draft.doc.code = c }
            }
        }
    }

    private func save() {
        do {
            try withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { try store.save(draft) }
            dismiss()
        } catch { self.error = "Non sono riuscito a salvare. Controlla lo spazio libero sul telefono." }
    }
}
