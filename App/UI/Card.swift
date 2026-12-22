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
    /// Colore scelto a mano, altrimenti quello preso dalla foto, altrimenti quello del tipo.
    var palette: Tint {
        if let tint { return Tint.all[min(max(tint, 0), Tint.all.count - 1)] }
        if let p = photoTint, p.count == 2 { return Tint(p[0], p[1]) }
        return Tint.all[kind.tint]
    }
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
            .opacity(0.5)
    }
}

enum CardMetrics {
    static let ratio: CGFloat = 85.6 / 53.98
    static let radius: CGFloat = 20
}

/// La carta digitale di Tasca: grafica nostra, dati e viso presi dal documento.
struct CardFace: View {
    let doc: Doc
    @Environment(Store.self) private var store

    var body: some View {
        let p = doc.palette
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: [p.top, p.bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
                Waves(seed: doc.seed).stroke(.white.opacity(0.10), lineWidth: 0.6)
                Hologram(seed: doc.seed)
                    .frame(width: g.size.height * 0.95, height: g.size.height * 0.95)
                    .position(x: g.size.width * 0.82, y: g.size.height * 0.56)
                VStack(alignment: .leading, spacing: 0) {
                    header
                    Spacer(minLength: 8)
                    if doc.kind.isTicket { ticket } else { person }
                }
                .foregroundStyle(.white)
                .padding(20)
            }
        }
        .modifier(CardShape())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(doc.name) \(doc.holder)")
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: doc.kind.symbol).font(.system(size: 19, weight: .medium)).frame(width: 28)
            Text(doc.name).font(.system(size: 18, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 8)
            if let e = doc.expiryShort {
                Text(e).fixedSize().font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(hex: 0xFFE08A))
            }
        }
    }

    @ViewBuilder private var portrait: some View {
        if doc.kind.hasFace, let f = doc.portrait, let img = store.image(f) {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: 84, height: 106)
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 0.8) }
        }
    }

    private var person: some View {
        HStack(alignment: .bottom, spacing: 14) {
            portrait
            VStack(alignment: .leading, spacing: 4) {
                if !doc.holder.isEmpty { Text(doc.holder).font(.system(size: 18, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8) }
                if !doc.maskedNumber.isEmpty { mono(doc.maskedNumber) }
                if !doc.taxCode.isEmpty { mono(doc.taxCode) }
                if let e = doc.expiry { small((doc.daysLeft ?? 0) < 0 ? "Scaduta il \(day(e))" : "Scade il \(day(e))") }
            }
            Spacer(minLength: 0)
        }
    }

    private var ticket: some View {
        HStack(alignment: .bottom, spacing: 14) {
            portrait
            VStack(alignment: .leading, spacing: 5) {
                if let r = doc.route, !r.isEmpty { Text(r).font(.system(size: 19, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.7) }
                if !doc.holder.isEmpty { Text(doc.holder).font(.system(size: 15, weight: .medium)).lineLimit(1) }
                if let e = doc.expiry {
                    if let r = doc.remaining {
                        Capsule().fill(.white.opacity(0.22)).frame(height: 5)
                            .overlay(alignment: .leading) {
                                GeometryReader { g in Capsule().fill(.white).frame(width: max(5, g.size.width * r)) }
                            }
                            .padding(.top, 5)
                    }
                    HStack {
                        small(doc.validFrom.map { "\(day($0)) – \(day(e))" } ?? "Fino al \(day(e))")
                        Spacer(minLength: 6)
                        small(left)
                    }
                }
            }
        }
    }

    private var left: String {
        switch doc.validity {
        case .expired: return "Scaduto"
        case .future: return "Non ancora attivo"
        case .none: return ""
        case .active:
            let d = doc.daysLeft ?? 0
            return d == 0 ? "Ultimo giorno" : d == 1 ? "Ancora 1 giorno" : "Ancora \(d) giorni"
        }
    }

    private func mono(_ s: String) -> some View {
        Text(s).font(.system(size: 14, weight: .medium, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.7).opacity(0.92)
    }
    private func small(_ s: String) -> some View { Text(s).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8).opacity(0.85) }
    private func day(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "it"))) }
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
    /// Facce della carta: 0 è quella digitale, poi le foto e il codice.
    var faces: Int { sides.count + 1 }
    func faceIndex(_ turns: Int) -> Int { ((turns % faces) + faces) % faces }

    func sideName(_ i: Int) -> String {
        guard i < pages.count else { return "Codice" }
        if pages.count == 1 { return "Foto" }
        return i == 0 ? "Fronte" : i == 1 ? "Retro" : "Pagina \(i + 1)"
    }
    func faceName(_ i: Int) -> String { i == 0 ? "Carta" : sideName(i - 1) }
}

/// Carta che si gira in 3D: ogni mezzo giro mostra la faccia successiva.
struct FlipCard: View, Animatable {
    let doc: Doc
    var angle: Double
    @Environment(Store.self) private var store
    nonisolated var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let n = Int((angle / 180).rounded())
        let i = doc.faceIndex(n)
        face(i).rotation3DEffect(.degrees(angle - Double(n) * 180), axis: (0, 1, 0), perspective: 0.35)
    }

    @ViewBuilder private func face(_ i: Int) -> some View {
        if i == 0 { CardFace(doc: doc) }
        else {
            switch doc.sides[i - 1] {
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
