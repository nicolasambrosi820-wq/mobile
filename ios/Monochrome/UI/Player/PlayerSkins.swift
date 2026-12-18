import SwiftUI

/// Progress 0...1 of the current song, refreshed while drawing.
@MainActor private func songProgress(_ player: PlayerEngine) -> Double {
    guard player.durationMs > 0 else { return 0 }
    return min(1, max(0, player.positionMs() / Double(player.durationMs)))
}

private func clock(_ ms: Double) -> String {
    let s = Int(ms / 1000)
    return String(format: "%02d:%02d", s / 60, s % 60)
}

// MARK: - Walkman: a cassette whose tape moves from one reel to the other

struct WalkmanSkin: View {
    let track: Track
    @Environment(PlayerEngine.self) private var player
    @State private var colors: [Color] = [Color(white: 0.3), Color(white: 0.2)]

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = w * 0.64
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !player.isPlaying)) { ctx in
                let p = songProgress(player)
                let angle = ctx.date.timeIntervalSinceReferenceDate * 90
                ZStack {
                    // Shell
                    RoundedRectangle(cornerRadius: w * 0.04, style: .continuous)
                        .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: w * 0.04, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
                    VStack(spacing: 0) {
                        // Label with the cover's colours
                        ZStack(alignment: .topLeading) {
                            RoundedRectangle(cornerRadius: w * 0.02)
                                .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title).font(.system(size: w * 0.045, weight: .heavy)).lineLimit(1)
                                Text(track.artistLine).font(.system(size: w * 0.033, weight: .semibold)).opacity(0.8).lineLimit(1)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, w * 0.04)
                            .padding(.top, w * 0.025)
                        }
                        .frame(height: h * 0.28)
                        .padding(.horizontal, w * 0.06)
                        .padding(.top, w * 0.05)
                        // Window with reels
                        ZStack {
                            RoundedRectangle(cornerRadius: h * 0.12).fill(Color.black.opacity(0.75))
                                .overlay(RoundedRectangle(cornerRadius: h * 0.12).strokeBorder(.white.opacity(0.15)))
                            HStack(spacing: w * 0.18) {
                                Reel(tape: 1 - p, angle: angle, size: h * 0.36)
                                Reel(tape: p, angle: angle, size: h * 0.36)
                            }
                        }
                        .frame(width: w * 0.7, height: h * 0.34)
                        .padding(.top, h * 0.06)
                        Spacer(minLength: 0)
                        Text("\(clock(player.positionMs()))  ·  C-90  ·  TYPE II")
                            .font(.system(size: w * 0.03, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                            .padding(.bottom, w * 0.04)
                    }
                }
                .frame(width: w, height: h)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
        .task(id: track.artwork) {
            guard let a = track.artwork, let img = await ImagePipeline.shared.image(a, pixels: 96) else { return }
            colors = Array(Palette.colors(for: a, image: img).prefix(2))
        }
    }
}

private struct Reel: View {
    let tape: Double
    let angle: Double
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0.27, green: 0.18, blue: 0.12))
                .frame(width: size * (0.45 + 0.55 * tape), height: size * (0.45 + 0.55 * tape))
            Circle().fill(Color(white: 0.85)).frame(width: size * 0.42, height: size * 0.42)
            ForEach(0..<6) { i in
                Capsule().fill(Color(white: 0.25)).frame(width: size * 0.05, height: size * 0.14)
                    .offset(y: -size * 0.13)
                    .rotationEffect(.degrees(Double(i) * 60))
            }
            .rotationEffect(.degrees(angle))
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Hi-Fi deck: brushed aluminium, green segment display, two needle VU meters

struct DeckSkin: View {
    let track: Track
    @Environment(PlayerEngine.self) private var player
    @State private var levels: (Double, Double) = (0, 0)

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = w * 0.72
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !player.isPlaying)) { _ in
                let analyzer = SpectrumAnalyzer.shared
                let _ = analyzer.step(live: player.isPlaying)
                let bars = analyzer.bars
                let lows = Double(bars.prefix(10).reduce(0, +)) / 10
                let highs = Double(bars.suffix(16).reduce(0, +)) / 16
                VStack(spacing: h * 0.05) {
                    // Display
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(track.title.uppercased()).lineLimit(1)
                            Spacer()
                            Text(clock(player.positionMs()))
                        }
                        .font(.system(size: w * 0.045, weight: .bold, design: .monospaced))
                        Text(track.artistLine.uppercased()).lineLimit(1)
                            .font(.system(size: w * 0.032, weight: .semibold, design: .monospaced)).opacity(0.7)
                    }
                    .foregroundStyle(Color(red: 0.45, green: 1, blue: 0.6))
                    .shadow(color: Color(red: 0.3, green: 1, blue: 0.5).opacity(0.7), radius: 4)
                    .padding(w * 0.04)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(red: 0.02, green: 0.07, blue: 0.04)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.6), lineWidth: 2))
                    // VU meters
                    HStack(spacing: w * 0.05) {
                        VUMeter(level: min(1, lows * 1.3), label: "L")
                        VUMeter(level: min(1, (lows * 0.6 + highs * 0.9) * 1.2), label: "R")
                    }
                    .frame(height: h * 0.42)
                }
                .padding(w * 0.05)
                .frame(width: w, height: h)
                .background(
                    RoundedRectangle(cornerRadius: w * 0.03, style: .continuous)
                        .fill(LinearGradient(colors: [Color(white: 0.78), Color(white: 0.6), Color(white: 0.72)], startPoint: .top, endPoint: .bottom))
                        .overlay(
                            // brushed lines
                            Canvas { c, size in
                                var y: CGFloat = 0
                                while y < size.height {
                                    c.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.5)), with: .color(.white.opacity(0.18)))
                                    y += 2
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: w * 0.03, style: .continuous))
                        )
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
        .onAppear { SpectrumTap.retain() }
        .onDisappear { SpectrumTap.release() }
    }
}

