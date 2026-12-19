import AppIntents

// These intents run inside the app's process (AudioPlaybackIntent), so widgets and Siri
// control the real player. The widget target only needs the types to build its buttons.

struct PlayPauseIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or pause"
    static let description = IntentDescription("Plays or pauses the music in Monochrome.")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        #if MONO_APP
        await IntentBridge.prepare()
        AppModel.shared.player.toggle()
        #endif
        return .result()
    }
}

struct NextTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Next song"
    static let description = IntentDescription("Skips to the next song in Monochrome.")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        #if MONO_APP
        await IntentBridge.prepare()
        AppModel.shared.player.next()
        #endif
        return .result()
    }
}

struct PreviousTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Previous song"
    static let description = IntentDescription("Goes back to the previous song in Monochrome.")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        #if MONO_APP
        await IntentBridge.prepare()
        AppModel.shared.player.previous()
        #endif
        return .result()
    }
}

struct PlayLikedIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play liked songs"
    static let description = IntentDescription("Plays your liked songs in Monochrome, shuffled.")

    @Parameter(title: "Shuffle", default: true)
    var shuffle: Bool

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        #if MONO_APP
        await IntentBridge.prepare()
        let model = AppModel.shared
        for _ in 0..<20 where model.library.state.liked.isEmpty {
            try? await Task.sleep(for: .milliseconds(150))
        }
        let tracks = model.library.state.liked.map(\.value)
        if !tracks.isEmpty {
            model.player.play(tracks, shuffle: shuffle, from: String(localized: "Liked Tracks"))
        }
        #endif
        return .result()
    }
}

struct PlayCollectionIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play playlist or album"
    static let description = IntentDescription("Starts one of your playlists or albums in Monochrome.")
    static let isDiscoverable = false

    @Parameter(title: "ID") var itemId: String
    @Parameter(title: "Kind") var kind: String
    @Parameter(title: "Shuffle", default: false) var shuffle: Bool

    init() {}

    init(id: String, kind: String, shuffle: Bool = false) {
        self.itemId = id
        self.kind = kind
        self.shuffle = shuffle
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if MONO_APP
        await IntentBridge.prepare()
        let model = AppModel.shared
        for _ in 0..<20 where model.library.state.liked.isEmpty && model.library.state.playlists.isEmpty {
            try? await Task.sleep(for: .milliseconds(150))
        }
        switch kind {
        case "liked":
            let tracks = model.library.state.liked.map(\.value)
            if !tracks.isEmpty { model.player.play(tracks, shuffle: true, from: String(localized: "Liked Tracks")) }
        case "playlist":
            if let p = model.library.playlist(itemId) {
                let tracks = p.tracks.map(\.track)
                if !tracks.isEmpty { model.player.play(tracks, shuffle: shuffle, from: p.name) }
            }
        case "album":
            if let page = try? await AlbumPages.load(itemId, data: model.data), !page.tracks.isEmpty {
                model.player.play(page.tracks, shuffle: shuffle, from: page.album.title)
            }
        default: break
        }
        #endif
        return .result()
    }
}
