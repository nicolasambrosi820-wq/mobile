import SwiftUI

private enum SearchFilter: String, CaseIterable {
    case all = "All", songs = "Songs", albums = "Albums", artists = "Artists", playlists = "Playlists"

    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .songs: String(localized: "Songs")
        case .albums: String(localized: "Albums")
        case .artists: String(localized: "Artists")
        case .playlists: String(localized: "Playlists")
        }
    }
}

private enum SearchState {
    case idle, loading, failed(String), ready(SearchResults)
}

struct SearchScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryStore.self) private var library
    @Environment(Router.self) private var router
    @State private var query = ""
    @State private var filter: SearchFilter = .all
    @State private var state: SearchState = .idle
    @State private var attempt = 0
    @State private var playlists: [CatalogPlaylist] = []
    @FocusState private var focused: Bool
    @Environment(PlayerEngine.self) private var player

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var stateKey: Int {
        switch state {
        case .idle: 0
        case .loading: 1
        case .failed: 2
        case .ready: 3
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Search").mono(.headlineLarge).foregroundStyle(Mono.text)
                    .padding(.leading, 4)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { focused = false }
                field
                if !trimmed.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(SearchFilter.allCases, id: \.self) { f in
                                Chip(text: f.title, selected: filter == f) { filter = f }
                            }
                        }
                    }
                    .padding(.top, 12)
                    .scrollClipDisabled()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            content
                .animation(.spring(ratio: 0.9, stiffness: 260), value: stateKey)
                .animation(.spring(ratio: 0.9, stiffness: 260), value: filter)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded { focused = false })
        }
        .background(Mono.black)
        .hideNavBar()
        .task(id: "\(trimmed)|\(attempt)") {
            let q = trimmed
            guard !q.isEmpty else {
                state = .idle
                return
            }
            guard SearchLink(q) == nil else { return }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            if case .ready = state {} else { state = .loading }
            do {
                if let pages = model.pages {
                    let (r, p) = try await pages.searchFull(q)
                    guard !Task.isCancelled else { return }
                    playlists = p
                    state = .ready(r)
                } else {
                    let r = try await model.data.search(q)
                    guard !Task.isCancelled else { return }
                    playlists = []
                    state = .ready(r)
                }
            } catch {
                guard !Task.isCancelled else { return }
                state = .failed(String(localized: "Search is unavailable right now"))
            }
        }
        .onChange(of: query) { _, q in
            guard let link = SearchLink(q.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
            query = ""
            focused = false
            open(link)
        }
        .onChange(of: router.searchFocusToken) { _, _ in focused = true }
        .onChange(of: query) { old, q in if q.count > old.count + 1, router.openLink(q) { query = "" } }
        .onChange(of: router.tab) { _, t in
            if t == .search { if query.isEmpty { focused = true } } else { focused = false }
        }
    }

    private func open(_ link: SearchLink) {
        switch link {
        case .album(let id): router.open(.album(id))
        case .artist(let id): router.open(.artist(id))
        case .playlist(let id): router.open(.playlist(id))
        case .catalogPlaylist: router.showToast(String(localized: "This playlist can't be opened in the app"))
        case .track(let id):
            guard let pages = model.pages else { return }
            Task {
                do { player.play([try await pages.track(id)], from: String(localized: "Search")) } catch { router.showToast(String(localized: "Couldn't open this track")) }
            }
        }
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .semibold)).foregroundStyle(Mono.muted)
            TextField("", text: $query, prompt: Text("Artists, songs or albums").foregroundStyle(Mono.faint))
                .font(.system(size: 16))
                .foregroundStyle(Mono.text)
                .tint(Mono.text)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit {
                    library.recordSearch(query)
                    focused = false
                }
            if !query.isEmpty {
                IconButton(icon: "xmark", size: 15, color: Mono.muted, frame: 40) {
                    query = ""
                    focused = true
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(height: 50)
        .glassField()
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .idle:
            SearchHome(pick: { query = $0; focused = false })
                .transition(.opacity)
        case .loading:
            LoadingState().frame(maxHeight: .infinity, alignment: .top).padding(.top, 40)
        case let .failed(message):
            MessageState(icon: "wifi.exclamationmark", title: message, message: String(localized: "Check your connection and try again."), action: String(localized: "Retry")) { attempt += 1 }
                .frame(maxHeight: .infinity)
        case let .ready(r):
            if r.isEmpty && playlists.isEmpty {
                MessageState(icon: "magnifyingglass", title: String(localized: "No results for “\(trimmed)”"), message: String(localized: "Try a different spelling or fewer words."))
                    .frame(maxHeight: .infinity)
            } else {
                SearchResultsList(query: trimmed, results: r, playlists: playlists, filter: filter) { library.recordSearch(query) }
                    .trackSelectable("search")
                    .transition(.opacity.combined(with: .offset(y: 12)))
            }
        }
    }
}

