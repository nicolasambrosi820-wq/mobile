import SwiftUI

private let songRowHeight: CGFloat = 62

struct HomeScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryStore.self) private var library
    @Environment(HomeFeedStore.self) private var feed
    @Environment(Router.self) private var router
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var tab = 0
    @State private var genre = ""
    @AppStorage(HomePrefs.songs) private var showSongs = true
    @AppStorage(HomePrefs.albums) private var showAlbums = true
    @AppStorage(HomePrefs.artists) private var showArtists = true
    @AppStorage(HomePrefs.jump) private var showJump = true
    @AppStorage(HomePrefs.picks) private var showPicks = true

    private var hasActivity: Bool {
        let s = library.state
        return !s.history.isEmpty || !s.liked.isEmpty || !s.playlists.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Chip(text: String(localized: "Home"), selected: tab == 0) { tab = 0 }
                        Chip(text: String(localized: "Explore"), selected: tab == 1) { tab = 1 }
                        if showPicks { Chip(text: String(localized: "Editor's picks"), selected: tab == 2) { tab = 2 } }
                        Chip(text: String(localized: "Podcasts"), selected: false) { router.open(.podcasts) }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollClipDisabled()
                .padding(.top, 4)
                .padding(.bottom, 8)
                if tab == 0 { homeContent } else if tab == 1 { exploreContent } else { EditorsPicks() }
                Color.clear.frame(height: 24)
            }
        }
        .scrollIndicators(.hidden)
        .background(CoverTint())
        .hideNavBar()
        .task(id: "\(hasActivity)|\(tab)") { if hasActivity && tab == 0 { feed.ensure() } }
        .task(id: library.state.history.count) {
            // Load the albums shown at the top ahead of time, so opening one is instant.
            try? await Task.sleep(for: .milliseconds(800))
            var seen = Set<String>()
            let ids = library.state.history.map(\.value).compactMap(\.albumId).filter { seen.insert($0).inserted }
            let recents = library.state.recents.filter { $0.kind == .album }.map(\.id)
            AlbumPages.prefetch(Array((ids.prefix(6) + recents.prefix(8))), data: model.data)
        }
        .task(id: "\(tab)|\(genre)") {
            guard tab == 1 else { return }
            feed.ensureGenres()
            feed.ensureExplore(genre.isEmpty ? nil : genre)
        }
        .onChange(of: showPicks) { if !showPicks && tab == 2 { tab = 0 } }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text(greeting).mono(.headlineLarge).foregroundStyle(Mono.text).frame(maxWidth: .infinity, alignment: .leading)
            IconButton(icon: "clock.arrow.circlepath", size: 20, frame: 44, glass: true) { router.open(.collection(.history)) }
            IconButton(icon: "gearshape", size: 20, frame: 44, glass: true) { router.open(.settings) }
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5...11: String(localized: "Good morning")
        case 12...17: String(localized: "Good afternoon")
        default: String(localized: "Good evening")
        }
    }

    @ViewBuilder private var homeContent: some View {
        let shortcuts = shortcuts
        if !shortcuts.isEmpty {
            // One per row: the sleeve with its record peeking out, full title beside it.
            let cols = hSize == .regular ? 2 : 1
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: cols), spacing: 8) {
                ForEach(shortcuts.prefix(hSize == .regular ? 6 : 4)) { s in VinylShortcut(item: s) }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        if PlayLog.shared.events.count >= 20 {
            WrappedCard().padding(.horizontal, 16).padding(.bottom, 8)
        }
        if !hasActivity {
            Welcome()
        } else {
            let jump = jumpItems
            var seenJump = Set<String>()
            let records = jump.filter { !$0.circle }.filter { seenJump.insert(TitleParts($0.title).main.lowercased() + "|" + $0.subtitle.lowercased()).inserted }
            let people = jump.filter(\.circle)
            if showJump && !records.isEmpty {
                ShelfHeader(title: String(localized: "Jump back in"), icon: library.state.recents.isEmpty ? nil : "trash") { library.clearRecents() }
                // Albums and playlists only, all square, with more room between them.
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 20) {
                        ForEach(records) { j in
                            Button(action: j.action) {
                                MediaCard(artwork: j.artwork, title: j.title, subtitle: j.subtitle, width: 150)
                            }
                            .buttonStyle(PressStyle())
                            // Album opens out of this cover and shrinks back into it.
                            .modifier(OptionalZoomSource(route: j.route))
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollClipDisabled()
                // Start from the first card whenever the list changes (it was left half scrolled).
                .id(records.map(\.id).joined(separator: ","))
            }
            if showJump && !people.isEmpty {
                ShelfHeader(title: String(localized: "Your artists"))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(people) { j in
                            Button(action: j.action) {
                                VStack(spacing: 8) {
                                    Artwork(url: j.artwork, radius: 46, pixels: 300)
                                        .frame(width: 92, height: 92)
                                        .clipShape(Circle())
                                    Text(j.title).mono(.labelLarge).foregroundStyle(Mono.text).lineLimit(1).frame(width: 96)
                                }
                            }
                            .buttonStyle(PressStyle())
                            .modifier(OptionalZoomSource(route: j.route))
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollClipDisabled()
            }
            // One "For you" section instead of three separate recommendation shelves.
            let songsOn = showSongs && !(feed.songs.items.isEmpty && !feed.songs.pending)
            let albumsOn = showAlbums && !(feed.albums.items.isEmpty && !feed.albums.pending)
            if songsOn || albumsOn {
                ShelfHeader(title: String(localized: "For you"), icon: "arrow.clockwise", enabled: !feed.songs.loading && !feed.albums.loading) {
                    feed.refreshSongs()
                    feed.refreshAlbums()
                }
                if songsOn {
                    SongsShelf(shelf: feed.songs, empty: String(localized: "No song recommendations found."), failed: String(localized: "Failed to load song recommendations."), from: String(localized: "For you"))
                }
                if albumsOn {
                    AlbumsShelf(shelf: feed.albums, empty: String(localized: "Tell us more about what you like so we can recommend albums!"), failed: String(localized: "Failed to load album recommendations."))
                        .padding(.top, 14)
                }
            }
        }
    }

    @ViewBuilder private var exploreContent: some View {
        let data = feed.explore[genre] ?? ExploreShelves()
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Chip(text: String(localized: "All"), selected: genre.isEmpty) { genre = "" }
                ForEach(feed.genres) { g in Chip(text: g.name, selected: false) { router.open(.genre(g.id, g.name)) } }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 4)
        ShelfHeader(title: String(localized: "New & Noteworthy"))
        AlbumsShelf(shelf: data.newAlbums, empty: String(localized: "No new releases found."), failed: String(localized: "Failed to load new releases."))
        ShelfHeader(title: String(localized: "Trending Tracks"))
        SongsShelf(shelf: data.tracks, empty: String(localized: "No trending tracks found."), failed: String(localized: "Failed to load trending tracks."), from: String(localized: "Trending Tracks"))
        ShelfHeader(title: String(localized: "Trending Albums"))
        AlbumsShelf(shelf: data.albums, empty: String(localized: "No trending albums found."), failed: String(localized: "Failed to load trending albums."))
    }

    private var shortcuts: [Shortcut] {
        let s = library.state
        var out: [Shortcut] = []
        if !s.liked.isEmpty {
            out.append(Shortcut(id: "liked", title: String(localized: "Liked Songs"), subtitle: songCount(s.liked.count), artwork: nil, liked: true, albumId: nil) { router.open(.collection(.liked)) })
        }
        var seen = Set<String>()
        var seenNames = Set<String>()
        // One entry per album: "Saturday Night Fever" and its Deluxe edition count as the same.
        let recent = s.history.map(\.value).filter { t in
            guard let id = t.albumId, seen.insert(id).inserted else { return false }
            let key = TitleParts(t.albumTitle ?? t.title).main.lowercased() + "|" + t.artistLine.lowercased()
            return seenNames.insert(key).inserted
        }
        for t in recent.prefix(s.liked.isEmpty ? 6 : 5) {
            let parts = TitleParts(t.albumTitle ?? t.title)
            // The album's artist (Lionel Richie), not the song's (The Commodores on a compilation).
            let albumArtist = t.albumId.flatMap { id in
                AlbumPages.cached(id)?.album.artistLine ?? s.recents.first { $0.kind == .album && $0.id == id }?.subtitle
            } ?? t.artistLine
            let sub = [albumArtist, parts.tag].compactMap { $0 }.joined(separator: " · ")
            out.append(Shortcut(id: "a" + (t.albumId ?? t.id), title: parts.main, subtitle: sub, artwork: t.artwork, liked: false, albumId: t.albumId) {
                if let id = t.albumId { router.open(.album(id)) }
            })
        }
        return out
    }

    private var jumpItems: [JumpItem] {
        let s = library.state
        let fromRecents = s.recents.map { r in
            let own = r.kind == .playlist ? library.playlist(r.id) : nil
            let subtitle = switch r.kind {
            case .album: r.subtitle?.nilIfEmpty ?? String(localized: "Album")
            case .artist: String(localized: "Artist")
            case .mix: String(localized: "Mix")
            case .playlist: String(localized: "Playlist")
            }
            let route: Route? = switch r.kind {
            case .album: .album(r.id)
            case .artist: .artist(r.id)
            case .mix: .mix(r.id)
            default: .playlist(r.id)
            }
            return JumpItem(
                route: route,
                id: "\(r.kind.rawValue):\(r.id)", title: own?.name ?? (r.kind == .mix ? savedMixTitle(id: r.id, title: r.title) : r.title), subtitle: subtitle,
                artwork: own.map { $0.cover ?? $0.images.first } ?? r.artwork, circle: r.kind == .artist
            ) {
                switch r.kind {
                case .album: router.open(.album(r.id))
                case .artist: router.open(.artist(r.id))
                case .mix: router.open(.mix(r.id))
                default: router.open(.playlist(r.id))
                }
            }
        }
        let seen = Set(fromRecents.map(\.id))
        let extra = s.playlists.sorted { $0.updatedAt > $1.updatedAt }.filter { !seen.contains("playlist:\($0.id)") }.map { p in
            JumpItem(route: .playlist(p.id), id: "playlist:\(p.id)", title: p.name, subtitle: String(localized: "Playlist"), artwork: p.cover ?? p.images.first, circle: false) {
                router.open(.playlist(p.id))
            }
        }
        return Array((fromRecents + extra).prefix(12))
    }
}

