import Foundation

/// Small snapshot of what's playing, shared between the app and its widgets through an App Group.
struct NowPlayingSnapshot: Codable, Sendable, Equatable {
    var title: String
    var artist: String
    var album: String?
    var playing: Bool
    var artworkKey: String?
}

enum NowPlayingShared {
    static let group = "group.st.monochrome.ios"
    private static let key = "nowPlaying"

    static var defaults: UserDefaults? { UserDefaults(suiteName: group) }

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    static func load() -> NowPlayingSnapshot? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(NowPlayingSnapshot.self, from: data)
    }

    static func save(_ s: NowPlayingSnapshot?) {
        guard let defaults else { return }
        if let s, let data = try? JSONEncoder().encode(s) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    static var artworkURL: URL? { container?.appending(path: "nowplaying-art.jpg") }
}
