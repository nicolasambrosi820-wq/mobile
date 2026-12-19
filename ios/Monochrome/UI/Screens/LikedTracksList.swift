import SwiftUI

struct LikedTracksList: View {
    let tracks: [Track]
    @Environment(PlayerEngine.self) private var player
    @Environment(DownloadStore.self) private var downloads
    @Environment(Router.self) private var router
    @AppStorage("library.likedCards") private var cards = false
    @AppStorage("library.likedCrate") private var crate = false
    @State private var query = ""
    @State private var searching = false
    @FocusState private var searchFocus: Bool

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let shown = q.isEmpty ? tracks : PlaylistIO.filter(tracks, query: q).map { tracks[$0] }
        // One row like the mockup: Play and Shuffle on the left, download and search as circles on the right.
        HStack(spacing: 10) {
            PillButton(title: String(localized: "Play"), icon: "play.fill", filled: true) { player.play(tracks, from: String(localized: "Liked Tracks")) }
            PillButton(title: String(localized: "Shuffle"), icon: "shuffle") { player.play(tracks, shuffle: true, from: String(localized: "Liked Tracks")) }
            Spacer(minLength: 0)
            // Everything else in one discreet menu: search, view, download all.
            Menu {
                Button {
                    withAnimation(.spring(ratio: 0.85, stiffness: 380)) {
                        searching.toggle()
                        if !searching { query = "" }
                    }
                } label: { Label(searching ? String(localized: "Clear search") : String(localized: "Search liked songs"), systemImage: "magnifyingglass") }
                Picker(selection: Binding(get: { crate ? 2 : cards ? 1 : 0 }, set: { v in
                    withAnimation(.spring(duration: 0.4, bounce: 0)) { crate = v == 2; cards = v == 1 }
                })) {
                    Label(String(localized: "List view"), systemImage: "list.bullet").tag(0)
                    Label(String(localized: "Card view"), systemImage: "square.grid.2x2").tag(1)
                    Label(String(localized: "Crate"), systemImage: "opticaldisc").tag(2)
                } label: { Label(String(localized: "View"), systemImage: "eye") }
                .pickerStyle(.menu)
                Button(action: downloadAllAction) { Label(String(localized: "Download all"), systemImage: "arrow.down.circle") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Mono.text.opacity(0.8))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 8)
        if searching {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold)).foregroundStyle(Mono.muted)
                    TextField("", text: $query, prompt: Text("Search liked songs").foregroundStyle(Mono.faint))
                        .font(.system(size: 15))
                        .foregroundStyle(Mono.text)
                        .tint(Mono.text)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .focused($searchFocus)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .glassField()
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 6)
            .transition(.move(edge: .top).combined(with: .opacity))
            .onAppear { searchFocus = true }
        }
        if shown.isEmpty {
            Text("No matching songs").mono(.bodyMedium).foregroundStyle(Mono.muted).frame(maxWidth: .infinity).padding(.vertical, 32)
        } else if crate {
            CrateView(tracks: shown)
        } else if cards {
            AdaptiveCardGrid(minWidth: 150) { width in
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, t in
                    Button { player.play(shown, start: i, from: String(localized: "Liked Tracks")) } label: {
                        MediaCard(artwork: t.artwork, title: t.title, subtitle: t.artistLine, width: width)
                    }
                    .buttonStyle(PressStyle())
                    .simultaneousGesture(LongPressGesture().onEnded { _ in router.trackMenu = t })
                }
            }
        } else {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, t in
                TrackRow(track: t) { player.play(shown, start: i, from: String(localized: "Liked Tracks")) }
            }
        }
    }

    private func downloadAllAction() {
        switch downloads.status(tracks) {
        case .done: router.showToast(String(localized: "All liked songs are downloaded"))
        case .active: downloads.cancelOrRemove(tracks)
        case .none, .partial:
            downloads.download(tracks)
            router.showToast(String(localized: "Downloading \(tracks.filter(\.playable).count) songs"))
        }
    }

    /// List, grid or crate (flip through the records like in a shop).
    private var viewMenu: some View {
        Menu {
            Picker(selection: Binding(get: { crate ? 2 : cards ? 1 : 0 }, set: { v in
                withAnimation(.spring(duration: 0.4, bounce: 0)) { crate = v == 2; cards = v == 1 }
            })) {
                Label(String(localized: "List view"), systemImage: "list.bullet").tag(0)
                Label(String(localized: "Card view"), systemImage: "square.grid.2x2").tag(1)
                Label(String(localized: "Crate"), systemImage: "opticaldisc").tag(2)
            } label: { EmptyView() }
        } label: {
            Image(systemName: crate ? "opticaldisc" : cards ? "square.grid.2x2" : "list.bullet")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Mono.text)
                .frame(width: 40, height: 40)
                .glassChip(selected: false)
                .clipShape(Circle())
        }
        .accessibilityLabel(String(localized: "View"))
    }

    /// Download all, as one small icon next to the search instead of a row of its own.
    private var downloadButton: some View {
        let status = downloads.status(tracks)
        let icon: String = switch status {
        case .done: "arrow.down.circle.fill"
        case .active: "stop.circle"
        case .none, .partial: "arrow.down.circle"
        }
        return Button {
            switch status {
            case .done: router.showToast(String(localized: "All liked songs are downloaded"))
            case .active: downloads.cancelOrRemove(tracks)
            case .none, .partial:
                downloads.download(tracks)
                router.showToast(String(localized: "Downloading \(tracks.filter(\.playable).count) songs"))
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Mono.text)
                .frame(width: 40, height: 40)
                .glassChip(selected: false)
                .clipShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .accessibilityLabel(String(localized: "Download all"))
    }

    @ViewBuilder private var downloadAll: some View {
        let status = downloads.status(tracks)
        HStack {
            switch status {
            case .done:
                PillButton(title: String(localized: "Downloaded"), icon: "arrow.down.circle.fill") { router.showToast(String(localized: "All liked songs are downloaded")) }
            case .active:
                PillButton(title: String(localized: "Downloading…"), icon: "stop.circle") { downloads.cancelOrRemove(tracks) }
            case .none, .partial:
                PillButton(title: String(localized: "Download all"), icon: "arrow.down.circle") {
                    downloads.download(tracks)
                    router.showToast(String(localized: "Downloading \(tracks.filter(\.playable).count) songs"))
                }
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
    }
}
