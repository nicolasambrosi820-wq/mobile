import PhotosUI
import SwiftUI

struct HomeView: View {
    @Environment(Store.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var calm

    private final class ScrollBox { var y: CGFloat = 0 }
    @State private var scroll = ScrollBox()
    @State private var selected: UUID?
    @State private var side = 0
    @State private var drag: CGFloat = 0
    @State private var dealt = false
    @State private var searching = false
    @State private var query = ""
    @FocusState private var typing: Bool
    @Namespace private var glass
    @Namespace private var zoom

    private enum Cover: Identifiable {
        case scan, code, present(Doc, Int)
        var id: String { switch self { case .scan: "scan"; case .code: "code"; case .present: "present" } }
    }
    private enum Sheet: Identifiable {
        case edit(Draft), share(Doc), settings
        var id: String { switch self { case .edit(let d): d.id.uuidString; case .share: "share"; case .settings: "settings" } }
    }
    @State private var cover: Cover?
    @State private var sheet: Sheet?
    @State private var pending: Draft?
    @State private var pickPhotos = false
    @State private var pickFile = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var alert: String?

    private var current: Doc? { store.docs.first { $0.id == selected } }
    private var visible: [Doc] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard searching, !q.isEmpty else { return store.docs }
        return store.docs.filter { "\($0.name) \($0.holder) \($0.number) \($0.kind.title)".localizedStandardContains(q) }
    }

    var body: some View {
        presented
            .sensoryFeedback(.impact(weight: .light), trigger: selected)
            .sensoryFeedback(.selection, trigger: side)
            .onAppear { Tilt.shared.start(); sync() }
            .onChange(of: store.loaded) { sync() }
            .onChange(of: router.open) { sync() }
            .onChange(of: photos) { importPhotos() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in Tilt.shared.stop() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in Tilt.shared.start() }
    }

    private var alertText: String { alert ?? store.problem ?? "" }
    private var alertShown: Binding<Bool> {
        Binding(get: { alert != nil || store.problem != nil },
                set: { (on: Bool) in if !on { alert = nil; store.problem = nil } })
    }

    private var presented: some View {
        stack
            .photosPicker(isPresented: $pickPhotos, selection: $photos, maxSelectionCount: 6, selectionBehavior: .ordered, matching: .images)
            .fileImporter(isPresented: $pickFile, allowedContentTypes: [.pdf, .image]) { importFile($0) }
            .fullScreenCover(item: $cover, onDismiss: flush) { coverView($0) }
            .sheet(item: $sheet) { sheetView($0) }
            .alert(alertText, isPresented: alertShown) { Button("OK", role: .cancel) {} }
    }

    @ViewBuilder private func coverView(_ c: Cover) -> some View {
        switch c {
        case .scan: DocumentScanner { imgs in finishScan(imgs) }.ignoresSafeArea()
        case .code: CodeScanner { code in finishCode(code) }
        case .present(let doc, let i):
            PresentView(doc: doc, index: i).navigationTransition(.zoom(sourceID: doc.id, in: zoom))
        }
    }

    @ViewBuilder private func sheetView(_ s: Sheet) -> some View {
        switch s {
        case .edit(let d): EditorView(draft: d) { close() }
        case .share(let doc): ShareSheet(doc: doc)
        case .settings: SettingsView()
        }
    }

