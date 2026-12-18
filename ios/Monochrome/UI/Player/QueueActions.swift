import SwiftUI

struct QueueActions: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadStore.self) private var downloads
    @Environment(Router.self) private var router

    var body: some View {
        // Like Apple Music: shuffle, repeat and autoplay as equal toggles, the rest in a menu.
        HStack(spacing: 8) {
            toggle("shuffle", on: player.shuffle) { player.toggleShuffle() }
            toggle(player.repeatMode == .one ? "repeat.1" : "repeat", on: player.repeatMode != .off) { player.cycleRepeat() }
            toggle("infinity", on: library.state.autoplay) { withAnimation { player.setAutoplay(!library.state.autoplay) } }
            Menu {
                Button { router.addToPlaylist = player.queueTracks } label: { Label(String(localized: "Add to playlist"), systemImage: "text.badge.plus") }
                Button(action: likeAll) { Label(String(localized: "Like all"), systemImage: "heart") }
                Button(action: download) { Label(String(localized: "Download"), systemImage: "arrow.down.circle") }
                Button(role: .destructive) {
                    withAnimation { player.clearAll() }
                    router.showToast(String(localized: "Queue cleared"))
                } label: { Label(String(localized: "Clear"), systemImage: "xmark.circle") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(Capsule().fill(.white.opacity(0.1)))
                    .contentShape(Capsule())
            }
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 28)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func toggle(_ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.tick(); action() } label: {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(on ? Color.black : .white.opacity(0.9))
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(Capsule().fill(on ? Color.white : .white.opacity(0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.94))
        .animation(.spring(ratio: 0.8, stiffness: 420), value: on)
    }

    private func chip(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                Text(label).mono(.labelSmall).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white.opacity(0.9))
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.1)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressStyle(scale: 0.94))
    }

    private func likeAll() {
        let missing = player.queueTracks.filter { !library.isLiked($0.id) }
        guard !missing.isEmpty else { return router.showToast(String(localized: "All tracks in queue are already liked")) }
        missing.forEach(library.toggleLike)
        router.showToast(String(localized: "Added \(missing.count) tracks to Liked"))
    }

    private func download() {
        let tracks = player.queueTracks.filter { $0.playable && !downloads.isDownloaded($0.id) }
        guard !tracks.isEmpty else { return router.showToast(String(localized: "Queue is already downloaded")) }
        downloads.download(tracks)
        router.showToast(String(localized: "Downloading \(tracks.count) songs"))
    }
}