/// What the search tab shows before you type: recent searches and colourful tiles to browse.
private struct SearchHome: View {
    let pick: (String) -> Void
    @Environment(LibraryStore.self) private var library

    private static let tiles: [(String, String, Color)] = [
        ("Pop", "sparkles", Color(red: 0.93, green: 0.27, blue: 0.53)),
        ("Hip Hop", "music.mic", Color(red: 0.95, green: 0.52, blue: 0.16)),
        ("Rock", "guitars.fill", Color(red: 0.80, green: 0.16, blue: 0.19)),
        ("Elettronica", "waveform", Color(red: 0.31, green: 0.36, blue: 0.95)),
        ("Italiana", "heart.fill", Color(red: 0.12, green: 0.62, blue: 0.40)),
        ("Anni '80", "cassette", Color(red: 0.72, green: 0.29, blue: 0.86)),
        ("Jazz", "music.quarternote.3", Color(red: 0.71, green: 0.53, blue: 0.24)),
        ("Chill", "leaf.fill", Color(red: 0.18, green: 0.65, blue: 0.70)),
        ("Allenamento", "figure.run", Color(red: 0.92, green: 0.36, blue: 0.22)),
        ("Classica", "pianokeys", Color(red: 0.45, green: 0.45, blue: 0.52)),
        ("R&B", "moon.stars.fill", Color(red: 0.55, green: 0.20, blue: 0.60)),
        ("Metal", "bolt.fill", Color(red: 0.30, green: 0.30, blue: 0.32)),
    ]

    var body: some View {
        let searches = library.state.searches
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !searches.isEmpty {
                    HStack {
                        Text("Recent searches").mono(.titleMedium).foregroundStyle(Mono.text)
                        Spacer()
                        Button("Clear") { withAnimation(.spring(ratio: 0.9, stiffness: 300)) { library.clearSearches() } }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Mono.muted)
                            .frame(height: 40)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(searches.prefix(12), id: \.self) { s in
                                Button { Haptics.tick(); pick(s) } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "clock.arrow.circlepath").font(.system(size: 12, weight: .semibold))
                                        Text(s).mono(.labelLarge).lineLimit(1)
                                    }
                                    .foregroundStyle(Mono.text)
                                    .padding(.horizontal, 14)
                                    .frame(height: 36)
                                    .glassCapsule(fallback: Mono.raised)
                                }
                                .buttonStyle(PressStyle())
                                .contextMenu {
                                    Button(role: .destructive) { withAnimation { library.removeSearch(s) } } label: { Label("Remove", systemImage: "xmark") }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .scrollClipDisabled()
                }

                PodcastsEntry().padding(.horizontal, 16).padding(.top, 20)

                Text("Browse").mono(.titleMedium).foregroundStyle(Mono.text)
                    .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 12)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                    ForEach(Array(Self.tiles.enumerated()), id: \.offset) { i, t in
                        Button { Haptics.tick(); pick(t.0) } label: { BrowseTile(title: t.0, icon: t.1, color: t.2) }
                            .buttonStyle(PressStyle(scale: 0.95))
                            .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 16)
                Color.clear.frame(height: 24)
            }
        }
        .scrollDismissesKeyboard(.immediately)
    }
}

