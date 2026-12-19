import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(PlayerEngine.self) private var player
    @Environment(DeviceConnect.self) private var devices
    private var shown: Bool { player.active || devices.remote != nil }
    private var carShelfKey: String {
        let s = model.library.state
        return "\(s.liked.count)|\(s.albums.count)|" + s.playlists.map { "\($0.id)\($0.tracks.count)\($0.name)" }.joined()
    }
    private var coverPlayer: Bool {
        if #available(iOS 26.1, *) { return true }
        return false
    }

    var body: some View {
        Group {
            if #available(iOS 26.1, *) {
                GlassRoot()
            } else {
                legacy
            }
        }
        .environment(\.accent, model.accent)
        .modifier(RouterSheets(active: !(coverPlayer && router.playerExpanded && shown)))
        .exportHost()
        .onChange(of: shown) { _, active in if !active { router.playerExpanded = false } }
        .task(id: (devices.remoteTrack ?? player.currentTrack)?.artwork) { await model.updateAccent(for: (devices.remoteTrack ?? player.currentTrack)?.artwork) }
        .task(id: carShelfKey) { await CarShelfBridge.refresh(model.library) }

    }

    private var legacy: some View {
        ZStack(alignment: .bottom) {
                ZStack {
                    ForEach(Tab.allCases, id: \.self) { tab in
                        TabStack(tab: tab)
                            .opacity(router.tab == tab ? 1 : 0)
                            .allowsHitTesting(router.tab == tab)
                            .accessibilityHidden(router.tab != tab)
                    }
                }

                VStack(spacing: 0) {
                    OfflineBanner()
                        .padding(.bottom, 10)
                        .animation(.spring(ratio: 0.9, stiffness: 300), value: model.downloads.offline)
                    SelectionBar()
                    if let toast = router.toast {
                        Toast(text: toast)
                            .padding(.bottom, 12)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    VStack(spacing: 0) {
                        if shown {
                            MiniPlayer()
                                .padding(.top, 8)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        } else {
                            Color.clear.frame(height: 24)
                        }
                        TabBar()
                    }
                    .background(
                        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: Mono.black.opacity(0.85), location: 0.28), .init(color: Mono.black, location: 0.6)], startPoint: .top, endPoint: .bottom)
                            .ignoresSafeArea(edges: .bottom)
                            .allowsHitTesting(false)
                    )
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea(.keyboard)

                if router.playerExpanded, shown {
                    FullPlayer()
                        .transition(.identity)
                        .zIndex(2)
                }

                ChallengeHost()
                    .padding(.bottom, router.playerExpanded && shown ? 140 : 64 + (shown ? 76 : 24) + 8)
                    .zIndex(3)
            }
            .background(Mono.black)
            .animation(.spring(ratio: 0.86, stiffness: 340), value: shown)
    }
}

/// Sheets the router opens. While the player is shown full screen by iOS, they must be
/// presented from inside it, so the player carries its own copy and the root's is switched off.
struct RouterSheets: ViewModifier {
    let active: Bool
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { active ? router.trackMenu : nil }, set: { router.trackMenu = $0 })) { track in
                TrackMenuSheet(track: track)
            }
            .sheet(item: Binding(get: { active ? router.addToPlaylist.map(TrackBatch.init) : nil }, set: { router.addToPlaylist = $0?.tracks })) { batch in
                AddToPlaylistSheet(tracks: batch.tracks)
            }
            .fullScreenCover(isPresented: Binding(get: { active && router.songInfo != nil }, set: { if !$0 { router.songInfo = nil } })) {
                if let t = router.songInfo { VinylInfoView(track: t) }
            }
    }
}

@available(iOS 26.1, *)
private struct GlassRoot: View {
    @Namespace private var playerZoom
    @Environment(Router.self) private var router
    @Environment(PlayerEngine.self) private var player
    @Environment(DeviceConnect.self) private var devices
    @AppStorage("ipad.sideQueue") private var sideQueue = true
    @State private var width: CGFloat = 0
    private var shown: Bool { player.active || devices.remote != nil }
    private var showSide: Bool { shown && sideQueue && width >= 1100 }

    var body: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: 0) {
            TabView(selection: Binding(get: { router.tab }, set: { router.select($0) })) {
                ForEach(Tab.allCases, id: \.self) { tab in
                    SwiftUI.Tab(tab.title, systemImage: tab.selectedIcon, value: tab) {
                        TabStack(tab: tab)
                    }
                }
            }
            .tabViewStyle(.sidebarAdaptable)
            .tabBarMinimizeBehavior(.onScrollDown)
            .tabViewBottomAccessory(isEnabled: shown) {
                AccessoryPlayer()
                    .matchedTransitionSource(id: "player", in: playerZoom)
            }
            .environment(\.glassChrome, true)
                if showSide {
                    SideQueue()
                        .frame(width: 340)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.spring(ratio: 0.9, stiffness: 300), value: showSide)

            ChallengeHost()
                .padding(.bottom, shown ? 120 : 64)
                .zIndex(3)
        }
        // Like Apple Music: iOS zooms the player out of the mini player, and a swipe down
        // shrinks it back into it, following the finger.
        .fullScreenCover(isPresented: Binding(get: { router.playerExpanded && shown }, set: { router.playerExpanded = $0 })) {
            FullPlayer(system: true)
                .modifier(RouterSheets(active: true))
                .overlay(alignment: .bottom) { ChallengeHost().padding(.bottom, 140) }
                .navigationTransition(.zoom(sourceID: "player", in: playerZoom))
        }
        .overlay(alignment: .top) { UpdateBanner().padding(.top, 4) }
        .task { await UpdateChecker.shared.check() }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(Mono.black)
        .animation(.spring(ratio: 0.86, stiffness: 340), value: shown)
    }
}