private struct Shortcut: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let artwork: String?
    let liked: Bool
    let albumId: String?
    let action: () -> Void
}

/// Splits "Saturday Night Fever (The Original Movie Soundtrack) [Deluxe Edition]" into the
/// name and a short tag ("Deluxe"), so titles fit on one line.
struct TitleParts {
    let main: String
    let tag: String?

    init(_ raw: String) {
        var main = raw
        var bits: [String] = []
        while let r = main.range(of: #"\s*[\(\[][^\(\)\[\]]*[\)\]]\s*$"#, options: .regularExpression) {
            bits.insert(String(main[r]).trimmingCharacters(in: CharacterSet(charactersIn: " ()[]")), at: 0)
            main.removeSubrange(r)
        }
        self.main = main.isEmpty ? raw : main
        let lower = bits.joined(separator: " ").lowercased()
        tag = if lower.contains("deluxe") { "Deluxe" }
            else if lower.contains("remaster") { "Remastered" }
            else if lower.contains("live") { "Live" }
            else if lower.contains("expanded") { "Expanded" }
            else if lower.contains("anniversary") { "Anniversary" }
            else if lower.contains("soundtrack") { "Soundtrack" }
            else { nil }
    }
}

/// A shortcut row on a light glass card. Only the album that is playing shows its record,
/// sliding half out of the sleeve and spinning; it stops when you pause.
private struct VinylShortcut: View {
    let item: Shortcut
    @Environment(PlayerEngine.self) private var player

