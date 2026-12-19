import AVFoundation
import AVKit
import UIKit

/// Title, artist, album and cover attached to each song for AirPlay receivers, so a TV shows
/// the artwork full screen (as with Apple Music) instead of a black page with just the title.
/// Only metadata: it changes nothing in how the song plays.
@MainActor
enum AirPlayMetadata {
    static func attach(to item: AVPlayerItem, track: Track) {
        var items = [
            entry(.commonIdentifierTitle, track.title),
            entry(.commonIdentifierArtist, track.artistLine),
        ]
        if let album = track.albumTitle { items.append(entry(.commonIdentifierAlbumName, album)) }
        item.externalMetadata = items
        guard let url = track.artwork else { return }
        if let img = ImagePipeline.cached(url, pixels: 640), let art = artwork(img) {
            item.externalMetadata = items + [art]
            return
        }
        Task { @MainActor [weak item] in
            guard let img = await ImagePipeline.shared.image(url, pixels: 640), let item, let art = artwork(img) else { return }
            item.externalMetadata = items + [art]
        }
    }

    private static func entry(_ id: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let m = AVMutableMetadataItem()
        m.identifier = id
        m.value = value as NSString
        m.extendedLanguageTag = "und"
        return m
    }

    private static func artwork(_ img: UIImage) -> AVMetadataItem? {
        guard let data = img.jpegData(compressionQuality: 0.9) else { return nil }
        let m = AVMutableMetadataItem()
        m.identifier = .commonIdentifierArtwork
        m.value = data as NSData
        m.dataType = kCMMetadataBaseDataType_JPEG as String
        m.extendedLanguageTag = "und"
        return m
    }
}