private struct BottomOverlays: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        VStack(spacing: 0) {
            OfflineBanner()
                .padding(.bottom, 10)
                .animation(.spring(ratio: 0.9, stiffness: 300), value: model.downloads.offline)
            SelectionBar()
            if let toast = router.toast {
                Toast(text: toast)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(ratio: 0.86, stiffness: 340), value: router.toast)
    }
}
struct TrackBatch: Identifiable {
    let tracks: [Track]
    var id: String { tracks.map(\.id).joined(separator: ",") }
}

struct TabStack: View {
    let tab: Tab
    @Environment(Router.self) private var router
    @Environment(\.glassChrome) private var glass
    @Namespace private var zoom

    var body: some View {
        NavigationStack(path: router.path(tab)) {
            root
                .bottomBarInset()
                .navigationDestination(for: Route.self) { route in
                    destination(route).bottomBarInset().zoomDestination(route)
                }
        }
        .environment(\.zoomNamespace, zoom)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if glass { BottomOverlays() }
        }
    }

    @ViewBuilder private var root: some View {
        switch tab {
        case .home: HomeScreen()
        case .search: SearchScreen()
        case .library: LibraryScreen()
        }
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .album(let id): AlbumScreen(id: id)
        case .track(let id): TrackScreen(id: id)
        case .artist(let id): ArtistScreen(id: id)
        case .collection(.albums): SavedAlbumsScreen()
        case .collection(let kind): CollectionScreen(kind: kind)
        case .playlist(let id): PlaylistScreen(id: id)
        case .folder(let id): FolderScreen(id: id)
        case .genre(let id, let name): GenreScreen(id: id, name: name)
        case .settings: SettingsScreen()
        case .homeSettings: HomePageSettings()
        case .data: DataSettingsScreen()
        case .login: LoginScreen()
        case .account: AccountScreen()
        case .blocked: BlockedContentScreen()
        case .mix(let id): MixScreen(id: id)
        case .profile(let username): ProfileScreen(username: username)
        case .appearance: AppearanceScreen()
        case .podcasts: PodcastsScreen()
        case .podcast(let id): PodcastShowScreen(id: id)
        case .wrapped: WrappedScreen()
        }
    }
}

struct TabBar: View {
    @Environment(Router.self) private var router

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { tab in
                let selected = router.tab == tab
                Button { router.select(tab) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: selected ? tab.selectedIcon : tab.icon)
                            .font(.system(size: 22, weight: selected ? .semibold : .regular))
                            .frame(height: 26)
                        Text(tab.title).mono(.labelMedium)
                    }
                    .foregroundStyle(selected ? Mono.text : Mono.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.92))
            }
        }
        .frame(height: 64)
    }
}

extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}

private struct BottomBarInset: ViewModifier {
    @Environment(PlayerEngine.self) private var player
    @Environment(DeviceConnect.self) private var devices
    private var shown: Bool { player.active || devices.remote != nil }
    @Environment(\.glassChrome) private var glass

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: glass ? 16 : 64 + (shown ? 76 : 24))
            }
            .modifier(EdgeFades(enabled: glass))
    }
}

private struct SoftTopEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}

/// Fades the page out under the status bar and behind the glass tab bar / mini player,
/// so scrolled text never shows through them (Apple Music does the same).
private struct EdgeFades: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                // Top: iOS's own soft blur under the clock, tinted by the page, no black band.
                .modifier(SoftTopEdge())
                .overlay(alignment: .bottom) {
                    // Covers the whole strip under the bars, down to the screen edge, whatever
                    // size the mini player has (open or folded into the tab bar).
                    GeometryReader { g in
                        let extra = g.safeAreaInsets.bottom
                        // Starts just above the mini player: no dark band over the page, only
                        // the strip behind the glass bars goes dark, like Apple Music.
                        let lead: CGFloat = 20
                        let edge = lead / max(lead + extra, 1)
                        LinearGradient(stops: [.init(color: Mono.black.opacity(0), location: 0), .init(color: Mono.black.opacity(0.35), location: edge), .init(color: Mono.black.opacity(0.92), location: edge + (1 - edge) * 0.4), .init(color: Mono.black, location: 1)], startPoint: .top, endPoint: .bottom)
                            .frame(height: lead + extra)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .offset(y: extra)
                    }
                    .allowsHitTesting(false)
                }
        } else {
            content
        }
    }
}

extension View {
    func bottomBarInset() -> some View { modifier(BottomBarInset()) }
}

/// iPad landscape: the queue stays visible on the right while browsing.
private struct SideQueue: View {
    @AppStorage("ipad.sideQueue") private var sideQueue = true

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Up next").mono(.titleMedium).foregroundStyle(Mono.text)
                Spacer()
                Button { sideQueue = false } label: {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Mono.muted)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel("Hide queue")
            }
            .padding(.leading, 20)
            .padding(.trailing, 8)
            .padding(.top, 12)
            QueuePanel()
        }
        .background(Mono.raised.opacity(0.35))
        .overlay(alignment: .leading) { Rectangle().fill(Mono.line).frame(width: 1) }
    }
}