    var body: some View {
        let playing = item.albumId != nil && player.currentTrack?.albumId == item.albumId
        Button(action: { Haptics.tap(); item.action() }) {
            HStack(spacing: 12) {
                SleeveAndDisc(item: item, playing: playing, spinning: playing && player.isPlaying)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .mono(.titleSmall)
                        .foregroundStyle(Mono.text)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .mono(.bodySmall)
                        .foregroundStyle(Mono.muted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(6)
            .padding(.trailing, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(playing ? 0.1 : 0.06)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .modifier(OptionalZoomSource(route: item.albumId.map { .album($0) }))
        .animation(.spring(duration: 0.5, bounce: 0.2), value: playing)
    }
}

private struct SleeveAndDisc: View {
    let item: Shortcut
    let playing: Bool
    let spinning: Bool

    var body: some View {
        ZStack {
            if item.liked {
                LinearGradient(colors: [Color(hex: 0xF7B38E), Color(hex: 0xF2898F)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "heart.fill").font(.system(size: 20)).foregroundStyle(.white))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if playing {
                // The album that's playing turns into its record, cover as the label, spinning.
                RecordDisc(artwork: item.artwork, spinning: spinning)
                    .overlay(Circle().strokeBorder(.white.opacity(0.2), lineWidth: 1))
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            } else {
                Artwork(url: item.artwork, radius: 8, pixels: 200)
                    .transition(.opacity)
            }
        }
        .frame(width: 48, height: 48)
    }
}



private struct JumpItem: Identifiable {
    let route: Route?
    let id: String
    let title: String
    let subtitle: String
    let artwork: String?
    let circle: Bool
    let action: () -> Void
}

struct Chip: View {
    let text: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .mono(.labelLarge)
                .foregroundStyle(selected ? Mono.black : Mono.text)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .glassChip(selected: selected)
        }
        .buttonStyle(PressStyle())
        .animation(.easeOut(duration: 0.18), value: selected)
    }
}

struct ShelfHeader: View {
    let title: String
    var icon: String?
    var enabled = true
    var action: () -> Void = {}

    var body: some View {
        HStack {
            Text(title).mono(.titleLarge).foregroundStyle(Mono.text).frame(maxWidth: .infinity, alignment: .leading)
            if let icon {
                IconButton(icon: icon, size: 17, color: enabled ? Mono.muted : Mono.faint, frame: 40, action: action)
                    .disabled(!enabled)
            }
        }
        .frame(height: 40)
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.top, 24)
        .padding(.bottom, 8)
    }
}

private struct ShelfPlaceholder: View {
    let text: String

    var body: some View {
        Text(text)
            .mono(.bodyMedium)
            .foregroundStyle(Mono.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
    }
}

private extension Shelf {
    var pending: Bool { items.isEmpty && (loading || at == .distantPast) && !failed }
}

struct SongsShelf: View {
    let shelf: Shelf<Track>
    let empty: String
    let failed: String
    let from: String
    @Environment(PlayerEngine.self) private var player
    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        if shelf.pending {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<4, id: \.self) { _ in
                    HStack(spacing: 14) {
                        Skeleton(radius: 4).frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 8) {
                            Skeleton(radius: 3).frame(width: 180, height: 14)
                            Skeleton(radius: 3).frame(width: 110, height: 11)
                        }
                    }
                    .frame(height: songRowHeight)
                }
            }
            .padding(.horizontal, 20)
        } else if shelf.items.isEmpty {
            ShelfPlaceholder(text: shelf.failed ? failed : empty)
        } else {
            let tracks = shelf.items
            let columns = stride(from: 0, to: tracks.count, by: 4).map { Array(tracks.indices[$0..<min($0 + 4, tracks.count)]) }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(columns, id: \.self) { col in
                        VStack(spacing: 0) {
                            ForEach(col, id: \.self) { i in
                                TrackRow(track: tracks[i]) { player.play(tracks, start: i, from: from) }
                                    .frame(width: hSize == .regular ? 400 : 320, height: songRowHeight)
                            }
                        }
                        .frame(height: songRowHeight * 4, alignment: .top)
                    }
                }
                .scrollTargetLayout()
            }
            .frame(height: songRowHeight * 4)
            .scrollTargetBehavior(.viewAligned)
        }
    }
}

