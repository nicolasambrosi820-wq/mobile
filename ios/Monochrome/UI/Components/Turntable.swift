import SwiftUI

/// Album header as a turntable: the sleeve flies in, the record slides out, and you drop
/// the tonearm on the groove of the song you want (outer edge = first song, centre = last).
struct Turntable: View {
    let page: AlbumPage
    let accent: Color
    @Environment(PlayerEngine.self) private var player
    @Environment(Router.self) private var router

    @State private var appeared = false
    @State private var pull: CGFloat = 0
    @State private var dragProgress: Double?
    @State private var lastIndex: Int?
    @State private var flipped = false

    private static let restAngle = 4.0, outerAngle = 15.0, innerAngle = 35.0

    private var tracks: [Track] { page.tracks }
    private var playingIndex: Int? {
        guard let id = player.currentTrack?.id else { return nil }
        return tracks.firstIndex { $0.id == id }
    }
    private var spinning: Bool { playingIndex != nil && player.isPlaying }

    private func index(for progress: Double) -> Int {
        guard tracks.count > 1 else { return 0 }
        return min(tracks.count - 1, max(0, Int((progress * Double(tracks.count)).rounded(.down))))
    }

    private func progress(for index: Int) -> Double {
        guard tracks.count > 1 else { return 0.05 }
        return (Double(index) + 0.5) / Double(tracks.count)
    }

    private var armAngle: Double {
        if let p = dragProgress { return Self.outerAngle + (Self.innerAngle - Self.outerAngle) * p }
        if let i = playingIndex { return Self.outerAngle + (Self.innerAngle - Self.outerAngle) * progress(for: i) }
        return Self.restAngle
    }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let side = min(w * 0.56, 300)
            let d = side * 0.96
            let left = (w - side * 1.42) / 2
            let cx = left + side / 2 + pull * side * 0.42
            let cy = g.size.height / 2
            let pivot = CGPoint(x: cx + d * 0.55, y: cy - d * 0.45)
            let arm = d * 0.8

            ZStack(alignment: .topLeading) {
                // Record
                RecordDisc(artwork: page.album.artwork, spinning: spinning)
                    .frame(width: d, height: d)
                    .position(x: cx, y: cy)
                    .opacity(appeared ? 1 : 0)

                // Sleeve
                AlbumSleeve(page: page, flipped: flipped, side: side)
                    .frame(width: side, height: side)
                    .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                    .rotation3DEffect(.degrees(appeared ? 0 : 35), axis: (x: 1, y: -0.4, z: 0), perspective: 0.5)
                    .scaleEffect(appeared ? 1 : 0.7)
                    .shadow(color: accent.opacity(0.45), radius: 24, y: 10)
                    .position(x: left + side / 2, y: cy)
                    .onTapGesture {
                        Haptics.thunk()
                        withAnimation(.spring(ratio: 0.8, stiffness: 140)) { flipped.toggle() }
                    }

                // Tonearm
                Tonearm(length: arm)
                    .frame(width: 26, height: arm + 13)
                    .rotationEffect(.degrees(armAngle), anchor: UnitPoint(x: 0.5, y: 13 / (arm + 13)))
                    .position(x: pivot.x, y: pivot.y - 13 + (arm + 13) / 2)
                    .opacity(pull > 0.5 ? 1 : 0)
                    .animation(dragProgress == nil ? .spring(ratio: 0.8, stiffness: 120) : nil, value: armAngle)

                // Song under the needle while dragging
                if let p = dragProgress, !tracks.isEmpty {
                    let t = tracks[index(for: p)]
                    VStack(spacing: 2) {
                        Text("\(index(for: p) + 1). \(t.title)").mono(.titleSmall).foregroundStyle(.white).lineLimit(1)
                        Text(String(format: "%d:%02d", Int(t.durationMs / 1000) / 60, Int(t.durationMs / 1000) % 60)).mono(.bodySmall).foregroundStyle(.white.opacity(0.7))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .glassCapsule(fallback: .black.opacity(0.6))
                    .frame(maxWidth: w - 32)
                    .position(x: w / 2, y: 18)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .overlay(alignment: .topLeading) {
                // Only the record and the arm take the drag, so the page still scrolls elsewhere.
                Circle()
                    .fill(Color.white.opacity(0.001))
                    .frame(width: d * 1.15, height: d * 1.15)
                    .position(x: cx + d * 0.05, y: cy)
                    .opacity(pull > 0.5 ? 1 : 0)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 6, coordinateSpace: .named("turntable"))
                        .onChanged { v in
                            guard !tracks.isEmpty else { return }
                            let dx = pivot.x - v.location.x, dy = v.location.y - pivot.y
                            let angle = atan2(dx, max(dy, 1)) * 180 / .pi
                            let p = min(0.999, max(0, (angle - Self.outerAngle) / (Self.innerAngle - Self.outerAngle)))
                            if dragProgress == nil { withAnimation(.easeOut(duration: 0.15)) { dragProgress = p } } else { dragProgress = p }
                            let i = index(for: p)
                            if i != lastIndex { lastIndex = i; Haptics.tick() }
                        }
                        .onEnded { _ in
                            guard let p = dragProgress else { return }
                            let i = index(for: p)
                            Haptics.thunk()
                            player.play(tracks, start: i, from: page.album.title)
                            withAnimation(.spring(ratio: 0.85, stiffness: 200)) { dragProgress = nil }
                            lastIndex = nil
                        }
                
                    )
            }
            .coordinateSpace(.named("turntable"))
        }
        .frame(height: 290)
        .task {
            withAnimation(.spring(ratio: 0.75, stiffness: 130)) { appeared = true }
            try? await Task.sleep(for: .milliseconds(380))
            withAnimation(.spring(ratio: 0.7, stiffness: 120)) { pull = 1 }
            Haptics.soft(0.5)
        }
    }
}

