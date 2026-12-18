import SwiftUI

struct QueueActions: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadStore.self) private var downloads
    @Environment(Router.self) private var router

    var body: some View {
        // Four equal buttons that always fit the width, no sideways scrolling.
        HStack(spacing: 8) {
            chip("plus", String(localized: "queue.chip.playlist", defaultValue: "Playlist")) { router.addToPlaylist = player.queueTracks }
            chip("heart", String(localized: "queue.chip.like", defaultValue: "Like all"), action: likeAll)
            chip("arrow.down", String(localized: "queue.chip.download", defaultValue: "Download"), action: download)
            chip("xmark", String(localized: "queue.chip.clear", defaultValue: "Clear")) {
                withAnimation { player.clearAll() }
                router.showToast(String(localized: "Queue cleared"))
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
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