private struct BrowseTile: View {
    let title: String
    let icon: String
    let color: Color

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [color, color.opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .padding(14)
            Image(systemName: icon)
                .font(.system(size: 44, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .rotationEffect(.degrees(18))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .offset(x: 10, y: 8)
        }
        .frame(height: 92)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct SearchResultsList: View {
    let query: String
    let results: SearchResults
    let playlists: [CatalogPlaylist]
    let filter: SearchFilter
    let commit: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(PlayerEngine.self) private var player
    @Environment(Router.self) private var router
    @State private var tracks: [Track]?
    @State private var albums: [Album]?
    @State private var artists: [Artist]?
    @State private var exhausted: Set<SearchFilter> = []
    @State private var loadingMore = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                switch filter {
                case .all:
                    if let top = results.top { TopResultCard(top: top, commit: commit) }
                    if !results.tracks.isEmpty {
                        SectionHeader(title: String(localized: "Songs"))
                        ForEach(Array(results.tracks.prefix(5).enumerated()), id: \.element.id) { i, t in
                            TrackRow(track: t) { commit(); player.play(results.tracks, start: i, from: String(localized: "Search")) }
                        }
                    }
                    if !results.artists.isEmpty {
                        SectionHeader(title: String(localized: "Artists"))
                        HScroller {
                            ForEach(results.artists) { a in ArtistCard(artist: a, width: 110).simultaneousGesture(TapGesture().onEnded(commit)) }
                        }
                    }
                    if !results.albums.isEmpty {
                        SectionHeader(title: String(localized: "Albums"))
                        HScroller {
                            ForEach(results.albums) { a in AlbumCard(album: a).simultaneousGesture(TapGesture().onEnded(commit)) }
                        }
                    }
                    if !playlists.isEmpty {
                        SectionHeader(title: String(localized: "Playlists"))
                        HScroller {
                            ForEach(playlists) { p in
                                Button { openPlaylist() } label: { MediaCard(artwork: p.artwork, title: p.title, subtitle: playlistLine(p)) }
                                    .buttonStyle(PressStyle())
                            }
                        }
                    }
                case .songs:
                    let list = tracks ?? results.tracks
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                        TrackRow(track: t) { commit(); player.play(list, start: i, from: String(localized: "Search")) }
                    }
                    more(.songs, count: list.count)
                case .albums:
                    ForEach(albums ?? results.albums) { a in
                        ListRow(artwork: a.artwork, title: a.title, subtitle: [a.typeLabel, a.artistLine, a.year].compactMap { $0 }.joined(separator: " · "), explicit: a.explicit) {
                            commit(); router.open(.album(a.id))
                        }
                    }
                    more(.albums, count: (albums ?? results.albums).count)
                case .artists:
                    ForEach(artists ?? results.artists) { a in
                        ListRow(artwork: a.avatar, title: a.name, subtitle: String(localized: "Artist"), circle: true) { commit(); router.open(.artist(a.id)) }
                    }
                    more(.artists, count: (artists ?? results.artists).count)
                case .playlists:
                    if playlists.isEmpty {
                        Text("No playlists found.").mono(.bodyMedium).foregroundStyle(Mono.muted).padding(20)
                    }
                    ForEach(playlists) { p in
                        ListRow(artwork: p.artwork, title: p.title, subtitle: playlistLine(p)) { openPlaylist() }
                    }
                }
                Color.clear.frame(height: 16)
            }
            .padding(.top, 4)
        }
        .scrollDismissesKeyboard(.immediately)
        .onChange(of: query) {
            tracks = nil
            albums = nil
            artists = nil
            exhausted = []
        }
    }

    private func playlistLine(_ p: CatalogPlaylist) -> String {
        [String(localized: "Playlist"), p.trackCount.map { songCount($0) }].compactMap { $0 }.joined(separator: " · ")
    }

    private func openPlaylist() {
        commit()
        router.showToast(String(localized: "This playlist can't be opened in the app"))
    }

    @ViewBuilder private func more(_ f: SearchFilter, count: Int) -> some View {
        if count > 0 && !exhausted.contains(f) && model.pages != nil {
            Button { loadMore(f, count: count) } label: {
                HStack(spacing: 8) {
                    if loadingMore { ProgressView().controlSize(.small).tint(Mono.muted) }
                    Text("Load more").mono(.labelLarge)
                }
                .foregroundStyle(Mono.text)
                .padding(.horizontal, 18)
                .frame(height: 40)
                .background(Mono.elevated, in: Capsule())
            }
            .buttonStyle(PressStyle())
            .disabled(loadingMore)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }

    private func loadMore(_ f: SearchFilter, count: Int) {
        guard let pages = model.pages else { return }
        let limit = count + 20
        loadingMore = true
        Task {
            defer { loadingMore = false }
            var got = 0
            switch f {
            case .songs:
                if let r = try? await pages.searchTracks(query, limit: limit), r.count > count { tracks = r; got = r.count }
            case .albums:
                if let r = try? await pages.searchAlbums(query, limit: limit), r.count > count { albums = r; got = r.count }
            case .artists:
                if let r = try? await pages.searchArtists(query, limit: limit), r.count > count { artists = r; got = r.count }
            default: break
            }
            if got < limit { exhausted.insert(f) }
        }
    }
}

