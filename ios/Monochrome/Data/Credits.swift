import Foundation

/// Song credits (producers, writers, musicians) looked up on MusicBrainz by ISRC.
struct SongCredits: Sendable {
    struct Role: Identifiable, Sendable {
        let id = UUID()
        let role: String
        let names: [String]
    }
    var roles: [Role] = []
}

actor CreditsService {
    static let shared = CreditsService()
    private var cache: [String: SongCredits] = [:]
    private var last = Date.distantPast

    func credits(isrc: String) async -> SongCredits? {
        if let c = cache[isrc] { return c }
        guard let rec = await json("isrc/\(isrc)?inc=artist-rels+work-rels&fmt=json") as? [String: Any],
              let recs = rec["recordings"] as? [[String: Any]], !recs.isEmpty else { return nil }
        var byRole: [String: [String]] = [:]
        var order: [String] = []
        func add(_ role: String, _ name: String) {
            if byRole[role] == nil { order.append(role) }
            if !(byRole[role]?.contains(name) ?? false) { byRole[role, default: []].append(name) }
        }
        // Prefer the recording that has the most relationships.
        let best = recs.max { ($0["relations"] as? [Any])?.count ?? 0 < ($1["relations"] as? [Any])?.count ?? 0 } ?? recs[0]
        var workIds: [String] = []
        for r in (best["relations"] as? [[String: Any]]) ?? [] {
            if let a = r["artist"] as? [String: Any], let name = a["name"] as? String, let type = r["type"] as? String {
                let attrs = (r["attributes"] as? [String]) ?? []
                add(Self.label(type, attrs), name)
            } else if let w = r["work"] as? [String: Any], let id = w["id"] as? String {
                workIds.append(id)
            }
        }
        if let wid = workIds.first, let work = await json("work/\(wid)?inc=artist-rels&fmt=json") as? [String: Any] {
            for r in (work["relations"] as? [[String: Any]]) ?? [] {
                if let a = r["artist"] as? [String: Any], let name = a["name"] as? String, let type = r["type"] as? String {
                    add(Self.label(type, []), name)
                }
            }
        }
        let result = SongCredits(roles: order.map { .init(role: $0, names: byRole[$0] ?? []) })
        cache[isrc] = result
        return result
    }

    private static func label(_ type: String, _ attrs: [String]) -> String {
        switch type {
        case "producer": return String(localized: "Producer")
        case "composer": return String(localized: "Composer")
        case "lyricist": return String(localized: "Lyricist")
        case "writer": return String(localized: "Songwriter")
        case "mix": return String(localized: "Mixing")
        case "mastering": return String(localized: "Mastering")
        case "recording", "engineer", "audio": return String(localized: "Engineer")
        case "arranger", "instrument arranger", "orchestrator": return String(localized: "Arranger")
        case "vocal": return String(localized: "Vocals")
        case "instrument":
            if let first = attrs.first { return first.capitalized }
            return String(localized: "Musician")
        case "performer": return String(localized: "Performer")
        default: return type.capitalized
        }
    }

    private func json(_ path: String) async -> Any? {
        // MusicBrainz allows ~1 request per second.
        let wait = 1.1 - Date.now.timeIntervalSince(last)
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        last = .now
        guard let url = URL(string: "https://musicbrainz.org/ws/2/" + path) else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Monochrome-iOS/0.4 ( https://github.com/nicolasambrosi820-wq/mobile )", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 12
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
}