    private var stack: some View {
        NavigationStack {
            GeometryReader { geo in table(geo.size, bottom: geo.safeAreaInsets.bottom) }
                .background { Backdrop(tint: backdropTint) }
                .overlay(alignment: .bottom) { bar }
                .navigationTitle(selected == nil ? "Tasca" : "")
                .toolbarTitleDisplayMode(.inlineLarge)
                .toolbar {
                    if selected != nil {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Chiudi", systemImage: "xmark") { close() }
                        }
                    }
                }
        }
    }

    private var backdropTint: Tint { (current ?? visible.first)?.palette ?? Tint.all[0] }

    private func table(_ size: CGSize, bottom: CGFloat) -> some View {
        let w: CGFloat = max(200, min(size.width - 32, 460))
        let h: CGFloat = w / CardMetrics.ratio
        return ZStack(alignment: .top) {
            pile(w: w, h: h, viewport: size.height + bottom)
            if let doc = current { panel(doc, w: w, h: h) }
            if store.loaded, store.docs.isEmpty { empty }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func panel(_ doc: Doc, w: CGFloat, h: CGFloat) -> some View {
        let enter: AnyTransition = .opacity.combined(with: .offset(y: 60)).animation(.smooth(duration: 0.42).delay(0.12))
        let leave: AnyTransition = .opacity.animation(.easeOut(duration: 0.14))
        let pulled = Double(max(CGFloat(0), drag))
        let fade: Double = 1.0 - min(1.0, pulled / 160.0)
        return DetailPanel(doc: doc, side: $side)
            .frame(width: w)
            .padding(.top, h + 26)
            .offset(y: drag)
            .opacity(fade)
            .transition(.asymmetric(insertion: enter, removal: leave))
    }

    // MARK: la pila

    private func pile(w: CGFloat, h: CGFloat, viewport: CGFloat) -> some View {
        let docs = visible
        let step: CGFloat = docs.count <= 2 ? h + 16 : 76
        let tall: CGFloat = docs.isEmpty ? 0 : CGFloat(docs.count - 1) * step + h
        return ScrollView {
            ZStack(alignment: .top) {
                ForEach(Array(docs.enumerated()), id: \.element.id) { i, doc in
                    let mine = doc.id == selected
                    card(doc, mine: mine, w: w, h: h)
                        .offset(y: y(i, mine: mine, step: step, viewport: viewport))
                        .animation(.spring(response: 0.52, dampingFraction: 0.84).delay(mine ? 0 : Double(min(i, 10)) * 0.018), value: selected)
                        .animation(.spring(response: 0.7, dampingFraction: 0.8).delay(Double(min(i, 10)) * 0.045), value: dealt)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, minHeight: tall, alignment: .top)
            .padding(.top, 8)
            .padding(.bottom, 110)
            .animation(.spring(response: 0.5, dampingFraction: 0.85), value: docs.map(\.id))
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(selected != nil)
        .scrollClipDisabled()
        .scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, v in
            if selected == nil { scroll.y = v }
        }
    }

    private func card(_ doc: Doc, mine: Bool, w: CGFloat, h: CGFloat) -> some View {
        let angle: Double = mine && !doc.sides.isEmpty ? 180 * Double(side + 1) : 0
        let lift: Animation = calm ? .smooth(duration: 0.2) : .spring(response: 0.62, dampingFraction: 0.84)
        let flip: Animation = calm ? .smooth(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.82)
        let pulled = Double(max(CGFloat(0), drag))
        let shrink: Double = mine ? 1.0 - min(0.08, pulled / 2400.0) : 1.0
        return FlipCard(doc: doc, angle: angle)
            .animation(lift, value: mine)
            .animation(flip, value: side)
            .frame(width: w, height: h)
            .shadow(color: .black.opacity(0.28), radius: 14, y: mine ? 12 : -2)
            .matchedTransitionSource(id: doc.id, in: zoom) { $0.clipShape(.rect(cornerRadius: CardMetrics.radius)) }
            .contentShape(.contextMenuPreview, .rect(cornerRadius: CardMetrics.radius))
            .contentShape(.rect)
            .onTapGesture { tap(doc) }
            .gesture(pull, isEnabled: mine)
            .contextMenu { if selected == nil { menu(doc) } }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tap(doc) }
            .scaleEffect(shrink)
    }

    private func y(_ i: Int, mine: Bool, step: CGFloat, viewport: CGFloat) -> CGFloat {
        if !dealt { return viewport + CGFloat(i) * 40 }
        guard selected != nil else { return CGFloat(i) * step }
        if mine { return scroll.y + (drag > 0 ? drag : drag / 5) }
        return scroll.y + viewport + 40 + CGFloat(i) * 12
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { g in if abs(g.translation.height) > abs(g.translation.width) || drag != 0 { drag = g.translation.height } }
            .onEnded { g in
                let t = g.translation
                if drag != 0 {
                    if t.height > 110 || g.predictedEndTranslation.height > 320 { close() }
                    else { withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { drag = 0 } }
                } else if abs(t.width) > 40, let doc = current { turn(doc, t.width < 0 ? 1 : -1) }
            }
    }

    private func tap(_ doc: Doc) {
        if selected == doc.id { turn(doc, 1); return }
        guard selected == nil else { return }
        typing = false
        side = 0
        withAnimation(.smooth(duration: 0.4)) { selected = doc.id }
    }

    private func turn(_ doc: Doc, _ by: Int) {
        let n = doc.sides.count
        guard n > 1 else { return }
        side = (side + by + n) % n
    }

    private func close() {
        withAnimation(.smooth(duration: 0.4)) { selected = nil; drag = 0 }
    }

    @ViewBuilder private func menu(_ doc: Doc) -> some View {
        Button("Modifica", systemImage: "slider.horizontal.3") { edit(doc) }
        if store.docs.first?.id != doc.id {
            Button("Metti in cima", systemImage: "arrow.up.to.line") { store.moveToTop(doc) }
        }
        Button("Condividi", systemImage: "square.and.arrow.up") { share(doc) }
    }

    private var empty: some View {
        VStack(spacing: 22) {
            PocketMark().frame(width: 120, height: 120)
            VStack(spacing: 6) {
                Text("Metti in tasca il primo documento").font(.title3.weight(.semibold))
                Text("Scansionalo o prendi la foto che hai già.").foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 80)
        .transition(.opacity)
    }

    // MARK: barra in basso

    private var bar: some View {
        GlassEffectContainer(spacing: 14) {
            HStack(spacing: 14) {
                if let doc = current { detailBar(doc) } else if searching { searchBar } else { homeBar }
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 8)
        .opacity(store.loaded ? 1 : 0)
    }

    @ViewBuilder private func detailBar(_ doc: Doc) -> some View {
        round("square.and.arrow.up", "Condividi", id: "left") { share(doc) }
            .disabled(doc.pages.isEmpty)
        Button { cover = .present(doc, side) } label: {
            Text("Mostra").font(.headline).foregroundStyle(.white).frame(width: 150, height: 56)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(doc.palette.top).interactive(), in: .capsule)
        .glassEffectID("main", in: glass)
        .disabled(doc.sides.isEmpty)
        round("slider.horizontal.3", "Modifica", id: "right") { edit(doc) }
    }

    @ViewBuilder private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Cerca", text: $query).focused($typing).submitLabel(.done).autocorrectionDisabled()
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: 360).frame(height: 56)
        .glassEffect(.regular.interactive(), in: .capsule)
        .glassEffectID("left", in: glass)
        round("xmark", "Chiudi la ricerca", id: "right") {
            typing = false
            withAnimation(.bouncy(duration: 0.45)) { searching = false; query = "" }
        }
    }

    @ViewBuilder private var homeBar: some View {
        round("magnifyingglass", "Cerca", id: "left") {
            withAnimation(.bouncy(duration: 0.45)) { searching = true }
            typing = true
        }
        Menu { addMenu } label: {
            Label("Aggiungi", systemImage: "plus").font(.headline).frame(width: 150, height: 56).contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .glassEffectID("main", in: glass)
        round("gearshape", "Impostazioni", id: "right") { sheet = .settings }
    }

    private func round(_ symbol: String, _ label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 19, weight: .medium)).frame(width: 56, height: 56).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .glassEffectID(id, in: glass)
        .accessibilityLabel(label)
    }

    @ViewBuilder private var addMenu: some View {
        Button("Scansiona", systemImage: "camera") {
            if DocumentScanner.available { cover = .scan } else { alert = "La fotocamera non è disponibile." }
        }
        Button("Dalla galleria", systemImage: "photo") { photos = []; pickPhotos = true }
        Button("Da un file", systemImage: "folder") { pickFile = true }
        Button("Codice a barre", systemImage: "barcode.viewfinder") {
            if CodeScanner.available { cover = .code } else { alert = "La fotocamera non è disponibile. Puoi scrivere il codice a mano da Modifica." }
        }
    }

    // MARK: aggiunta

    private func edit(_ doc: Doc) {
        let pages = doc.pages.compactMap { f in store.image(f).map { DraftPage(file: f, original: $0, image: $0) } }
        guard pages.count == doc.pages.count else { alert = "Non riesco a leggere le foto di questo documento."; return }
        sheet = .edit(Draft(doc: doc, pages: pages))
    }

    private func share(_ doc: Doc) { sheet = .share(doc) }

    private func flush() {
        if let p = pending { pending = nil; sheet = .edit(p) }
    }

    private func finishScan(_ imgs: [UIImage]) {
        if !imgs.isEmpty {
            pending = Draft(doc: Doc(), pages: imgs.map { let i = Imaging.upright($0); return DraftPage(original: i, image: i) }, isNew: true)
        }
        cover = nil
    }

    private func finishCode(_ code: Code?) {
        if let code { pending = Draft(doc: Doc(kind: .loyalty, code: code), pages: [], isNew: true) }
        cover = nil
    }

    private func importPhotos() {
        guard !photos.isEmpty else { return }
        let items = photos
        Task {
            var pages: [DraftPage] = []
            for it in items {
                if let d = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: d) {
                    let i = Imaging.upright(img)
                    pages.append(DraftPage(original: i, image: i, needsCrop: true))
                }
            }
            try? await Task.sleep(for: .milliseconds(250))
            photos = []
            if pages.isEmpty { alert = "Non sono riuscito ad aprire la foto."; return }
            sheet = .edit(Draft(doc: Doc(), pages: pages, isNew: true))
        }
    }

    private func importFile(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { alert = "Non riesco ad aprire questo file."; return }
        var pages: [DraftPage] = []
        if let img = UIImage(data: data) {
            let i = Imaging.upright(img)
            pages = [DraftPage(original: i, image: i, needsCrop: true)]
        } else if let provider = CGDataProvider(data: data as CFData), let pdf = CGPDFDocument(provider), pdf.numberOfPages > 0 {
            for n in 1...min(pdf.numberOfPages, 12) {
                guard let p = pdf.page(at: n) else { continue }
                let i = Self.render(p)
                pages.append(DraftPage(original: i, image: i))
            }
            if pdf.numberOfPages > 12 { alert = "Ho preso le prime 12 pagine." }
        }
        if pages.isEmpty { alert = "Questo file non è una foto o un PDF leggibile."; return }
        sheet = .edit(Draft(doc: Doc(), pages: pages, isNew: true))
    }

    private static func render(_ p: CGPDFPage) -> UIImage {
        var box = p.getBoxRect(.cropBox).size
        if p.rotationAngle % 180 != 0 { box = CGSize(width: box.height, height: box.width) }
        let k = 2000 / max(box.width, box.height, 1), size = CGSize(width: box.width * k, height: box.height * k)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: size, format: f).image { c in
            UIColor.white.setFill(); c.fill(CGRect(origin: .zero, size: size))
            c.cgContext.translateBy(x: 0, y: size.height); c.cgContext.scaleBy(x: k, y: -k)
            c.cgContext.concatenate(p.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: box), rotate: 0, preserveAspectRatio: true))
            c.cgContext.drawPDFPage(p)
        }
    }

    private func sync() {
        guard store.loaded else { return }
        if !dealt { DispatchQueue.main.async { dealt = true } }
        if let id = router.open, let doc = store.docs.first(where: { $0.id == id }) {
            router.open = nil
            cover = nil; sheet = nil; side = 0
            withAnimation(.smooth(duration: 0.4)) { selected = doc.id; drag = 0 }
        }
        demo()
    }

    private func demo() {
        guard Demo.on, !Demo.shot.isEmpty, selected == nil, sheet == nil else { return }
        let docs = store.docs
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            switch Demo.shot {
            case "detail": tap(docs[0])
            case "code": tap(docs[1]); try? await Task.sleep(for: .seconds(1)); side = 2
            case "present": tap(docs[0]); try? await Task.sleep(for: .seconds(1)); cover = .present(docs[0], 0)
            case "barcode": tap(docs[1]); try? await Task.sleep(for: .seconds(1)); cover = .present(docs[1], 2)
            case "edit": edit(Doc(id: docs[1].id, kind: .health, holder: "Mario Rossi", number: docs[1].number, taxCode: docs[1].taxCode, expiry: docs[1].expiry, pages: docs[1].pages))
            case "share": sheet = .share(docs[0])
            case "import":
                let i = Demo.tableShot()
                sheet = .edit(Draft(doc: Doc(), pages: [DraftPage(original: i, image: i, needsCrop: true)], isNew: true))
            case "settings": sheet = .settings
            case "tour":
                tap(docs[2]); try? await Task.sleep(for: .seconds(1.6)); turn(docs[2], 1)
                try? await Task.sleep(for: .seconds(1.4)); close()
            default: break
            }
        }
    }
}

