import SwiftUI
import UserNotifications

@MainActor @Observable final class Router {
    static let shared = Router()
    var open: UUID?
}

/// Archivio locale. I file usano la protezione dati completa di iOS: sono cifrati
/// dal telefono e illeggibili quando è bloccato. Nessuna rete, nessun server.
@MainActor @Observable final class Store {
    static let shared = Store()

    private(set) var docs: [Doc] = []
    private(set) var loaded = false
    var problem: String?

    @ObservationIgnored private let cache = NSCache<NSString, UIImage>()
    nonisolated static let folder = URL.applicationSupportDirectory.appending(path: "Vault", directoryHint: .isDirectory)
    nonisolated static var index: URL { folder.appending(path: "index.json") }

    // MARK: lettura

    /// Se l'indice c'è ma non si legge (telefono bloccato, file rovinato) restiamo
    /// "non caricati": così non si può mai salvare sopra i documenti esistenti.
    func load() {
        guard !loaded else { return }
        if Demo.on { docs = Demo.docs(); loaded = true; return }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: Self.folder, withIntermediateDirectories: true,
                                   attributes: [.protectionKey: FileProtectionType.complete])
            if fm.fileExists(atPath: Self.index.path) {
                docs = try JSONDecoder().decode([Doc].self, from: Data(contentsOf: Self.index))
            }
            problem = nil
            loaded = true
        } catch {
            problem = "Non riesco a leggere l'archivio. I file sono ancora sul telefono: chiudi e riapri l'app."
        }
    }

    nonisolated static func peek() -> [Doc] {
        (try? JSONDecoder().decode([Doc].self, from: Data(contentsOf: index))) ?? []
    }

    func image(_ file: String) -> UIImage? {
        if let hit = cache.object(forKey: file as NSString) { return hit }
        if Demo.on { return Demo.image(file) }
        guard let img = UIImage(contentsOfFile: Self.folder.appending(path: file).path)?.preparingForDisplay() else { return nil }
        cache.setObject(img, forKey: file as NSString)
        return img
    }

    /// Prepara le foto in anticipo, così la carta si gira senza scatti.
    func warm() {
        guard !Demo.on else { return }
        let files = docs.prefix(8).flatMap { $0.pages.prefix(2) }
        let cache = cache
        Task.detached(priority: .utility) {
            for f in files where cache.object(forKey: f as NSString) == nil {
                if let img = UIImage(contentsOfFile: Self.folder.appending(path: f).path)?.preparingForDisplay() {
                    cache.setObject(img, forKey: f as NSString)
                }
            }
        }
    }

    // MARK: scrittura

    private func commit(_ new: [Doc]) throws {
        guard loaded else { throw CocoaError(.fileWriteUnknown) }
        if !Demo.on {
            try JSONEncoder().encode(new).write(to: Self.index, options: [.atomic, .completeFileProtection])
        }
        docs = new
        TascaShortcuts.updateAppShortcutParameters()
        Reminders.refresh(new)
    }

    private func erase(_ files: some Sequence<String>) {
        for f in files {
            cache.removeObject(forKey: f as NSString)
            try? FileManager.default.removeItem(at: Self.folder.appending(path: f))
        }
    }

    func save(_ draft: Draft) throws {
        var doc = draft.doc
        doc.title = doc.title.trimmingCharacters(in: .whitespacesAndNewlines)
        doc.taxCode = doc.taxCode.uppercased().filter { !$0.isWhitespace }
        var files: [String] = []
        for page in draft.pages {
            if let f = page.file { files.append(f); continue }
            guard let data = page.image.jpegData(compressionQuality: 0.88) else { throw CocoaError(.fileWriteUnknown) }
            let f = UUID().uuidString + ".jpg"
            try data.write(to: Self.folder.appending(path: f), options: [.atomic, .completeFileProtection])
            cache.setObject(page.image, forKey: f as NSString)
            files.append(f)
        }
        doc.pages = files
        var new = docs
        var old: [String] = []
        if let i = new.firstIndex(where: { $0.id == doc.id }) { old = new[i].pages; new[i] = doc }
        else { new.insert(doc, at: 0) }
        try commit(new)
        erase(Set(old).subtracting(files))
    }

    func delete(_ doc: Doc) {
        do { try commit(docs.filter { $0.id != doc.id }); erase(doc.pages) }
        catch { problem = "Non sono riuscito a eliminare il documento." }
    }

    func moveToTop(_ doc: Doc) {
        var new = docs.filter { $0.id != doc.id }
        new.insert(doc, at: 0)
        try? commit(new)
    }

    // MARK: backup

    func backupContent() throws -> BackupContent {
        var files: [String: Data] = [:]
        for f in docs.flatMap(\.pages) { files[f] = try Data(contentsOf: Self.folder.appending(path: f)) }
        return BackupContent(docs: docs, files: files)
    }

    /// Unisce il backup a quello che c'è già; i documenti presenti non vengono toccati.
    func restore(_ content: BackupContent) throws -> Int {
        let have = Set(docs.map(\.id))
        let incoming = content.docs.filter { !have.contains($0.id) }
        for f in incoming.flatMap(\.pages) {
            guard let data = content.files[f], !f.contains("/"), !f.contains("..") else { throw Backup.Failure.notABackup }
            try data.write(to: Self.folder.appending(path: f), options: [.atomic, .completeFileProtection])
        }
        try commit(docs + incoming)
        return incoming.count
    }
}

enum Reminders {
    static let key = "reminders"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    static func refresh(_ docs: [Doc]) {
        guard !Demo.on else { return }
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        let dated = docs.filter { $0.expiry != nil }
        guard enabled, !dated.isEmpty else { return }
        Task {
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            for doc in dated {
                for (days, text) in [(60, "scade tra due mesi"), (7, "scade tra una settimana")] {
                    guard let day = Calendar.current.date(byAdding: .day, value: -days, to: doc.expiry!),
                          let at = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: day), at > .now else { continue }
                    let c = UNMutableNotificationContent()
                    c.title = doc.name
                    c.body = "Questo documento \(text)."
                    c.sound = .default
                    let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
                    try? await center.add(UNNotificationRequest(identifier: "\(doc.id)-\(days)", content: c,
                        trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
                }
            }
        }
    }
}