struct AlbumsShelf: View {
    let shelf: Shelf<Album>
    let empty: String
    let failed: String

    var body: some View {
        if shelf.pending {
            CardSkeletons(width: 150, circle: false)
        } else if shelf.items.isEmpty {
            ShelfPlaceholder(text: shelf.failed ? failed : empty)
        } else {
            HScroller { ForEach(shelf.items) { AlbumCard(album: $0) } }
        }
    }
}

struct ArtistsShelf: View {
    let shelf: Shelf<Artist>
    let empty: String
    let failed: String

    var body: some View {
        if shelf.pending {
            CardSkeletons(width: 130, circle: true)
        } else if shelf.items.isEmpty {
            ShelfPlaceholder(text: shelf.failed ? failed : empty)
        } else {
            HScroller { ForEach(shelf.items) { ArtistCard(artist: $0) } }
        }
    }
}

private struct CardSkeletons: View {
    let width: CGFloat
    let circle: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: circle ? .center : .leading, spacing: 0) {
                    Skeleton(radius: circle ? width / 2 : 6).frame(width: width, height: width)
                    Skeleton(radius: 3).frame(width: width * 0.7, height: 13).padding(.top, 10)
                    if !circle { Skeleton(radius: 3).frame(width: width * 0.45, height: 11).padding(.top, 6) }
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}