private struct AlbumSleeve: View {
    let page: AlbumPage
    let flipped: Bool
    let side: CGFloat

    var body: some View {
        ZStack {
            if flipped {
                ZStack(alignment: .topLeading) {
                    Artwork(url: page.album.artwork, radius: 0, pixels: 300).blur(radius: 16).overlay(Color.black.opacity(0.75))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(page.album.title.uppercased()).font(.system(size: side * 0.05, weight: .heavy)).foregroundStyle(.white).lineLimit(2)
                        ForEach(Array(page.tracks.prefix(14).enumerated()), id: \.offset) { i, t in
                            Text("\(i + 1). \(t.title)").font(.system(size: side * 0.038)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                        }
                        if page.tracks.count > 14 {
                            Text("…").font(.system(size: side * 0.04)).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .padding(side * 0.07)
                }
                .scaleEffect(x: -1, y: 1)
            } else {
                Artwork(url: page.album.artwork, radius: 0, pixels: 900)
                    .overlay(LinearGradient(colors: [.white.opacity(0.14), .clear, .black.opacity(0.15)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// A black record with grooves and the cover as the centre label.
struct RecordDisc: View {
    let artwork: String?
    let spinning: Bool

    var body: some View {
        TimelineView(.animation(paused: !spinning)) { ctx in
            let angle = spinning ? ctx.date.timeIntervalSinceReferenceDate * 200 : 0
            ZStack {
                Canvas { g, size in
                    let r = min(size.width, size.height) / 2
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(Color(white: 0.05)))
                    var rr = r * 0.97
                    var i = 0
                    while rr > r * 0.36 {
                        g.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)), with: .color(.white.opacity(0.04 + 0.04 * Double(i % 3))), lineWidth: 0.6)
                        rr -= r * 0.02
                        i += 1
                    }
                }
                Circle()
                    .fill(AngularGradient(colors: [.clear, .white.opacity(0.16), .clear, .clear, .white.opacity(0.1), .clear], center: .center))
                    .rotationEffect(.degrees(-angle))
                Artwork(url: artwork, radius: 0, circle: true, pixels: 300)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scaleEffect(0.34)
                Circle().fill(Color.black).scaleEffect(0.03)
            }
            .rotationEffect(.degrees(angle))
        }
        .shadow(color: .black.opacity(0.5), radius: 18, y: 10)
        .accessibilityHidden(true)
    }
}

private struct Tonearm: View {
    let length: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.45)], startPoint: .top, endPoint: .bottom))
                Circle().fill(Color(white: 0.25)).scaleEffect(0.4)
            }
            .frame(width: 26, height: 26)
            Capsule()
                .fill(LinearGradient(colors: [Color(white: 0.92), Color(white: 0.6)], startPoint: .leading, endPoint: .trailing))
                .frame(width: 5, height: length - 30)
                .offset(y: -6)
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(white: 0.8))
                .frame(width: 12, height: 18)
                .offset(y: -8)
        }
        .shadow(color: .black.opacity(0.45), radius: 4, x: 2, y: 3)
        .accessibilityHidden(true)
    }
}
