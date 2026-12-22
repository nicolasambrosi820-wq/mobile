import CoreMotion
import SwiftUI

struct Tint: Equatable {
    let top: Color, bottom: Color
    init(_ a: UInt32, _ b: UInt32) { top = Color(hex: a); bottom = Color(hex: b) }
    var light: Color { top.mix(with: .white, by: 0.42) }
    var dark: Color { bottom.mix(with: .black, by: 0.55) }
    /// Nello stesso ordine dei tipi di documento.
    static let all = [
        Tint(0x2F6BFF, 0x1436B8), Tint(0x1FC39C, 0x0A7F72), Tint(0xFF5C93, 0xB01E5E),
        Tint(0xC9304F, 0x6B0F26), Tint(0x687084, 0x23262F), Tint(0xF0A52A, 0xB4580A),
        Tint(0xFF7A3C, 0xD43D24), Tint(0x8A5CFF, 0x4A20B8), Tint(0x4FA8E8, 0x1D5A96),
    ]
    static let fromPhoto = -1
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

extension Doc {
    /// Colore del tipo, oppure quello scelto nel tema.
    var palette: Tint {
        if tint == Tint.fromPhoto, let p = photoTint, p.count == 2 { return Tint(p[0], p[1]) }
        if let tint, Tint.all.indices.contains(tint) { return Tint.all[tint] }
        return Tint.all[kind.tint]
    }
}

/// Inclinazione del telefono, per far vivere l'ologramma. Si ferma quando non serve.
@MainActor @Observable final class Tilt {
    static let shared = Tilt()
    private(set) var x = 0.0
    private(set) var y = 0.0
    @ObservationIgnored private let manager = CMMotionManager()

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive, !UIAccessibility.isReduceMotionEnabled else { return }
        manager.deviceMotionUpdateInterval = 1 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let m else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                let nx: Double = min(0.6, max(-0.6, m.gravity.x))
                let ny: Double = min(0.6, max(-0.6, m.gravity.y + 0.7))
                let vx: Double = self.x + (nx - self.x) * 0.16
                let vy: Double = self.y + (ny - self.y) * 0.16
                if abs(vx - self.x) > 0.0015 { self.x = vx }
                if abs(vy - self.y) > 0.0015 { self.y = vy }
            }
        }
    }
    func stop() { manager.stopDeviceMotionUpdates() }
}

/// Sposta un livello con l'inclinazione: più "depth" è grande, più sembra vicino.
struct Parallax: ViewModifier {
    let depth: CGFloat
    func body(content: Content) -> some View {
        content.offset(x: Tilt.shared.x * depth, y: -Tilt.shared.y * depth * 0.6)
    }
}
extension View { func parallax(_ depth: CGFloat) -> some View { modifier(Parallax(depth: depth)) } }

/// La luce della carta.
struct Glow: View {
    let tint: Tint
    var body: some View {
        GeometryReader { g in
            let r: CGFloat = max(g.size.width * 0.95, g.size.height * 0.86)
            RadialGradient(stops: [.init(color: tint.light, location: 0), .init(color: tint.top, location: 0.3), .init(color: tint.bottom, location: 0.66), .init(color: tint.dark, location: 1)],
                           center: UnitPoint(x: 0.68, y: 0.26), startRadius: 0, endRadius: r)
                .scaleEffect(1.25)
                .parallax(-46)
        }
    }
}

enum CardMetrics {
    static let ratio: CGFloat = 85.6 / 53.98
    static let radius: CGFloat = 24
    static let closed: CGFloat = 206
}

struct CardShape: ViewModifier {
    var radius: CGFloat = CardMetrics.radius
    func body(content: Content) -> some View {
        content
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
            }
    }
}

struct PhotoFace: View {
    let image: UIImage?
    var radius: CGFloat = CardMetrics.radius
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
        .modifier(CardShape(radius: radius))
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
    /// Lati oltre a quello digitale. Se il codice è già il protagonista non si ripete.
    var backs: [Side] { hero == .code ? pages.map(Side.photo) : sides }
    var faces: Int { backs.count + 1 }

    func sideName(_ i: Int) -> String {
        guard i < pages.count else { return "Codice" }
        if pages.count == 1 { return "Foto" }
        return i == 0 ? "Fronte" : i == 1 ? "Retro" : "Pagina \(i + 1)"
    }
    func faceName(_ i: Int) -> String { i == 0 ? heroName : sideName(i - 1) }
    /// Da quale lato parte lo schermo intero.
    func presentIndex(_ side: Int) -> Int {
        if side > 0 { return min(side - 1, max(0, sides.count - 1)) }
        return hero == .code ? sides.count - 1 : 0
    }
}

/// I lati veri del documento, che si girano in 3D.
struct FlipSides: View, Animatable {
    let sides: [Side]
    var angle: Double
    @Environment(Store.self) private var store
    nonisolated var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let n = Int((angle / 180).rounded())
        let i = min(sides.count - 1, max(0, n))
        Group {
            if sides.indices.contains(i) {
                switch sides[i] {
                case .photo(let f):
                    if let img = store.image(f) {
                        Image(uiImage: img).resizable().scaledToFit().clipShape(.rect(cornerRadius: 20, style: .continuous))
                    }
                case .code(let c): CodeFace(code: c).aspectRatio(c.symbology.is2D ? 1 : CardMetrics.ratio, contentMode: .fit)
                }
            }
        }
        .shadow(color: .black.opacity(0.4), radius: 28, y: 18)
        .rotation3DEffect(.degrees(angle - Double(n) * 180), axis: (0, 1, 0), perspective: 0.4)
    }
}

struct Backdrop: View {
    var body: some View { Color(hex: 0x050507).ignoresSafeArea() }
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
