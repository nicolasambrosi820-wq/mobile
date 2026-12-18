import SwiftUI
import Vision

// MARK: - Options

enum PlayerSkin: String, CaseIterable {
    case standard, walkman, deck, turntable

    var title: LocalizedStringKey {
        switch self {
        case .standard: "Cover"
        case .walkman: "Walkman"
        case .deck: "Hi-Fi deck"
        case .turntable: "Turntable"
        }
    }
}

enum EffectKeys {
    static let skin = "fx.skin"
    static let popOut = "fx.popOut"
    static let dust = "fx.dust"
    static let ripple = "fx.ripple"
    static let shelf = "fx.shelf"
}

// MARK: - The cover in the player, with all optional effects

struct PlayerCover: View {
    let track: Track
    let radius: CGFloat
    let compact: Bool
    @Environment(PlayerEngine.self) private var player
    @AppStorage(EffectKeys.skin) private var skinRaw = PlayerSkin.standard.rawValue
    @AppStorage(EffectKeys.popOut) private var popOut = false
    @AppStorage(EffectKeys.dust) private var dust = false
    @AppStorage(EffectKeys.ripple) private var ripple = false
    @State private var rippleCount = 0
    @State private var dustFrom: (url: String?, at: Date)?
    @State private var lastArtwork: String?

    private var skin: PlayerSkin { compact ? .standard : PlayerSkin(rawValue: skinRaw) ?? .standard }

    var body: some View {
        GeometryReader { g in
            let size = g.size
            ZStack {
                switch skin {
                case .standard:
                    ZStack {
                        Artwork(url: track.artwork, radius: radius, pixels: 1200)
                            .id(track.id)
                            .transition(.opacity.animation(.easeInOut(duration: dust ? 0.6 : 0.3)))
                        if popOut && !compact {
                            PopOutLayer(track: track, side: min(size.width, size.height))
                                .id(track.id)
                                .transition(.opacity)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .modifier(RippleEffect(trigger: rippleCount, enabled: ripple && !compact))
                case .walkman: WalkmanSkin(track: track)
                case .deck: DeckSkin(track: track)
                case .turntable: TurntableSkin(track: track)
                }
                if let d = dustFrom, dust, !compact, skin == .standard {
                    Disintegration(url: d.url, start: d.at, radius: radius)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .onChange(of: player.playWhenReady) { rippleCount += 1 }
        .onChange(of: track.id) {
            if dust { dustFrom = (lastArtwork, .now) }
            lastArtwork = track.artwork
        }
        .onAppear { lastArtwork = track.artwork }
    }
}

// MARK: - 1. Pop-out: the subject of the cover steps in front of the title

@MainActor
enum SubjectCutout {
    private static var cache: [String: UIImage] = [:]
    private static var failed: Set<String> = []

    static func cutout(for url: String) async -> UIImage? {
        if let c = cache[url] { return c }
        if failed.contains(url) { return nil }
        guard let img = await ImagePipeline.shared.image(url, pixels: 900), let input = img.pngData() else { return nil }
        let result: Data? = await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let source = UIImage(data: input)?.cgImage else { return nil }
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: source)
            guard (try? handler.perform([request])) != nil,
                  let obs = request.results?.first, !obs.allInstances.isEmpty,
                  let buffer = try? obs.generateMaskedImage(ofInstances: obs.allInstances, from: handler, croppedToInstancesExtent: false)
            else { return nil }
            // Skip covers where "the subject" is almost everything or almost nothing.
            if let mask = try? obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler) {
                CVPixelBufferLockBaseAddress(mask, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
                let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask)
                let row = CVPixelBufferGetBytesPerRow(mask)
                if let base = CVPixelBufferGetBaseAddress(mask) {
                    var on = 0, total = 0
                    for y in stride(from: 0, to: h, by: 8) {
                        let p = base.advanced(by: y * row).assumingMemoryBound(to: Float32.self)
                        for x in stride(from: 0, to: w, by: 8) { total += 1; if p[x] > 0.5 { on += 1 } }
                    }
                    let share = Double(on) / Double(max(total, 1))
                    if share < 0.06 || share > 0.8 { return nil }
                }
            }
            let ci = CIImage(cvPixelBuffer: buffer)
            guard let out = CIContext().createCGImage(ci, from: ci.extent) else { return nil }
            return UIImage(cgImage: out).pngData()
        }.value
        guard let result, let ui = UIImage(data: result) else { failed.insert(url); return nil }
        cache[url] = ui
        return ui
    }
}

private struct PopOutLayer: View {
    let track: Track
    let side: CGFloat
    @State private var subject: UIImage?
    @State private var shown = false

    var body: some View {
        ZStack(alignment: .bottom) {
            if subject != nil {
                LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .center, endPoint: .bottom)
                Text(track.title.uppercased())
                    .font(.system(size: side * 0.16, weight: .black))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.4)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, side * 0.05)
                    .padding(.bottom, side * 0.12)
                    .offset(y: shown ? 0 : 30)
                    .opacity(shown ? 1 : 0)
            }
            if let subject {
                Image(uiImage: subject)
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(shown ? 1.035 : 1, anchor: .bottom)
                    .shadow(color: .black.opacity(0.5), radius: shown ? 14 : 0, y: 6)
            }
        }
        .task {
            guard let url = track.artwork, let img = await SubjectCutout.cutout(for: url) else { return }
            subject = img
            withAnimation(.spring(ratio: 0.8, stiffness: 120).delay(0.15)) { shown = true }
        }
    }
}

