import PhotosUI
import SwiftUI

struct HomeView: View {
    @Environment(Store.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var calm

    private final class ScrollBox { var y: CGFloat = 0 }
    @State private var scroll = ScrollBox()
    @State private var selected: UUID?
    /// Lato mostrato dalla carta aperta: 0 è quello digitale.
    @State private var side = 0
    @State private var drag: CGFloat = 0
    /// Resta davanti alle altre finché non è tornata al suo posto.
    @State private var front: UUID?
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
            .sensoryFeedback(.selection, trigger: side)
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
        case .edit(let d): EditorView(draft: d) { side = 0 } removed: { close() }
        case .share(let doc): ShareSheet(doc: doc)
        case .settings: SettingsView()
        }
    }

    private var stack: some View {
        GeometryReader { geo in
            let full = CGSize(width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                              height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
            ZStack(alignment: .top) {
                Backdrop()
                pile(full, geo.safeAreaInsets)
                // Sotto l'orario le carte sfumano, non si scontrano con le icone.
                LinearGradient(stops: [.init(color: Color(hex: 0x050507), location: 0.55), .init(color: Color(hex: 0x050507).opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: geo.safeAreaInsets.top + 14)
                    .opacity(selected == nil && front == nil ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: selected)
                    .allowsHitTesting(false)
                if !pocketGone, selected == nil, !store.docs.isEmpty { pocket.offset(y: full.height / 2 - 48) }
                if store.loaded, store.docs.isEmpty { empty.frame(width: full.width, height: full.height) }
                if selected == nil {
                    homeControls
                        .padding(.bottom, max(12, geo.safeAreaInsets.bottom))
                        .frame(width: full.width, height: full.height, alignment: .bottom)
                        .transition(.opacity.combined(with: .offset(y: 40)))
                }
            }
            .frame(width: full.width, height: full.height)
            .ignoresSafeArea()
        }
        .statusBarHidden(false)
    }

    private var pocket: some View {
        PocketMark.Pocket()
            .fill(LinearGradient(colors: [Tint.all[0].top, Tint.all[0].bottom], startPoint: .top, endPoint: .bottom))
            .overlay { PocketMark.Pocket().stroke(.white.opacity(0.35), lineWidth: 1) }
            .frame(width: 96, height: 96)
            .transition(.asymmetric(insertion: .identity, removal: .offset(y: 260).combined(with: .opacity)))
            .allowsHitTesting(false)
    }

    // MARK: la pila

    private func pile(_ screen: CGSize, _ insets: EdgeInsets) -> some View {
        let docs = visible
        let w: CGFloat = min(screen.width - 28, 480)
        let h: CGFloat = CardMetrics.closed
        let base: CGFloat = insets.top + 92
        let room: CGFloat = screen.height - base - h - max(12, insets.bottom) - 78
        // Se ci stanno, le carte si avvicinano quel tanto che basta per vederle tutte senza scorrere.
        let step: CGFloat = docs.count <= 2 ? h + 44 : min(108, max(70, room / CGFloat(docs.count - 1)))
        let tall: CGFloat = base + (docs.isEmpty ? 0 : CGFloat(docs.count - 1) * step + h) + 130
        return ScrollView {
            ZStack(alignment: .top) {
                Text("Tasca").font(.system(size: 36, weight: .bold)).tracking(-0.9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 24)
                    .offset(y: insets.top + 14)
                    .opacity(selected == nil && dealt || store.docs.isEmpty ? 1 : 0)
                    .animation(.smooth(duration: 0.3), value: dealt)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(docs.enumerated()), id: \.element.id) { i, doc in
                    let mine = doc.id == selected
                    let held = doc.id == lifted
                    let inPocket = !dealt && selected == nil
                    let stagger: Double = Double(min(i, 10))
                    let rest: CGFloat = base + CGFloat(i) * step
                    let spot: CGFloat = inPocket ? scroll.y + (screen.height - h) / 2
                        : held ? base + CGFloat(liftFrom) * step + liftY
                        : mine ? scroll.y + (drag > 0 ? drag * 0.7 : drag / 6) : rest
                    card(doc, mine: mine, step: step, closed: CGSize(width: w, height: doc.hero == .skin ? w / CardMetrics.ratio : h), screen: screen, insets: insets)
                        .scaleEffect(inPocket ? 0.2 : held ? 1.03 : mine ? 1 - min(0.12, max(0, drag) / 1600) : 1)
                        .offset(y: spot)
                        .animation(held ? nil : .spring(response: 0.36, dampingFraction: 0.8), value: i)
                        .animation(inPocket ? nil : .spring(response: 0.62, dampingFraction: 0.78).delay(stagger * 0.055), value: dealt)
                        .zIndex(held || mine ? 100 : front == doc.id ? 99 : Double(i))
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, minHeight: tall, alignment: .top)
            .animation(.spring(response: 0.5, dampingFraction: 0.85), value: docs.count)
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(selected != nil || lifted != nil)
        .scrollClipDisabled()
        .scrollDismissesKeyboard(.interactively)
        .ignoresSafeArea()
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, v in
            if selected == nil { scroll.y = v }
        }
    }

    private func card(_ doc: Doc, mine: Bool, step: CGFloat, closed: CGSize, screen: CGSize, insets: EdgeInsets) -> some View {
        PassView(doc: doc, open: mine, progress: mine ? 1 : 0, closed: closed, screen: screen, insets: insets, side: mine || front == doc.id ? side : 0, glass: glass,
                 pick: { i in withAnimation(.spring(response: 0.48, dampingFraction: 0.84)) { side = i } },
                 close: { close() },
                 show: { if !doc.sides.isEmpty { cover = .present(doc, doc.presentIndex(side)) } },
                 share: { share(doc) }, edit: { edit(doc) })
            .clipShape(.rect(cornerRadius: mine && drag > 0 ? 48 : 0, style: .continuous).inset(by: mine ? 0 : -140))
            .matchedTransitionSource(id: doc.id, in: zoom)
            .contentShape(.rect)
            .onTapGesture { tap(doc) }
            .gesture(pull, isEnabled: mine)
            .gesture(HoldDrag(enabled: selected == nil && !searching && store.docs.count > 1,
                              began: { lift(doc) }, moved: { move($0, step: step) }, ended: { drop() }))
            .accessibilityAction(named: doc.name) { tap(doc) }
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
        DragGesture(minimumDistance: 16)
            .onChanged { g in if abs(g.translation.height) > abs(g.translation.width) || drag != 0 { drag = g.translation.height } }
            .onEnded { g in
                let t = g.translation
                if drag != 0 {
                    if t.height > 120 || g.predictedEndTranslation.height > 340 { close() }
                    else { withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { drag = 0 } }
                } else if abs(t.width) > 40, let doc = current {
                    let to = min(doc.faces - 1, max(0, side + (t.width < 0 ? 1 : -1)))
                    withAnimation(.spring(response: 0.48, dampingFraction: 0.84)) { side = to }
                }
            }
    }

    private func tap(_ doc: Doc) {
        guard selected == nil, lifted == nil, dealt else { return }
        typing = false
        side = 0
        front = doc.id
        withAnimation(calm ? .smooth(duration: 0.25) : .spring(response: 0.56, dampingFraction: 0.86)) { selected = doc.id }
    }

    private func close() {
        withAnimation(calm ? .smooth(duration: 0.25) : .spring(response: 0.52, dampingFraction: 0.86)) { selected = nil; side = 0; drag = 0 } completion: {
            if selected == nil { front = nil; side = 0 }
        }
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

    private var homeControls: some View {
        GlassEffectContainer(spacing: 14) {
            HStack(spacing: 14) { if searching { searchBar } else { homeBar } }.padding(.horizontal, 16)
        }
        .opacity(store.loaded ? 1 : 0)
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
            Label("Aggiungi", systemImage: "plus").font(.headline).frame(width: 170, height: 56).contentShape(.capsule)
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
            cover = nil; sheet = nil; front = doc.id; side = 0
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
            case "code": tap(docs[1]); try? await Task.sleep(for: .seconds(1)); side = 1
            case "lifted": lift(docs[4]); move(-190, step: 76)
            case "present": tap(docs[0]); try? await Task.sleep(for: .seconds(1)); cover = .present(docs[0], 0)
            case "barcode": tap(docs[1]); try? await Task.sleep(for: .seconds(1)); cover = .present(docs[1], 2)
            case "edit": edit(Doc(id: docs[1].id, kind: .health, holder: "Mario Rossi", number: docs[1].number, taxCode: docs[1].taxCode, expiry: docs[1].expiry, pages: docs[1].pages))
            case "share": sheet = .share(docs[0])
            case "import":
                let i = Demo.tableShot()
                sheet = .edit(Draft(doc: Doc(), pages: [DraftPage(original: i, image: i, needsCrop: true)], isNew: true))
            case "settings": sheet = .settings
            case "loyal": tap(docs[4])
            case "bus": tap(docs[5])
            case "tour":
                tap(docs[2]); try? await Task.sleep(for: .seconds(1.6)); withAnimation(.spring) { side = 1 }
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
