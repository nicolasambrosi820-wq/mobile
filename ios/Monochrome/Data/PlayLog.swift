import Foundation

/// Local, private log of every play. Powers the Wrapped stats screen.
struct PlayEvent: Codable, Sendable {
    var track: Track
    var at: Date
}

@MainActor
final class PlayLog {
    static let shared = PlayLog()

    private(set) var events: [PlayEvent] = []
    private var saveTask: Task<Void, Never>?
    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "playlog.json")
    }()

    private init() {
        if let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([PlayEvent].self, from: data) {
            events = list
        }
    }

    func record(_ track: Track) {
        if let last = events.last, last.track.id == track.id, Date.now.timeIntervalSince(last.at) < 30 { return }
        events.append(PlayEvent(track: track, at: .now))
        if events.count > 20_000 { events.removeFirst(events.count - 20_000) }
        scheduleSave()
    }

    func clear() {
        events = []
        scheduleSave()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let snapshot = events
        let url = url
        saveTask = Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }
}

enum WrappedPeriod: Hashable, CaseIterable {
    case month, year, all
}

struct WrappedStats {
    struct Item: Identifiable {
        let id: String
        let title: String
        let subtitle: String?
        let artwork: String?
        let plays: Int
        let track: Track?
        let albumId: String?
    }

    var plays = 0
    var minutes = 0
    var artistsCount = 0
    var topSongs: [Item] = []
    var topArtists: [Item] = []
    var topAlbums: [Item] = []
    var busiestHour: Int?
    var busiestWeekday: Int?
    var firstDate: Date?

    init(events all: [PlayEvent], period: WrappedPeriod, now: Date = .now) {
        let cal = Calendar.current
        let events: [PlayEvent] = all.filter { e in
            switch period {
            case .month: cal.isDate(e.at, equalTo: now, toGranularity: .month)
            case .year: cal.isDate(e.at, equalTo: now, toGranularity: .year)
            case .all: true
            }
        }
        plays = events.count
        guard !events.isEmpty else { return }
        firstDate = events.first?.at
        minutes = Int(events.reduce(Int64(0)) { $0 + $1.track.durationMs } / 60_000)

        var songCount: [String: (Track, Int)] = [:]
        var artistCount: [String: (String, String?, Int)] = [:]
        var albumCount: [String: (String, String, String?, Int)] = [:]
        var hours = [Int](repeating: 0, count: 24)
        var days = [Int](repeating: 0, count: 8)
        for e in events {
            let t = e.track
            songCount[t.id, default: (t, 0)].1 += 1
            for a in t.artists {
                let key = a.id.isEmpty ? a.name : a.id
                let prev = artistCount[key]
                artistCount[key] = (a.name, prev?.1 ?? t.artwork, (prev?.2 ?? 0) + 1)
            }
            if let id = t.albumId, let title = t.albumTitle {
                let prev = albumCount[id]
                albumCount[id] = (title, t.artistLine, t.artwork, (prev?.3 ?? 0) + 1)
            }
            hours[cal.component(.hour, from: e.at)] += 1
            days[cal.component(.weekday, from: e.at)] += 1
        }
        artistsCount = artistCount.count
        topSongs = songCount.values.sorted { $0.1 > $1.1 }.prefix(10).map { t, n in
            Item(id: t.id, title: t.title, subtitle: t.artistLine, artwork: t.artwork, plays: n, track: t, albumId: t.albumId)
        }
        topArtists = artistCount.sorted { $0.value.2 > $1.value.2 }.prefix(5).map { k, v in
            Item(id: k, title: v.0, subtitle: nil, artwork: v.1, plays: v.2, track: nil, albumId: nil)
        }
        topAlbums = albumCount.sorted { $0.value.3 > $1.value.3 }.prefix(6).map { k, v in
            Item(id: k, title: v.0, subtitle: v.1, artwork: v.2, plays: v.3, track: nil, albumId: k)
        }
        busiestHour = hours.indices.max { hours[$0] < hours[$1] }
        busiestWeekday = (1...7).max { days[$0] < days[$1] }
    }
}
