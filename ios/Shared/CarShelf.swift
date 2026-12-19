import AppIntents
import Foundation

/// Playlists and albums the app publishes to the App Group so widgets (also on CarPlay, iOS 26)
/// can start them with one tap, without the CarPlay entitlement.
struct CarItem: Codable, Sendable, Hashable {
    var id: String
    var kind: String   // "liked", "playlist", "album"
    var name: String
    var subtitle: String
    var hasArt: Bool
}

enum CarShelf {
    private static let key = "carShelf"

    static func load() -> [CarItem] {
        guard let data = NowPlayingShared.defaults?.data(forKey: key),
              let items = try? JSONDecoder().decode([CarItem].self, from: data) else { return [] }
        return items
    }

    static func save(_ items: [CarItem]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        NowPlayingShared.defaults?.set(data, forKey: key)
    }

    static func artURL(_ item: CarItem) -> URL? {
        let safe = (item.kind + "-" + item.id).map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return NowPlayingShared.container?.appending(path: "car-\(String(safe)).jpg")
    }
}

struct CarItemEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Playlist or album"
    static let defaultQuery = CarItemQuery()

    var id: String
    var item: CarItem

    init(_ item: CarItem) {
        self.item = item
        id = item.kind + ":" + item.id
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(item.name)", subtitle: "\(item.subtitle)")
    }
}

struct CarItemQuery: EntityQuery {
    init() {}
    func entities(for identifiers: [String]) async throws -> [CarItemEntity] {
        CarShelf.load().map(CarItemEntity.init).filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [CarItemEntity] {
        CarShelf.load().map(CarItemEntity.init)
    }

    func defaultResult() async -> CarItemEntity? {
        CarShelf.load().first.map(CarItemEntity.init)
    }
}

/// Widget setting: which playlist or album the tile starts.
struct SelectCarItemIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose music"
    static let description = IntentDescription("Pick the playlist or album this widget starts.")

    @Parameter(title: "Music")
    var item: CarItemEntity?

    init() {}
}
