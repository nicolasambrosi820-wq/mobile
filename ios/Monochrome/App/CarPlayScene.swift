import CarPlay
import UIKit

/// The CarPlay app: library, playlists, albums, recent songs and the Now Playing screen.
/// iOS only offers this scene when the signing profile carries com.apple.developer.carplay-audio;
/// without it this file never runs and the phone app is unaffected.
@objc(MonochromeCarPlaySceneDelegate)
final class CarPlaySceneDelegate: UIResponder, @preconcurrency CPTemplateApplicationSceneDelegate {
    private var ui: CarPlayUI?

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        let ui = CarPlayUI(interfaceController)
        self.ui = ui
        ui.start()
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        ui = nil
    }
}

@MainActor
final class CarPlayUI {
    private let ic: CPInterfaceController
    private var model: AppModel { .shared }
    private let library = CPListTemplate(title: "Libreria", sections: [])
    private let recent = CPListTemplate(title: "Recenti", sections: [])
    private var watch: Task<Void, Never>?

    init(_ ic: CPInterfaceController) { self.ic = ic }

    deinit { watch?.cancel() }

    func start() {
        library.tabTitle = String(localized: "Library")
        library.tabImage = UIImage(systemName: "square.stack.fill")
        recent.tabTitle = String(localized: "Recent")
        recent.tabImage = UIImage(systemName: "clock.fill")
        let tabs = CPTabBarTemplate(templates: [library, recent])
        ic.setRootTemplate(tabs, animated: false, completion: nil)
        Task { [weak self] in
            await AppModel.shared.start()
            self?.reload()
        }
        // Refresh when the library changes (sync, new playlists, likes).
        watch = Task { [weak self] in
            var last = ""
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard let self else { return }
                let s = self.model.library.state
                let key = "\(s.liked.count)|\(s.albums.count)|\(s.history.first?.value.id ?? "")|" + s.playlists.map { "\($0.id)\($0.tracks.count)" }.joined()
                if key != last { last = key; self.reload() }
            }
        }
    }

    private func reload() {
        let s = model.library.state
        var sections: [CPListSection] = []

        var top: [CPListItem] = []
        if !s.liked.isEmpty {
            let liked = CPListItem(text: String(localized: "Liked songs"), detailText: "\(s.liked.count)", image: UIImage(systemName: "heart.fill"))
            liked.accessoryType = .disclosureIndicator
            liked.handler = { [weak self] _, done in
                MainActor.assumeIsolated { self?.openTracks(title: String(localized: "Liked songs"), tracks: self?.model.library.state.liked.map(\.value) ?? []) }
                done()
            }
            top.append(liked)
        }
        if !top.isEmpty { sections.append(CPListSection(items: top)) }

        let playlists = s.playlists.sorted { $0.updatedAt > $1.updatedAt }.filter { !$0.tracks.isEmpty }.map { p -> CPListItem in
            let item = CPListItem(text: p.name, detailText: String(localized: "Playlist"), image: placeholder)
            item.accessoryType = .disclosureIndicator
            loadImage(p.cover ?? p.images.first, into: item)
            let id = p.id
            item.handler = { [weak self] _, done in
                MainActor.assumeIsolated {
                    if let self, let pl = self.model.library.playlist(id) { self.openTracks(title: pl.name, tracks: pl.tracks.map(\.track)) }
                }
                done()
            }
            return item
        }
        if !playlists.isEmpty { sections.append(CPListSection(items: playlists, header: String(localized: "Playlists"), sectionIndexTitle: nil)) }

        let albums = s.albums.sorted { $0.at > $1.at }.map(\.value).map { a -> CPListItem in
            let item = CPListItem(text: a.title, detailText: a.artistLine, image: placeholder)
            item.accessoryType = .disclosureIndicator
            loadImage(a.artwork, into: item)
            let id = a.id
            item.handler = { [weak self] _, done in
                MainActor.assumeIsolated { self?.openAlbum(id) }
                done()
            }
            return item
        }
        if !albums.isEmpty { sections.append(CPListSection(items: albums, header: String(localized: "Albums"), sectionIndexTitle: nil)) }

        library.updateSections(limit(sections))

        var seen = Set<String>()
        let history = s.history.map(\.value).filter { seen.insert($0.id).inserted }
        recent.updateSections([CPListSection(items: trackItems(Array(history.prefix(60)), context: String(localized: "Recent")))])
    }

    private func openTracks(title: String, tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        let shuffle = CPListItem(text: String(localized: "Shuffle"), detailText: nil, image: UIImage(systemName: "shuffle"))
        shuffle.handler = { [weak self] _, done in
            MainActor.assumeIsolated { self?.play(tracks, at: 0, shuffle: true, from: title) }
            done()
        }
        let list = CPListTemplate(title: title, sections: [
            CPListSection(items: [shuffle]),
            CPListSection(items: trackItems(tracks, context: title)),
        ])
        ic.pushTemplate(list, animated: true, completion: nil)
    }

    private func openAlbum(_ id: String) {
        if let page = AlbumPages.cached(id) { return openTracks(title: page.album.title, tracks: page.tracks) }
        Task { [weak self] in
            guard let self, let page = try? await AlbumPages.load(id, data: self.model.data) else { return }
            self.openTracks(title: page.album.title, tracks: page.tracks)
        }
    }

    private func trackItems(_ tracks: [Track], context: String) -> [CPListItem] {
        let shown = Array(tracks.prefix(max(1, CPListTemplate.maximumItemCount - 2)))
        return shown.enumerated().map { i, t in
            let item = CPListItem(text: t.title, detailText: t.artistLine, image: placeholder)
            loadImage(t.artwork, into: item)
            item.handler = { [weak self] _, done in
                MainActor.assumeIsolated { self?.play(tracks, at: i, shuffle: false, from: context) }
                done()
            }
            return item
        }
    }

    private func play(_ tracks: [Track], at i: Int, shuffle: Bool, from: String) {
        model.player.play(tracks, start: i, shuffle: shuffle, from: from)
        if ic.topTemplate !== CPNowPlayingTemplate.shared {
            ic.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
        }
    }

    private func limit(_ sections: [CPListSection]) -> [CPListSection] {
        var left = CPListTemplate.maximumItemCount
        var out: [CPListSection] = []
        for s in sections where left > 0 {
            let items = Array(s.items.prefix(left)).compactMap { $0 as? CPListItem }
            left -= items.count
            out.append(CPListSection(items: items, header: s.header, sectionIndexTitle: nil))
        }
        return out
    }

    private var placeholder: UIImage? { UIImage(systemName: "music.note") }

    private func loadImage(_ url: String?, into item: CPListItem) {
        guard let url else { return }
        if let img = ImagePipeline.cached(url, pixels: 160) { item.setImage(img); return }
        Task {
            if let img = await ImagePipeline.shared.image(url, pixels: 160) { item.setImage(img) }
        }
    }
}
