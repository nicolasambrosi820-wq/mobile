import UIKit
import WidgetKit

/// Keeps the App Group list of playlists/albums (and their covers) that the car widgets offer.
@MainActor
enum CarShelfBridge {
    private static var last: [CarItem] = []

    static func refresh(_ library: LibraryStore) async {
        let s = library.state
        var items: [CarItem] = []
        var covers: [String: String] = [:]
        if !s.liked.isEmpty {
            items.append(CarItem(id: "liked", kind: "liked", name: String(localized: "Liked songs"), subtitle: String(localized: "Shuffle"), hasArt: false))
        }
        for p in s.playlists.sorted(by: { $0.updatedAt > $1.updatedAt }).prefix(20) where !p.tracks.isEmpty {
            let art = p.cover ?? p.images.first
            let item = CarItem(id: p.id, kind: "playlist", name: p.name, subtitle: String(localized: "Playlist"), hasArt: art != nil)
            if let art { covers[item.kind + item.id] = art }
            items.append(item)
        }
        for a in s.albums.sorted(by: { $0.at > $1.at }).prefix(20).map(\.value) {
            let item = CarItem(id: a.id, kind: "album", name: a.title, subtitle: a.artistLine, hasArt: a.artwork != nil)
            if let art = a.artwork { covers[item.kind + item.id] = art }
            items.append(item)
        }
        guard items != last else { return }
        last = items
        for item in items where item.hasArt {
            guard let url = CarShelf.artURL(item), !FileManager.default.fileExists(atPath: url.path),
                  let src = covers[item.kind + item.id],
                  let img = await ImagePipeline.shared.image(src, pixels: 320),
                  let data = img.jpegData(compressionQuality: 0.85) else { continue }
            try? data.write(to: url, options: .atomic)
        }
        CarShelf.save(items)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
