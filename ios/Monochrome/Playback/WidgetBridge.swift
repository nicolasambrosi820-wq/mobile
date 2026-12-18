import UIKit
import WidgetKit

/// Publishes the current song to the widgets (via the App Group) and refreshes them when it changes.
@MainActor
enum WidgetBridge {
    private static var last: NowPlayingSnapshot?
    private static var lastArtKey: String?
    private static var reloadTask: Task<Void, Never>?

    static func update(track: Track?, playing: Bool) {
        let snap = track.map {
            NowPlayingSnapshot(title: $0.title, artist: $0.artistLine, album: $0.albumTitle, playing: playing, artworkKey: lastArtKey == $0.artwork ? $0.artwork : nil)
        }
        guard snap != last else { return }
        last = snap
        NowPlayingShared.save(snap)
        scheduleReload()
    }

    static func updateArtwork(_ image: UIImage, key: String, track: Track?, playing: Bool) {
        guard key != lastArtKey, let url = NowPlayingShared.artworkURL else { return }
        let small = image.preparingThumbnail(of: CGSize(width: 360, height: 360)) ?? image
        guard let data = small.jpegData(compressionQuality: 0.85) else { return }
        try? data.write(to: url, options: .atomic)
        lastArtKey = key
        last = nil
        update(track: track, playing: playing)
    }

    private static func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
