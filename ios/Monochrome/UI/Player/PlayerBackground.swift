import SwiftUI

enum PlayerBackgroundStyle: String, CaseIterable {
    case liquid, vinyl, cover

    var title: LocalizedStringKey {
        switch self {
        case .liquid: "Liquid colours"
        case .vinyl: "Giant record"
        case .cover: "Moving cover"
        }
    }
}

/// Player background built from the song's own cover, in one of three styles.
struct PlayerBackground: View {
    let artwork: String?
    let accent: Color
    let playing: Bool
    @AppStorage("player.background") private var styleRaw = PlayerBackgroundStyle.liquid.rawValue
    @State private var colors: [Color] = [Color(white: 0.15), Color(white: 0.1), Color(white: 0.2), Color(white: 0.08), .black]

    private var style: PlayerBackgroundStyle { PlayerBackgroundStyle(rawValue: styleRaw) ?? .liquid }

    var body: some View {
        ZStack {
            Color.black
            switch style {
            case .liquid: LiquidColors(colors: colors, playing: playing)
            case .vinyl: GiantRecord(artwork: artwork, colors: colors, playing: playing)
            case .cover: AnimatedBackdrop(artwork: artwork, accent: colors.first ?? accent, playing: playing)
            }
            // Plain blending: a blend mode forces an extra off-screen pass on every frame.
            Image(uiImage: Grain.image)
                .resizable(resizingMode: .tile)
                .opacity(0.05)
                .allowsHitTesting(false)
            LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.25), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
        }
        // Drawn as one flat Metal layer: when iOS zooms the player open or shut it only moves
        // this picture instead of redrawing gradients and grain on every frame.
        .drawingGroup()
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.8), value: colors.description)
        .task(id: artwork) {
            guard let artwork, let img = await ImagePipeline.shared.image(artwork, pixels: 96) else { return }
            colors = Palette.colors(for: artwork, image: img)
        }
    }
}

/// Soft blobs of the cover's colours that drift and blend slowly.
private struct LiquidColors: View {
    let colors: [Color]
    let playing: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate * 0.12
            if #available(iOS 18, *) {
                let c = colors + colors
                MeshGradient(
                    width: 3, height: 3,
                    points: [
                        [0, 0], [0.5, 0], [1, 0],
                        [0, 0.5], [Float(0.5 + 0.22 * sin(t)), Float(0.5 + 0.2 * cos(t * 1.3))], [1, Float(0.5 + 0.15 * sin(t * 0.8))],
                        [0, 1], [Float(0.5 + 0.2 * cos(t * 0.9)), 1], [1, 1],
                    ],
                    colors: [c[0], c[1], c[2], c[3], c[4], c[0], c[2], c[3], c[1]],
                    smoothsColors: true
                )
            } else {
                ZStack {
                    ForEach(0..<min(colors.count, 4), id: \.self) { i in
                        Circle()
                            .fill(colors[i])
                            .frame(width: 420, height: 420)
                            .offset(x: 120 * sin(t + Double(i) * 1.7), y: 220 * cos(t * 0.8 + Double(i)))
                            .blur(radius: 90)
                    }
                }
            }
        }
    }
}

/// A huge blurred record turning slowly behind everything, tinted by the cover.
private struct GiantRecord: View {
    let artwork: String?
    let colors: [Color]
    let playing: Bool

    var body: some View {
        GeometryReader { g in
            let size = max(g.size.width, g.size.height) * 1.25
            ZStack {
                LinearGradient(colors: [colors.first ?? .gray, colors.dropFirst().first ?? .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing)) { ctx in
                    RecordDisc(artwork: artwork, spinning: false)
                        .rotationEffect(.degrees(ctx.date.timeIntervalSinceReferenceDate * 12))
                }
                    .frame(width: size, height: size)
                    .position(x: g.size.width * 0.9, y: g.size.height * 0.62)
                    .blur(radius: 6)
                    .opacity(0.75)
            }
        }
    }
}