private enum SearchLink {
    case album(String), artist(String), track(String), playlist(String), catalogPlaylist(String)

    init?(_ text: String) {
        guard !text.contains(" "), let url = URL(string: text.hasPrefix("http") ? text : "https://" + text), let rawHost = url.host?.lowercased() else { return nil }
        let host = rawHost.hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost
        guard ["monochrome.st", "monochrome.tf", "samidy.com"].contains(host) else { return nil }
        var parts = url.pathComponents.filter { $0 != "/" }
        if parts.isEmpty, let f = url.fragment { parts = f.split(separator: "/").map(String.init) }
        guard parts.count >= 2 else { return nil }
        let kind = parts[0].lowercased()
        var rest = Array(parts.dropFirst())
        while rest.count > 1, ["t", "tracks", "mono", "monochrome"].contains(rest[0].lowercased()) { rest.removeFirst() }
        guard let id = rest.first?.removingPercentEncoding?.nilIfEmpty else { return nil }
        switch kind {
        case "album": self = .album(id)
        case "artist": self = .artist(id)
        case "track", "song": self = .track(id)
        case "userplaylist": self = .playlist(id)
        case "playlist": self = .catalogPlaylist(id)
        default: return nil
        }
    }
}

struct ListRow: View {
    let artwork: String?
    let title: String
    let subtitle: String
    var circle = false
    var explicit = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Artwork(url: artwork, radius: 4, circle: circle, pixels: 160).frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).mono(.titleMedium).foregroundStyle(Mono.text).lineLimit(1)
                    HStack(spacing: 6) {
                        if explicit { ExplicitBadge() }
                        Text(subtitle).mono(.bodyMedium).foregroundStyle(Mono.muted).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.98))
    }
}

private struct TopResultCard: View {
    let top: TopResult
    let commit: () -> Void
    @Environment(PlayerEngine.self) private var player
    @Environment(Router.self) private var router

    var body: some View {
        let (art, title, sub, circle, isTrack): (String?, String, String, Bool, Bool) = switch top {
        case let .artist(a): (a.avatar, a.name, String(localized: "Artist"), true, false)
        case let .album(a): (a.artwork, a.title, [a.typeLabel, a.artistLine].joined(separator: " · "), false, false)
        case let .track(t): (t.artwork, t.title, [String(localized: "Song"), t.artistLine].joined(separator: " · "), false, true)
        }
        VStack(alignment: .leading, spacing: 0) {
            Text("Top result").mono(.titleLarge).foregroundStyle(Mono.text).padding(.leading, 4).padding(.bottom, 12)
            Button {
                commit()
                switch top {
                case let .artist(a): router.open(.artist(a.id))
                case let .album(a): router.open(.album(a.id))
                case let .track(t): player.play([t], from: String(localized: "Search"))
                }
            } label: {
                ZStack(alignment: .bottomLeading) {
                    Artwork(url: art, radius: 0, pixels: 300)
                        .scaledToFill()
                        .frame(height: 170)
                        .blur(radius: 30)
                        .overlay(LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
                        .clipped()
                    HStack(alignment: .bottom, spacing: 16) {
                        Artwork(url: art, radius: 8, circle: circle, pixels: 400)
                            .frame(width: 120, height: 120)
                            .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(sub).mono(.labelMedium).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                            Text(title).mono(.headlineSmall).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: isTrack ? "play.fill" : "arrow.up.right")
                            .flipsForRightToLeftLayoutDirection(!isTrack)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 50, height: 50)
                            .glassCircle(fallback: .white.opacity(0.2))
                    }
                    .padding(16)
                }
                .frame(height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(PressStyle(scale: 0.98))
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
    }
}
