import Observation
import SwiftUI

enum Tab: Hashable, CaseIterable {
    case home, search, library

    var title: String {
        switch self {
        case .home: String(localized: "Home")
        case .search: String(localized: "Search")
        case .library: String(localized: "Library")
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .search: "magnifyingglass"
        case .library: "music.note.list"
        }
    }

    var selectedIcon: String {
        switch self {
        case .home: "house.fill"
        case .search: "magnifyingglass"
        case .library: "music.note.list"
        }
    }
}

enum CollectionKind: String, Hashable {
    case liked, history, albums
}

enum Route: Hashable {
    case album(String)
    case track(String)
    case artist(String)
    case collection(CollectionKind)
    case playlist(String)
    case folder(String)
    case genre(String, String)
    case settings
    case homeSettings
    case data
    case login
    case account
    case blocked
    case mix(String)
    case profile(String)
    case appearance
    case podcasts
    case podcast(String)
    case wrapped
}

enum PlayerPanel: Hashable { case art, lyrics, queue }

@MainActor
@Observable
final class Router {
    var tab: Tab = .home
    var paths: [Tab: [Route]] = [.home: [], .search: [], .library: []]
    var playerExpanded = false
    /// Bump to close the full player with its slide-down animation.
    var dismissPlayerToken = 0
    /// Song shown in the 3D record "Song info" screen.
    var songInfo: Track?
    var panel: PlayerPanel = .art
    var toast: String?
    var trackMenu: Track?
    var addToPlaylist: [Track]?
    var export: ExportRequest?
    var searchFocusToken = 0
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    func path(_ tab: Tab) -> Binding<[Route]> {
        Binding(get: { self.paths[tab] ?? [] }, set: { self.paths[tab] = $0 })
    }

    func open(_ route: Route) {
        if playerExpanded { dismissPlayerToken += 1 }
        if case .album(let id) = route, isPodcastShowId(id) {
            paths[tab, default: []].append(.podcast(id))
            return
        }
        paths[tab, default: []].append(route)
    }

    func back() {
        _ = paths[tab]?.popLast()
    }

    func select(_ t: Tab) {
        if t == tab {
            paths[t] = []
            if t == .search { searchFocusToken += 1 }
        } else {
            tab = t
        }
    }

    func showToast(_ text: String) {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { toast = text }
        toastTask = Task {
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { toast = nil }
        }
    }

    func handle(_ url: URL) -> Bool {
        if url.host == "monochrome.st" || url.host == "www.monochrome.st" {
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count >= 2 else { return false }
            switch parts[0] {
            case "userplaylist": open(.playlist(parts[1]))
            case "album": open(.album(parts[1]))
            case "artist": open(.artist(parts[1]))
            default: return false
            }
            return true
        }
        return false
    }
}

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel(data: CoreData())
    private var started = false
    let data: MonoData
    let library: LibraryStore
    let home: HomeFeedStore
    let session: SessionStore
    let account: AccountStore
    let downloads: DownloadStore
    let player: PlayerEngine
    let router = Router()
    let devices: DeviceConnect
    var accent: Color = Mono.defaultAccent

    init(data: MonoData) {
        self.data = data
        library = LibraryStore(data: data)
        home = HomeFeedStore(data: data)
        session = SessionStore(data: data)
        account = AccountStore(data: data)
        downloads = DownloadStore(data: data)
        player = PlayerEngine(data: data, library: library, downloads: downloads)
        devices = DeviceConnect(data: data, player: player, router: router)
        MenuStore.shared.attach(data)
        data.connect { [weak self] in self?.handle($0) }
        library.load()
        home.load()
        session.load()
        account.load()
        downloads.load()
    }

    private func handle(_ event: CoreEvent) {
        switch event {
        case .library(let c, let r): library.apply(c, revision: r)
        case .playlists(let c, let r): library.apply(c, revision: r)
        case .account(let c): account.apply(c)
        case .accountMessage(let m): router.showToast(coreText(m))
        case .sync(let s): account.apply(s)
        case .apiRoot(let root): library.applyAPIRoot(root)
        case .home(let c): home.apply(c)
        case .challenge(let c): session.apply(c)
        case .downloads(let c): downloads.apply(c)
        case .downloadProgress(let p): downloads.apply(p)
        case .auth(let e, let c):
            account.apply(e, c)
            switch e {
            case .signedIn(restored: false): router.showToast((c.profile?.displayName ?? c.user?.name).map { String(localized: "Signed in as \($0)") } ?? String(localized: "Signed in"))
            case .signedOut(expired: false): router.showToast(String(localized: "Signed out"))
            case .signedIn, .signedOut, .profileUpdated: break
            }
        }
    }

    func start() async {
        guard !started else { return }
        started = true
        Audio.configure()
        if ProcessInfo.processInfo.arguments.contains("-MonoDemoChallenge") { session.showDemoFailure() }
        runDemoArguments()
        await account.restore()
    }

    /// Screenshot/demo hooks used by UI tests: -MonoDemoPlay <query>, -MonoDemoExpand, -MonoDemoRoute <wrapped|hifi|library>, -MonoDemoSpectrum.
    private func runDemoArguments() {
        let args = ProcessInfo.processInfo.arguments
        func value(_ key: String) -> String? {
            guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        if args.contains("-MonoDemoSpectrum") { HiFiSettings.shared.spectrumInPlayer = true }
        if let route = value("-MonoDemoRoute") {
            switch route {
            case "wrapped": router.open(.wrapped)
            case "hifi": router.open(.settings)
            case "library": router.tab = .library
            default: break
            }
        }
        if let q = value("-MonoDemoPlay") {
            Task { @MainActor in
                for _ in 0..<3 {
                    if let tracks = try? await data.search(q).tracks, !tracks.isEmpty {
                        tracks.prefix(5).forEach { PlayLog.shared.record($0) }
                        player.play(Array(tracks.prefix(10)), from: q)
                        if args.contains("-MonoDemoExpand") {
                            try? await Task.sleep(for: .seconds(2))
                            router.playerExpanded = true
                        }
                        return
                    }
                    try? await Task.sleep(for: .seconds(3))
                }
            }
        }
    }

    func updateAccent(for artwork: String?) async {
        let c = await AccentExtractor.accent(for: artwork)
        withAnimation(.easeInOut(duration: 0.6)) { accent = c }
    }
}

extension EnvironmentValues {
    @Entry var accent: Color = Mono.defaultAccent
}
