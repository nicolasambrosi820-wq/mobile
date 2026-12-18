import SwiftUI

/// Saved albums as record spines on wooden shelves. Tap a spine to pull the record out, tap again to open it.
struct VinylShelf: View {
    let albums: [Album]
    @Environment(Router.self) private var router
    @State private var selected: String?

    var body: some View {
        let rows = stride(from: 0, to: albums.count, by: 14).map { Array(albums[$0..<min($0 + 14, albums.count)]) }
        VStack(spacing: 28) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(spacing: 0) {
                    ScrollView(.horizontal) {
                        HStack(alignment: .bottom, spacing: 3) {
                            ForEach(row) { a in
                                Spine(album: a, open: selected == a.id)
                                    .onTapGesture {
                                        if selected == a.id {
                                            Haptics.tap()
                                            router.open(.album(a.id))
                                        } else {
                                            Haptics.soft(0.5)
                                            withAnimation(.spring(ratio: 0.75, stiffness: 180)) { selected = a.id }
                                        }
                                    }
                                    .zoomSource(.album(a.id))
                            }
                        }
                        .padding(.horizontal, 20)
                        .frame(height: 250, alignment: .bottom)
                    }
                    .scrollIndicators(.hidden)
                    // Shelf plank
                    RoundedRectangle(cornerRadius: 3)
                        .fill(LinearGradient(colors: [Color(red: 0.45, green: 0.3, blue: 0.18), Color(red: 0.27, green: 0.17, blue: 0.1)], startPoint: .top, endPoint: .bottom))
                        .frame(height: 14)
                        .shadow(color: .black.opacity(0.6), radius: 8, y: 6)
                        .padding(.horizontal, 10)
                }
            }
        }
        .padding(.top, 16)
    }
}

private struct Spine: View {
    let album: Album
    let open: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            if open {
                VStack(spacing: 6) {
                    Artwork(url: album.artwork, radius: 4, pixels: 500)
                        .frame(width: 190, height: 190)
                        .shadow(color: .black.opacity(0.5), radius: 12, y: 8)
                    Text(album.title).mono(.titleSmall).foregroundStyle(Mono.text).lineLimit(1).frame(width: 190)
                    Text(album.artistLine).mono(.bodySmall).foregroundStyle(Mono.muted).lineLimit(1).frame(width: 190)
                }
                .transition(.scale(scale: 0.4, anchor: .bottom).combined(with: .opacity))
            } else {
                Artwork(url: album.artwork, radius: 0, pixels: 200)
                    .scaledToFill()
                    .frame(width: 34, height: 220)
                    .blur(radius: 4)
                    .overlay(LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.45)], startPoint: .leading, endPoint: .trailing))
                    .overlay {
                        Text(album.title.uppercased())
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize()
                            .rotationEffect(.degrees(-90))
                            .frame(width: 34, height: 220)
                            .clipped()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 2))
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
                    .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
    }
}
