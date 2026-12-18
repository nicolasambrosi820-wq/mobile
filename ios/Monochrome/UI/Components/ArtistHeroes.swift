import SwiftUI

/// Discography as a jukebox: covers in a 3D row; the one in the middle faces you.
struct JukeboxShelf: View {
    let title: String
    let albums: [Album]
    @Environment(Router.self) private var router
    @State private var centered: String?

    var body: some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: title)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: -28) {
                        ForEach(albums) { a in
                            Button {
                                Haptics.tap()
                                router.open(.album(a.id))
                            } label: {
                                VStack(spacing: 10) {
                                    Artwork(url: a.artwork, radius: 6, pixels: 600)
                                        .frame(width: 200, height: 200)
                                        .shadow(color: .black.opacity(0.55), radius: 16, y: 10)
                                    VStack(spacing: 2) {
                                        Text(a.title).mono(.titleSmall).foregroundStyle(Mono.text).lineLimit(1)
                                        Text([a.year, a.isPlainAlbum ? nil : a.typeLabel].compactMap { $0 }.joined(separator: " · "))
                                            .mono(.bodySmall).foregroundStyle(Mono.muted).lineLimit(1)
                                    }
                                    .frame(width: 190)
                                    .opacity(centered == a.id ? 1 : 0)
                                }
                            }
                            .buttonStyle(PressStyle(scale: 0.96))
                            .zoomSource(.album(a.id))
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content
                                    .rotation3DEffect(.degrees(phase.value * -50), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                                    .scaleEffect(1 - abs(phase.value) * 0.18)
                                    .offset(x: phase.value * -10)
                                    .brightness(-abs(phase.value) * 0.25)
                            }
                            .zIndex(centered == a.id ? 1 : 0)
                            .id(a.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $centered, anchor: .center)
                .contentMargins(.horizontal, 90, for: .scrollContent)
                .scrollIndicators(.hidden)
                .frame(height: 270)
                .onChange(of: centered) { _, _ in Haptics.tick() }
                .onAppear { if centered == nil { centered = albums.first?.id } }
            }
        }
    }
}
