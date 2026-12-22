import CoreMotion
import SwiftUI

struct Tint: Equatable {
    let top: Color, bottom: Color
    init(_ a: UInt32, _ b: UInt32) { top = Color(hex: a); bottom = Color(hex: b) }
    static let all = [
        Tint(0x2F6FB5, 0x12345F), Tint(0x1F9E8C, 0x0A5257), Tint(0xD2688A, 0x7E2A4D),
        Tint(0x86283C, 0x3E0E1B), Tint(0x3A3D45, 0x14151A), Tint(0xE58A3C, 0xA9431A),
        Tint(0x6A5AD0, 0x2C2473), Tint(0x4B9650, 0x1D4F2B), Tint(0x7D8794, 0x424B57),
    ]
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

extension Doc {
    var palette: Tint { Tint.all[min(max(tint ?? kind.tint, 0), Tint.all.count - 1)] }
    /// Ogni documento ha il suo disegno, sempre uguale nel tempo.
    var seed: Int { Int(id.uuid.0) << 8 | Int(id.uuid.1) }
}

/// Inclinazione del telefono, per far vivere l'ologramma. Si ferma quando non serve.
@MainActor @Observable final class Tilt {
    static let shared = Tilt()
    private(set) var x = 0.0
    @ObservationIgnored private let manager = CMMotionManager()

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive, !UIAccessibility.isReduceMotionEnabled else { return }
        manager.deviceMotionUpdateInterval = 1 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let m else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                let v = self.x + (m.gravity.x + m.gravity.z * 0.6 - self.x) * 0.2
                if abs(v - self.x) > 0.002 { self.x = v }
            }
        }
    }
    func stop() { manager.stopDeviceMotionUpdates() }
}

/// Rosone da carta valori: cerchi ondulati concentrici.
struct Rosette: Shape {
    let seed: Int
    func path(in r: CGRect) -> Path {
        let petals = Double(7 + seed % 6), inner = Double(3 + seed / 7 % 4)
        let R = min(r.width, r.height) / 2
        var p = Path()
        for k in 0..<13 {
            let t = Double(k) / 12, base = R * (0.22 + 0.66 * t), amp = 0.13 + 0.05 * sin(t * .pi)
            for i in 0...240 {
                let a = Double(i) / 240 * 2 * .pi
                let w1: Double = cos(petals * a + t * 2.6)
                let w2: Double = cos(inner * a - t * 1.7)
                let rad: Double = base * (1.0 + amp * w1 * w2)
                let pt = CGPoint(x: Double(r.midX) + rad * cos(a), y: Double(r.midY) + rad * sin(a))
                i == 0 ? p.move(to: pt) : p.addLine(to: pt)
            }
        }
        return p
    }
}

/// Fondino a onde, come sui documenti veri.
struct Waves: Shape {
    let seed: Int
    func path(in r: CGRect) -> Path {
        let f = 0.012 + Double(seed % 9) * 0.0012, ph = Double(seed % 31)
        var p = Path()
        for l in 0..<34 {
            let y0 = Double(l) / 33 * (r.height + 60) - 30
            var x = 0.0
            while x <= r.width + 8 {
                let a1: Double = x * f + Double(l) * 0.17 + ph
                let a2: Double = x * f * 2.7 - Double(l) * 0.23
                let y: Double = y0 + 11.0 * sin(a1) + 5.0 * sin(a2)
                x == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
                x += 8
            }
        }
        return p
    }
}

private struct Hologram: View {
    let seed: Int
    var body: some View {
        let t = Tilt.shared.x
        AngularGradient(colors: [Color(hex: 0x9BE7FF), Color(hex: 0xC9B6FF), Color(hex: 0xFFB8DC), Color(hex: 0xFFE9A8), Color(hex: 0xB5FFD0), Color(hex: 0x9BE7FF)],
                        center: UnitPoint(x: 0.5 + t * 0.35, y: 0.5 - t * 0.25), angle: .degrees(t * 300))
            .mask(Rosette(seed: seed).stroke(lineWidth: 0.8))
            .opacity(0.7)
    }
}

enum CardMetrics {
    static let ratio: CGFloat = 85.6 / 53.98
    static let radius: CGFloat = 20
}

struct CardFace: View {
    let doc: Doc
    var body: some View {
        let p = doc.palette
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: [p.top, p.bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
                Waves(seed: doc.seed).stroke(.white.opacity(0.10), lineWidth: 0.6)
                Hologram(seed: doc.seed)
                    .frame(width: g.size.height * 0.95, height: g.size.height * 0.95)
                    .position(x: g.size.width * 0.80, y: g.size.height * 0.56)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        Image(systemName: doc.kind.symbol).font(.system(size: 19, weight: .medium)).frame(width: 28)
                        Text(doc.name).font(.system(size: 18, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 8)
                        if let e = doc.expiryShort {
                            Text(e).fixedSize().font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(hex: 0xFFE08A))
                        }
                    }
                    Spacer()
                    if !doc.holder.isEmpty { Text(doc.holder).font(.system(size: 16, weight: .medium)) }
                    if !doc.maskedNumber.isEmpty {
                        Text(doc.maskedNumber).font(.system(size: 14, design: .monospaced)).opacity(0.8).padding(.top, 3)
                    }
                }
                .foregroundStyle(.white)
                .padding(20)
            }
        }
        .modifier(CardShape())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(doc.name)
    }
}

