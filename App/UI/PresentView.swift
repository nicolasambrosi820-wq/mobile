import SwiftUI

/// Schermo intero, luminosità al massimo, schermo che non si spegne.
struct PresentView: View {
    let doc: Doc
    @State var index: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    @State private var before: CGFloat?
    @State private var chrome = true

    private var ink: Color {
        if index < doc.sides.count, case .code = doc.sides[index] { return .black }
        return .white
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(Array(doc.sides.enumerated()), id: \.offset) { i, s in
                    Group {
                        switch s {
                        case .photo(let f): if let img = store.image(f) { ZoomPhoto(image: img) }
                        case .code(let c): BigCode(code: c)
                        }
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .onTapGesture { withAnimation(.smooth(duration: 0.25)) { chrome.toggle() } }
        }
        .overlay(alignment: .topTrailing) {
            if chrome {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(ink).frame(width: 48, height: 48).contentShape(.circle)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .padding(.trailing, 16)
                .transition(.opacity)
                .accessibilityLabel("Chiudi")
            }
        }
        .overlay(alignment: .bottom) {
            if chrome, doc.sides.count > 1 {
                HStack(spacing: 4) {
                    ForEach(doc.sides.indices, id: \.self) { i in
                        Button { withAnimation(.smooth) { index = i } } label: {
                            Text(doc.sideName(i)).font(.subheadline.weight(.semibold))
                                .foregroundStyle(ink.opacity(i == index ? 1 : 0.55))
                                .padding(.horizontal, 14).frame(height: 44).contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 8)
                .transition(.opacity)
            }
        }
        .environment(\.colorScheme, ink == .black ? .light : .dark)
        .statusBarHidden()
        .onAppear(perform: bright)
        .onDisappear(perform: restore)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in restore() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in bright() }
    }

    private func bright() {
        guard before == nil else { return }
        before = UIScreen.main.brightness
        UIScreen.main.brightness = 1
        UIApplication.shared.isIdleTimerDisabled = true
    }
    private func restore() {
        if let b = before { UIScreen.main.brightness = b; before = nil }
        UIApplication.shared.isIdleTimerDisabled = false
    }
}

/// Un documento orizzontale su un telefono verticale viene ruotato per riempire lo schermo.
private struct Turned<C: View>: View {
    let landscape: Bool
    @ViewBuilder var content: C
    var body: some View {
        GeometryReader { g in
            let turn = landscape && g.size.height > g.size.width
            content
                .frame(width: turn ? g.size.height : g.size.width, height: turn ? g.size.width : g.size.height)
                .rotationEffect(.degrees(turn ? 90 : 0))
                .position(x: g.size.width / 2, y: g.size.height / 2)
        }
    }
}

private struct ZoomPhoto: View {
    let image: UIImage
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var pan: CGSize = .zero

    var body: some View {
        Turned(landscape: image.size.width > image.size.height) {
            Image(uiImage: image).resizable().scaledToFit()
                .clipShape(.rect(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 60).padding(.vertical, 14)
        }
        .scaleEffect(max(0.8, scale * pinch))
        .offset(x: offset.width + pan.width, y: offset.height + pan.height)
        .contentShape(.rect)
        .gesture(DragGesture().updating($pan) { v, s, _ in s = v.translation }
            .onEnded { v in offset.width += v.translation.width; offset.height += v.translation.height }, isEnabled: scale > 1)
        .simultaneousGesture(MagnifyGesture().updating($pinch) { v, s, _ in s = v.magnification }
            .onEnded { v in
                let s = min(6, scale * v.magnification)
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { scale = max(1, s); if s <= 1 { offset = .zero } }
            })
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { scale = scale > 1 ? 1 : 2.4; offset = .zero }
        })
    }
}

private struct BigCode: View {
    let code: Code
    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            if code.symbology.is2D && code.symbology != .pdf417 {
                VStack(spacing: 20) { CodeView(code: code).frame(maxWidth: 320, maxHeight: 320); label }.padding(32)
            } else {
                Turned(landscape: true) {
                    VStack(spacing: 18) { CodeView(code: code).frame(maxHeight: 190); label }
                        .padding(.horizontal, 70)
                }
            }
        }
    }
    private var label: some View {
        Text(code.value).font(.system(size: 22, weight: .medium, design: .monospaced)).foregroundStyle(.black).lineLimit(2).minimumScaleFactor(0.5)
    }
}
