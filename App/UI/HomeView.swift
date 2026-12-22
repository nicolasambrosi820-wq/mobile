import PhotosUI
import SwiftUI

struct HomeView: View {
    @Environment(Store.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var calm

    private final class ScrollBox { var y: CGFloat = 0 }
    @State private var scroll = ScrollBox()
    @State private var selected: UUID?
    /// Mezzi giri fatti dalla carta aperta; "parked" ricorda dove si è fermata ognuna, così si richiude dal lato più corto.
    @State private var turns = 0
    @State private var parked: [UUID: Int] = [:]
    @State private var drag: CGFloat = 0
    @State private var dealt = false
    @State private var pocketGone = false
    @State private var lifted: UUID?
    @State private var liftFrom = 0
    @State private var liftY: CGFloat = 0
    @State private var order: [UUID] = []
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
        if lifted != nil {
            let by = Dictionary(uniqueKeysWithValues: store.docs.map { ($0.id, $0) })
            return order.compactMap { by[$0] }
        }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard searching, !q.isEmpty else { return store.docs }
        return store.docs.filter { "\($0.name) \($0.holder) \($0.number) \($0.kind.title)".localizedStandardContains(q) }
    }

    var body: some View {
        presented
            .sensoryFeedback(.impact(weight: .light), trigger: selected)
            .sensoryFeedback(.selection, trigger: turns)
            .sensoryFeedback(.impact(weight: .medium), trigger: lifted) { $1 != nil }
            .sensoryFeedback(.selection, trigger: order) { _, _ in lifted != nil }
            .onChange(of: Gate.shared.locked) { _, now in
                if now, selected == nil { dealt = false; pocketGone = false } else { sync() }
            }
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
        case .edit(let d): EditorView(draft: d) { parked[d.doc.id] = nil; turns = 0 } removed: { close() }
        case .share(let doc): ShareSheet(doc: doc)
        case .settings: SettingsView()
        }
    }

    private var stack: some View {
        NavigationStack {
            GeometryReader { geo in
                let top = geo.frame(in: .global).minY
                table(geo.size, bottom: geo.safeAreaInsets.bottom, middle: (geo.size.height + geo.safeAreaInsets.bottom - top) / 2)
            }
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

    /// "middle" è il centro dello schermo visto da qui: lì sta la tasca del blocco.
    private func table(_ size: CGSize, bottom: CGFloat, middle: CGFloat) -> some View {
        let w: CGFloat = max(200, min(size.width - 32, 460))
        let h: CGFloat = w / CardMetrics.ratio
        return ZStack(alignment: .top) {
            pile(w: w, h: h, viewport: size.height + bottom, middle: middle)
            if !pocketGone, selected == nil, !store.docs.isEmpty {
                PocketMark.Pocket()
                    .fill(LinearGradient(colors: [Tint.all[0].top, Tint.all[0].bottom], startPoint: .top, endPoint: .bottom))
                    .overlay { PocketMark.Pocket().stroke(.white.opacity(0.35), lineWidth: 1) }
                    .frame(width: 96, height: 96)
                    .offset(y: middle - 48)
                    .transition(.asymmetric(insertion: .identity, removal: .offset(y: 260).combined(with: .opacity)))
                    .allowsHitTesting(false)
            }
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
        return DetailPanel(doc: doc, side: doc.faceIndex(turns)) { i in turns += i - doc.faceIndex(turns) }
            .frame(width: w)
            .padding(.top, h + 26)
            .offset(y: drag)
            .opacity(fade)
            .transition(.asymmetric(insertion: enter, removal: leave))
    }

    // MARK: la pila

    private func pile(w: CGFloat, h: CGFloat, viewport: CGFloat, middle: CGFloat) -> some View {
        let docs = visible
        let step: CGFloat = docs.count <= 2 ? h + 16 : 76
        let tall: CGFloat = docs.isEmpty ? 0 : CGFloat(docs.count - 1) * step + h
        return ScrollView {
            ZStack(alignment: .top) {
                ForEach(Array(docs.enumerated()), id: \.element.id) { i, doc in
                    let mine = doc.id == selected
                    let held = doc.id == lifted
                    let inPocket = !dealt && selected == nil
                    let stagger: Double = Double(min(i, 10))
                    card(doc, mine: mine, w: w, h: h, step: step)
                        .scaleEffect(inPocket ? 0.2 : held ? 1.04 : 1)
                        .offset(y: inPocket ? scroll.y + middle - 8 - h / 2 : held ? CGFloat(liftFrom) * step + liftY : y(i, mine: mine, step: step, viewport: viewport))
                        .animation(held ? nil : .spring(response: 0.36, dampingFraction: 0.8), value: i)
                        .animation(.spring(response: 0.52, dampingFraction: 0.84).delay(mine ? 0 : stagger * 0.018), value: selected)
                        .animation(inPocket ? nil : .spring(response: 0.62, dampingFraction: 0.78).delay(stagger * 0.055), value: dealt)
                        .zIndex(held ? 100 : Double(i))
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, minHeight: tall, alignment: .top)
            .padding(.top, 8)
            .padding(.bottom, 110)
            .animation(.spring(response: 0.5, dampingFraction: 0.85), value: docs.count)
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(selected != nil || lifted != nil)
        .scrollClipDisabled()
        .scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, v in
            if selected == nil { scroll.y = v }
        }
    }

    private func card(_ doc: Doc, mine: Bool, w: CGFloat, h: CGFloat, step: CGFloat) -> some View {
        let half: Int = mine ? turns : parked[doc.id] ?? 0
        let flip: Animation = calm ? .smooth(duration: 0.2) : .spring(response: 0.58, dampingFraction: 0.82)
        let pulled = Double(max(CGFloat(0), drag))
        let shrink: Double = mine ? 1.0 - min(0.08, pulled / 2400.0) : 1.0
        return FlipCard(doc: doc, angle: 180 * Double(half))
            .animation(flip, value: half)
            .frame(width: w, height: h)
            .shadow(color: .black.opacity(lifted == doc.id ? 0.45 : 0.28), radius: lifted == doc.id ? 24 : 14, y: mine || lifted == doc.id ? 12 : -2)
            .matchedTransitionSource(id: doc.id, in: zoom) { $0.clipShape(.rect(cornerRadius: CardMetrics.radius)) }
            .contentShape(.rect)
            .onTapGesture { tap(doc) }
            .gesture(pull, isEnabled: mine)
            .gesture(HoldDrag(enabled: selected == nil && !searching && store.docs.count > 1,
                              began: { lift(doc) }, moved: { move($0, step: step) }, ended: { drop() }))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tap(doc) }
            .scaleEffect(shrink)
    }

    private func y(_ i: Int, mine: Bool, step: CGFloat, viewport: CGFloat) -> CGFloat {
        guard selected != nil else { return CGFloat(i) * step }
        if mine { return scroll.y + (drag > 0 ? drag : drag / 5) }
        return scroll.y + viewport + 40 + CGFloat(i) * 12
    }

    // MARK: ordine a mano

    private func lift(_ doc: Doc) {
        guard let i = store.docs.firstIndex(where: { $0.id == doc.id }) else { return }
        order = store.docs.map(\.id)
        liftFrom = i
        liftY = 0
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { lifted = doc.id }
    }

    private func move(_ by: CGFloat, step: CGFloat) {
        guard let id = lifted, let now = order.firstIndex(of: id) else { return }
        liftY = by
        let spot: CGFloat = CGFloat(liftFrom) + by / step
        let to = min(order.count - 1, max(0, Int(spot.rounded())))
        if to != now { order.remove(at: now); order.insert(id, at: to) }
    }

    private func drop() {
        guard lifted != nil else { return }
        store.reorder(order)
        withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) { lifted = nil; liftY = 0 }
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
        guard selected == nil, lifted == nil, dealt else { return }
        typing = false
        turns = parked[doc.id] ?? 0
        withAnimation(.smooth(duration: 0.4)) { selected = doc.id }
    }

    private func turn(_ doc: Doc, _ by: Int) {
        if doc.faces > 1 { turns += by }
    }

    private func close() {
        if let doc = current {
            // Torna alla faccia digitale girando dalla parte più vicina.
            let i = doc.faceIndex(turns)
            parked[doc.id] = i * 2 > doc.faces ? turns + doc.faces - i : turns - i
        }
        withAnimation(.smooth(duration: 0.4)) { selected = nil; drag = 0 }
    }

    /// Le carte escono dalla tasca e vanno al loro posto.
    private func deal() {
        guard !dealt else { return }
        if calm || store.docs.isEmpty { dealt = true; pocketGone = true; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            dealt = true
            withAnimation(.easeIn(duration: 0.4).delay(0.12)) { pocketGone = true }
        }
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
        Button { cover = .present(doc, max(0, doc.faceIndex(turns) - 1)) } label: {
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
        if !Gate.shared.locked { deal() }
        if let id = router.open, let doc = store.docs.first(where: { $0.id == id }) {
            router.open = nil
            cover = nil; sheet = nil; turns = parked[doc.id] ?? 0
            withAnimation(.smooth(duration: 0.4)) { selected = doc.id; drag = 0 }
        }
        demo()
    }

    private func demo() {
        guard Demo.on, !Demo.shot.isEmpty, !Demo.played else { return }
        Demo.played = true
        let docs = store.docs
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            switch Demo.shot {
            case "detail": tap(docs[0])
            case "code": tap(docs[1]); try? await Task.sleep(for: .seconds(1)); turns = 3
            case "lifted": lift(docs[4]); move(-190, step: 76)
            case "present": tap(docs[0]); try? await Task.sleep(for: .seconds(1)); cover = .present(docs[0], 0)
            case "barcode": tap(docs[1]); try? await Task.sleep(for: .seconds(1)); cover = .present(docs[1], 2)
            case "edit": edit(Doc(id: docs[1].id, kind: .health, holder: "Mario Rossi", number: docs[1].number, taxCode: docs[1].taxCode, expiry: docs[1].expiry, pages: docs[1].pages))
            case "share": sheet = .share(docs[0])
            case "import":
                let i = Demo.tableShot()
                sheet = .edit(Draft(doc: Doc(), pages: [DraftPage(original: i, image: i, needsCrop: true)], isNew: true))
            case "settings": sheet = .settings
            case "bus": tap(docs[5])
            case "tour":
                tap(docs[2]); try? await Task.sleep(for: .seconds(1.6)); turn(docs[2], 1)
                try? await Task.sleep(for: .seconds(1.2)); close()
                try? await Task.sleep(for: .seconds(1.2)); lift(docs[4])
                for k in 1...24 { move(CGFloat(k) * -10, step: 76); try? await Task.sleep(for: .milliseconds(40)) }
                try? await Task.sleep(for: .milliseconds(500)); drop()
            default: break
            }
        }
    }
}

/// Tieni premuto e trascina, senza disturbare lo scorrimento.
struct HoldDrag: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let began: () -> Void
    let moved: (CGFloat) -> Void
    let ended: () -> Void

    final class Start { var y: CGFloat = 0 }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Start { Start() }
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let r = UILongPressGestureRecognizer()
        r.minimumPressDuration = 0.3
        r.isEnabled = enabled
        return r
    }
    func updateUIGestureRecognizer(_ r: UILongPressGestureRecognizer, context: Context) {
        if r.isEnabled != enabled { r.isEnabled = enabled }
    }
    func handleUIGestureRecognizerAction(_ r: UILongPressGestureRecognizer, context: Context) {
        let y = r.location(in: nil).y
        switch r.state {
        case .began: context.coordinator.y = y; began()
        case .changed: moved(y - context.coordinator.y)
        case .ended, .cancelled, .failed: ended()
        default: break
        }
    }
}

// MARK: dettaglio

struct DetailPanel: View {
    let doc: Doc
    let side: Int
    let pick: (Int) -> Void
    @State private var copied: String?

    private var rows: [(String, String, String)] {
        var r: [(String, String, String)] = []
        if !doc.holder.isEmpty { r.append(("Intestatario", doc.holder, doc.holder)) }
        if !doc.number.isEmpty { r.append(("Numero", doc.maskedNumber, doc.number)) }
        if !doc.taxCode.isEmpty { r.append(("Codice fiscale", doc.taxCode, doc.taxCode)) }
        if let v = doc.route, !v.isEmpty { r.append(("Tratta", v, v)) }
        if let e = doc.validFrom {
            let s = e.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "it")))
            r.append(("Valido dal", s, s))
        }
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
                if doc.faces > 1 {
                    HStack(spacing: 22) {
                        ForEach(0..<doc.faces, id: \.self) { i in
                            Button { pick(i) } label: {
                                Text(doc.faceName(i)).font(.subheadline.weight(.semibold))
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
