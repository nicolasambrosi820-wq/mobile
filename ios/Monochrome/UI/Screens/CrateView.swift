import SwiftUI

/// Liked songs as records in a crate: sleeves in a row, tilted like in a record shop, the one in
/// front standing straight. Tap the one in front and its record slides out and starts playing.
struct CrateView: View {
    let tracks: [Track]
    @Environment(PlayerEngine.self) private var player
    @Environment(Router.self) private var router
    @State private var centered: String?
    @State private var pulled: String?

    private let side: CGFloat = 230

    var body: some View {
        let current = tracks.first { $0.id == centered } ?? tracks.first
        VStack(spacing: 18) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: -60) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                        sleeve(t, index: i)
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content
                                    .rotation3DEffect(.degrees(phase.value * -55), axis: (x: 0, y: 1, z: 0), anchor: phase.value < 0 ? .trailing : .leading, perspective: 0.45)
                                    .scaleEffect(1 - min(abs(phase.value), 1) * 0.18)
                                    .brightness(-min(abs(phase.value), 1) * 0.25)
                            }
                            .zIndex(t.id == centered ? 1 : 0)
                            .id(t.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $centered, anchor: .center)
            .contentMargins(.horizontal, 80, for: .scrollContent)
            .frame(height: side + 90)
            .sensoryFeedback(.selection, trigger: centered)

            if let t = current {
                VStack(spacing: 4) {
                    Text(t.title).mono(.titleMedium).foregroundStyle(Mono.text).lineLimit(1)
                    Text(t.artistLine).mono(.bodyMedium).foregroundStyle(Mono.muted).lineLimit(1)
                }
                .padding(.horizontal, 32)
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.2), value: t.id)
            }
        }
        .padding(.vertical, 10)
        .onAppear { if centered == nil { centered = tracks.first?.id } }
    }

    private func sleeve(_ t: Track, index: Int) -> some View {
        let out = pulled == t.id
        return ZStack {
            // The record, hidden behind the sleeve until it is pulled out.
            RecordDisc(artwork: t.artwork, spinning: out && player.isPlaying)
                .frame(width: side * 0.92, height: side * 0.92)
                .offset(y: out ? -side * 0.32 : 0)
                .opacity(out ? 1 : 0)
            Artwork(url: t.artwork, radius: 4, pixels: 700)
                .frame(width: side, height: side)
                .shadow(color: .black.opacity(0.5), radius: 14, y: 8)
                .offset(y: out ? side * 0.12 : 0)
        }
        .frame(width: side, height: side + 80)
        .contentShape(Rectangle())
        .onTapGesture {
            if centered != t.id {
                withAnimation(.spring(duration: 0.45, bounce: 0)) { centered = t.id }
                return
            }
            Haptics.thunk()
            withAnimation(.spring(duration: 0.5, bounce: 0.25)) { pulled = t.id }
            player.play(tracks, start: index, from: String(localized: "Liked Tracks"))
        }
        .onLongPressGesture { router.trackMenu = t }
    }
}