// MARK: - 4. Disintegration when the song changes

private struct Disintegration: View {
    let url: String?
    let start: Date
    let radius: CGFloat
    @State private var pixels: [[Color]] = []
    private let grid = 36
    private let duration = 1.0

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSince(start) / duration
            Canvas { g, size in
                guard t < 1, !pixels.isEmpty else { return }
                let cell = size.width / CGFloat(grid)
                for y in 0..<grid {
                    for x in 0..<grid {
                        // Each particle leaves a little later from left to right, drifts up and away.
                        let seed = Double((x * 73 + y * 151) % 97) / 97
                        let delay = Double(x) / Double(grid) * 0.45 + seed * 0.15
                        let p = max(0, min(1, (t - delay) / 0.5))
                        guard p < 1 else { continue }
                        let ease = p * p
                        let dx = (40 + seed * 120) * ease
                        let dy = (-60 - seed * 80) * ease + 30 * sin(seed * 6.28) * ease
                        let s = cell * (1 - 0.6 * p)
                        let rect = CGRect(x: CGFloat(x) * cell + dx, y: CGFloat(y) * cell + dy, width: s, height: s)
                        g.fill(Path(rect), with: .color(pixels[y][x].opacity(1 - p)))
                    }
                }
            }
        }
        .task {
            guard let url, let img = await ImagePipeline.shared.image(url, pixels: 64), let cg = img.cgImage else { return }
            pixels = Self.sample(cg, grid: grid)
        }
    }

    private static func sample(_ cg: CGImage, grid: Int) -> [[Color]] {
        guard let ctx = CGContext(data: nil, width: grid, height: grid, bitsPerComponent: 8, bytesPerRow: grid * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: grid, height: grid))
        guard let data = ctx.data else { return [] }
        let px = data.bindMemory(to: UInt8.self, capacity: grid * grid * 4)
        var out: [[Color]] = []
        for y in 0..<grid {
            var row: [Color] = []
            for x in 0..<grid {
                let i = ((grid - 1 - y) * grid + x) * 4
                let r = Double(px[i]) / 255
                let g = Double(px[i + 1]) / 255
                let b = Double(px[i + 2]) / 255
                row.append(Color(red: r, green: g, blue: b))
            }
            out.append(row)
        }
        return out
    }
}

// MARK: - 5. Ripple when you press play/pause

private struct RippleEffect: ViewModifier {
    let trigger: Int
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.keyframeAnimator(initialValue: 0.0, trigger: trigger) { view, elapsed in
                view.visualEffect { v, proxy in
                    v.layerEffect(
                        ShaderLibrary.coverRipple(
                            .float2(proxy.size.width / 2, proxy.size.height / 2),
                            .float(elapsed),
                            .float(10), .float(14), .float(5), .float(1100)
                        ),
                        maxSampleOffset: CGSize(width: 10, height: 10),
                        isEnabled: elapsed > 0 && elapsed < 1.2
                    )
                }
            } keyframes: { _ in
                MoveKeyframe(0)
                LinearKeyframe(1.2, duration: 1.2)
            }
        } else {
            content
        }
    }
}