struct CardShape: ViewModifier {
    func body(content: Content) -> some View {
        content
            .clipShape(.rect(cornerRadius: CardMetrics.radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: CardMetrics.radius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
            }
    }
}

struct PhotoFace: View {
    let image: UIImage?
    var body: some View {
        GeometryReader { g in
            if let image {
                let near = abs(image.size.width / image.size.height / CardMetrics.ratio - 1) < 0.14
                ZStack {
                    if !near {
                        Image(uiImage: image).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).blur(radius: 30).overlay(.black.opacity(0.35))
                    }
                    Image(uiImage: image).resizable().aspectRatio(contentMode: near ? .fill : .fit)
                        .frame(width: g.size.width, height: g.size.height)
                }
            } else {
                Color(white: 0.2).overlay { Image(systemName: "photo").foregroundStyle(.white.opacity(0.5)) }
            }
        }
        .modifier(CardShape())
    }
}

struct CodeFace: View {
    let code: Code
    var body: some View {
        VStack(spacing: 12) {
            CodeView(code: code)
            Text(code.value).font(.system(size: 14, weight: .medium, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.5)
        }
        .foregroundStyle(.black)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white)
        .modifier(CardShape())
    }
}

enum Side: Hashable {
    case photo(String), code(Code)
}

extension Doc {
    var sides: [Side] { pages.map(Side.photo) + (barcode.map { [Side.code($0)] } ?? []) }
    func sideName(_ i: Int) -> String {
        guard i < pages.count else { return "Codice" }
        if pages.count == 1 { return "Foto" }
        return i == 0 ? "Fronte" : i == 1 ? "Retro" : "Pagina \(i + 1)"
    }
}

/// Carta che si gira in 3D. 0° = faccia disegnata, 180° = primo lato vero, 360° = secondo...
struct FlipCard: View, Animatable {
    let doc: Doc
    var angle: Double
    @Environment(Store.self) private var store
    nonisolated var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let n = max(0, Int((angle / 180).rounded()))
        side(n).rotation3DEffect(.degrees(angle - Double(n) * 180), axis: (0, 1, 0), perspective: 0.35)
    }

    @ViewBuilder private func side(_ n: Int) -> some View {
        if n == 0 || doc.sides.isEmpty { CardFace(doc: doc) }
        else {
            switch doc.sides[(n - 1) % doc.sides.count] {
            case .photo(let f): PhotoFace(image: store.image(f))
            case .code(let c): CodeFace(code: c)
            }
        }
    }
}

struct Backdrop: View {
    let tint: Tint
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        let base = dark ? Color(hex: 0x0B0C10) : Color(hex: 0xECEEF2)
        let a = base.mix(with: tint.top, by: dark ? 0.42 : 0.34), b = base.mix(with: tint.bottom, by: dark ? 0.5 : 0.18)
        MeshGradient(width: 3, height: 3,
                     points: [[0, 0], [0.5, 0], [1, 0], [0, 0.45], [0.6, 0.38], [1, 0.55], [0, 1], [0.5, 1], [1, 1]],
                     colors: [b, a, base, base, b, a, base, base, b])
            .ignoresSafeArea()
            .animation(.smooth(duration: 0.7), value: tint)
    }
}

/// Il segno dell'app: una tasca con le carte che spuntano.
struct PocketMark: View {
    var body: some View {
        GeometryReader { g in
            let s = g.size.width
            ZStack {
                ForEach(0..<3) { i in
                    RoundedRectangle(cornerRadius: s * 0.09, style: .continuous)
                        .fill(LinearGradient(colors: [Tint.all[[2, 5, 1][i]].top, Tint.all[[2, 5, 1][i]].bottom], startPoint: .top, endPoint: .bottom))
                        .frame(width: s * 0.72, height: s * 0.5)
                        .position(x: s * 0.5, y: s * (0.30 + 0.12 * Double(i)))
                }
                Pocket().fill(LinearGradient(colors: [Tint.all[0].top, Tint.all[0].bottom], startPoint: .top, endPoint: .bottom))
                Pocket().stroke(.white.opacity(0.35), lineWidth: 1)
            }
        }
    }
    struct Pocket: Shape {
        func path(in r: CGRect) -> Path {
            let w = r.width, h = r.height, c = w * 0.2
            var p = Path()
            p.move(to: CGPoint(x: w * 0.06, y: h * 0.5))
            p.addQuadCurve(to: CGPoint(x: w * 0.94, y: h * 0.5), control: CGPoint(x: w * 0.5, y: h * 0.74))
            p.addLine(to: CGPoint(x: w * 0.94, y: h * 0.96 - c))
            p.addQuadCurve(to: CGPoint(x: w * 0.94 - c, y: h * 0.96), control: CGPoint(x: w * 0.94, y: h * 0.96))
            p.addLine(to: CGPoint(x: w * 0.06 + c, y: h * 0.96))
            p.addQuadCurve(to: CGPoint(x: w * 0.06, y: h * 0.96 - c), control: CGPoint(x: w * 0.06, y: h * 0.96))
            p.closeSubpath()
            return p
        }
    }
}