private struct VUMeter: View {
    let level: Double
    let label: String

    private static let face = LinearGradient(colors: [Color(red: 1, green: 0.93, blue: 0.75), Color(red: 0.95, green: 0.82, blue: 0.55)], startPoint: .top, endPoint: .bottom)

    var body: some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width
            let h: CGFloat = g.size.height
            let angle: Double = -48 + 96 * level
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Self.face)
                VUScale()
                VULabels(label: label, h: h)
                VUNeedle(angle: angle, w: w, h: h)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.4), lineWidth: 2))
        }
    }
}

private struct VUScale: View {
    var body: some View {
        Canvas { c, size in
            let px: CGFloat = size.width / 2
            let py: CGFloat = size.height * 1.05
            let r: CGFloat = size.height * 0.85
            for i in 0...10 {
                let a: Double = (-48 + Double(i) * 9.6) * Double.pi / 180
                let sx: CGFloat = CGFloat(sin(a))
                let cy: CGFloat = CGFloat(cos(a))
                var p = Path()
                p.move(to: CGPoint(x: px + (r - 8) * sx, y: py - (r - 8) * cy))
                p.addLine(to: CGPoint(x: px + r * sx, y: py - r * cy))
                let color: Color = i >= 8 ? .red : Color.black.opacity(0.7)
                c.stroke(p, with: .color(color), lineWidth: 1.5)
            }
        }
    }
}

private struct VULabels: View {
    let label: String
    let h: CGFloat

    var body: some View {
        ZStack {
            Text("VU")
                .font(.system(size: h * 0.16, weight: .bold, design: .serif))
                .foregroundStyle(Color.black.opacity(0.6))
                .offset(y: h * 0.12)
            Text(label)
                .font(.system(size: h * 0.1, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(6)
        }
    }
}

private struct VUNeedle: View {
    let angle: Double
    let w: CGFloat
    let h: CGFloat

    var body: some View {
        Capsule()
            .fill(Color.black)
            .frame(width: 2, height: h * 0.85)
            .offset(y: -h * 0.425)
            .rotationEffect(.degrees(angle))
            .position(x: w / 2, y: h * 1.05)
            .animation(.interpolatingSpring(stiffness: 160, damping: 14), value: angle)
    }
}

// MARK: - Turntable seen from above: the arm moves towards the centre as the song plays

struct TurntableSkin: View {
    let track: Track
    @Environment(PlayerEngine.self) private var player

    var body: some View {
        GeometryReader { g in
            let w = min(g.size.width, g.size.height)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !player.isPlaying)) { _ in
                let p = songProgress(player)
                ZStack {
                    RoundedRectangle(cornerRadius: w * 0.04, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.24, blue: 0.16), Color(red: 0.22, green: 0.14, blue: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Circle().fill(Color(white: 0.12)).frame(width: w * 0.86, height: w * 0.86).offset(x: -w * 0.04)
                    RecordDisc(artwork: track.artwork, spinning: player.isPlaying)
                        .frame(width: w * 0.8, height: w * 0.8)
                        .offset(x: -w * 0.04)
                    // Arm: pivot top-right, swings in from the edge to the centre
                    Capsule()
                        .fill(LinearGradient(colors: [Color(white: 0.92), Color(white: 0.6)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: w * 0.022, height: w * 0.62)
                        .overlay(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.8)).frame(width: w * 0.05, height: w * 0.08)
                        }
                        .rotationEffect(.degrees(player.isPlaying || p > 0 ? 18 + 20 * p : 4), anchor: .top)
                        .position(x: w * 0.88, y: w * 0.1 + w * 0.31)
                        .animation(.spring(ratio: 0.8, stiffness: 80), value: player.isPlaying)
                    Circle()
                        .fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.45)], startPoint: .top, endPoint: .bottom))
                        .frame(width: w * 0.09, height: w * 0.09)
                        .position(x: w * 0.88, y: w * 0.1)
                }
                .frame(width: w, height: w)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
    }
}