private struct ShortcutTile: View {
    let item: Shortcut

    var body: some View {
        Button(action: item.action) {
            HStack(spacing: 0) {
                if item.liked {
                    LinearGradient(colors: [Color(hex: 0xF7B38E), Color(hex: 0xF2898F)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay(Image(systemName: "heart.fill").font(.system(size: 22)).foregroundStyle(.white))
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    Artwork(url: item.artwork, radius: 0, pixels: 160).frame(width: 56, height: 56)
                }
                Text(item.title)
                    .mono(.titleSmall)
                    .foregroundStyle(Mono.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 56)
            // Frosted tile: lets the cover tint of the page show through, with a fine light edge.
            .background(.white.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
        }
        .buttonStyle(PressStyle(scale: 0.97))
    }
}

private struct Welcome: View {
    @Environment(Router.self) private var router

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Welcome to Monochrome").mono(.headlineSmall).foregroundStyle(Mono.text)
            Text("You haven't listened to anything yet. Search for your favorite songs to get started!")
                .mono(.bodyMedium)
                .foregroundStyle(Mono.muted)
                .padding(.top, 6)
            Button {
                router.select(.search)
                router.searchFocusToken += 1
            } label: {
                WelcomeSearchLabel()
            }
            .buttonStyle(.plain)
            .padding(.top, 18)
        }
        .padding(24)
        .background(LinearGradient(colors: [Color(hex: 0x1C1C1C), Color(hex: 0x0E0E0E)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(16)
    }
}

private struct WelcomeSearchLabel: View {
    var body: some View {
        if #available(iOS 26, *) {
            row(icon: Mono.text, text: Mono.muted)
                .glassEffect(.regular, in: .capsule)
        } else {
            row(icon: .black, text: Color(hex: 0x444444))
                .background(Mono.text, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func row(icon: Color, text: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .semibold)).foregroundStyle(icon)
            Text("Artists, songs or albums").mono(.bodyLarge).foregroundStyle(text)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }
}


/// Small entry to "Your Wrapped", shown once there is enough listening history.
private struct WrappedCard: View {
    @Environment(Router.self) private var router

    var body: some View {
        let stats = WrappedStats(events: PlayLog.shared.events, period: .month)
        Button { router.open(.wrapped) } label: {
            HStack(spacing: 14) {
                Image(systemName: "chart.bar.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(LinearGradient(colors: [Color(hex: 0xF0728F), Color(hex: 0x8F6CF0)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your Wrapped").mono(.titleSmall).foregroundStyle(Mono.text)
                    Text(String(localized: "\(stats.minutes) minutes this month")).mono(.bodySmall).foregroundStyle(Mono.muted)
                }
                Spacer()
                Image(systemName: "chevron.forward").font(.system(size: 13, weight: .semibold)).foregroundStyle(Mono.faint)
            }
            .padding(10)
            .background(LinearGradient(colors: [Color(hex: 0x8F6CF0).opacity(0.16), Color(hex: 0xF0728F).opacity(0.10)], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
        }
        .buttonStyle(PressStyle(scale: 0.98))
    }
}


/// Marks where a page opens from, so it grows out of the tapped cover and shrinks back into it.
private struct OptionalZoomSource: ViewModifier {
    let route: Route?

    func body(content: Content) -> some View {
        if let route { content.zoomSource(route) } else { content }
    }
}