// MARK: dettaglio

struct DetailPanel: View {
    let doc: Doc
    @Binding var side: Int
    @State private var copied: String?

    private var rows: [(String, String, String)] {
        var r: [(String, String, String)] = []
        if !doc.holder.isEmpty { r.append(("Intestatario", doc.holder, doc.holder)) }
        if !doc.number.isEmpty { r.append(("Numero", doc.maskedNumber, doc.number)) }
        if !doc.taxCode.isEmpty { r.append(("Codice fiscale", doc.taxCode, doc.taxCode)) }
        if let e = doc.expiry {
            let s = e.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "it")))
            r.append((doc.daysLeft ?? 0 < 0 ? "Scaduta il" : "Scade il", s, s))
        }
        if !doc.notes.isEmpty { r.append(("Note", doc.notes, doc.notes)) }
        return r
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if doc.sides.count > 1 {
                    HStack(spacing: 22) {
                        ForEach(doc.sides.indices, id: \.self) { i in
                            Button { side = i } label: {
                                Text(doc.sideName(i)).font(.subheadline.weight(.semibold))
                                    .foregroundStyle(i == side ? .primary : .secondary)
                                    .frame(minHeight: 32)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(i == side ? .isSelected : [])
                        }
                    }
                    .animation(.smooth(duration: 0.25), value: side)
                }
                if !rows.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                            if i > 0 { Divider().padding(.leading, 20) }
                            row(r)
                        }
                    }
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: .rect(cornerRadius: 28))
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 100)
        }
        .padding(.horizontal, -24)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .sensoryFeedback(.success, trigger: copied) { $1 != nil }
    }

    private func row(_ r: (String, String, String)) -> some View {
        Button {
            UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: r.2]], options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(120)])
            withAnimation(.snappy) { copied = r.0 }
            Task { try? await Task.sleep(for: .seconds(1.4)); if copied == r.0 { withAnimation(.smooth) { copied = nil } } }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.0).font(.footnote).foregroundStyle(.secondary)
                    Text(r.1).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: copied == r.0 ? "checkmark" : "square.on.square")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(copied == r.0 ? .primary : .tertiary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.horizontal, 20).padding(.vertical, 11)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Copia")
    }
}
