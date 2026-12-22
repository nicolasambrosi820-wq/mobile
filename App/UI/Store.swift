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
        let files = docs.prefix(8).flatMap { $0.files.prefix(4) }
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

    private func write(_ image: UIImage, cutout: Bool = false) throws -> String {
        guard let data = cutout ? image.pngData() : image.jpegData(compressionQuality: 0.88) else { throw CocoaError(.fileWriteUnknown) }
        let f = UUID().uuidString + (cutout ? ".png" : ".jpg")
        if !Demo.on { try data.write(to: Self.folder.appending(path: f), options: [.atomic, .completeFileProtection]) }
        cache.setObject(image, forKey: f as NSString)
        return f
    }

    func save(_ draft: Draft) async throws {
        var doc = draft.doc
        // Viso, colori e carta si ricalcolano solo se è cambiata la prima foto o il tipo.
        if let first = draft.pages.first {
            let before = docs.first { $0.id == doc.id }
            if first.file == nil || (doc.look ?? 0) < 3 || before?.kind != doc.kind || before?.pages.first != first.file {
                let d = await Imaging.derive(first.plain ?? first.image, kind: doc.kind)
                doc.photoTint = d.tint
                doc.portrait = nil; doc.skin = nil
                if let p = d.portrait { doc.portrait = try write(p, cutout: true) }
                if let s = d.skin { doc.skin = try write(s) }
                doc.look = 4
            }
        } else { doc.photoTint = nil; doc.portrait = nil; doc.skin = nil }
        doc.title = doc.title.trimmingCharacters(in: .whitespacesAndNewlines)
        doc.taxCode = doc.taxCode.uppercased().filter { !$0.isWhitespace }
        var files: [String] = []
        for page in draft.pages {
            if let f = page.file { files.append(f); continue }
            files.append(try write(page.image))
        }
        doc.pages = files
        var new = docs
        var old: [String] = []
        if let i = new.firstIndex(where: { $0.id == doc.id }) { old = new[i].files; new[i] = doc }
        else { new.insert(doc, at: 0) }
        try withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { try commit(new) }
        erase(Set(old).subtracting(doc.files))
    }

    func delete(_ doc: Doc) {
        do { try commit(docs.filter { $0.id != doc.id }); erase(doc.files) }
        catch { problem = "Non sono riuscito a eliminare il documento." }
    }

    func reorder(_ ids: [UUID]) {
        let by = Dictionary(uniqueKeysWithValues: docs.map { ($0.id, $0) })
        let new = ids.compactMap { by[$0] }
        guard new.count == docs.count, new != docs else { return }
        try? commit(new)
    }

    /// Rilegge i codici già salvati: la 2.1 non sapeva se erano GS1.
    private func recheckCodes() async {
        for doc in docs where doc.look == 3 {
            var code = doc.code
            if let old = code, old.symbology == .code128 {
                for f in doc.pages {
                    guard let img = image(f) else { continue }
                    if let c = await Imaging.read(img).codes.first(where: { $0.value == old.value }) { code = c; break }
                }
            }
            guard let i = docs.firstIndex(where: { $0.id == doc.id }), docs[i].look == 3 else { continue }
            var new = docs
            if new[i].code == doc.code { new[i].code = code }
            new[i].look = 4
            try? commit(new)
        }
    }

    /// I documenti salvati con versioni vecchie non hanno il viso scontornato: lo aggiungiamo adesso, senza toccare le foto.
    func upgrade() async {
        guard loaded, !Demo.on else { return }
        await recheckCodes()
        for doc in docs where (doc.look ?? 0) < 3 && !doc.pages.isEmpty {
            guard let img = image(doc.pages[0]) else { continue }
            let d = await Imaging.derive(img, kind: doc.kind)
            guard let i = docs.firstIndex(where: { $0.id == doc.id }), (docs[i].look ?? 0) < 3,
                  docs[i].pages.first == doc.pages[0] else { continue }
            var new = docs
            new[i].photoTint = d.tint
            let old = new[i].files
            new[i].portrait = d.portrait.flatMap { try? write($0, cutout: true) }
            new[i].skin = d.skin.flatMap { try? write($0) }
            new[i].look = 4
            withAnimation(.smooth(duration: 0.6)) { try? commit(new) }
            if let now = docs.first(where: { $0.id == doc.id }), now.look == 4 { erase(Set(old).subtracting(now.files)) }
        }
    }

    #if DEBUG
    func testReload(_ v: [Doc]) -> Bool {
        guard (try? commit(v)) != nil else { return false }
        loaded = false; docs = []; load()
        return loaded && docs == v
    }
    #endif

    // MARK: backup

    func backupContent() throws -> BackupContent {
        var files: [String: Data] = [:]
        for f in docs.flatMap(\.files) { files[f] = try Data(contentsOf: Self.folder.appending(path: f)) }
        return BackupContent(docs: docs, files: files)
    }

    /// Unisce il backup a quello che c'è già; i documenti presenti non vengono toccati.
    func restore(_ content: BackupContent) throws -> Int {
        let have = Set(docs.map(\.id))
        let incoming = content.docs.filter { !have.contains($0.id) }
        for f in incoming.flatMap(\.files) {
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
                let when = doc.kind.isTicket ? [(3, "scade tra 3 giorni: ricordati di rinnovarlo"), (0, "scade oggi")]
                    : [(60, "scade tra due mesi"), (7, "scade tra una settimana")]
                for (days, text) in when {
                    guard let day = Calendar.current.date(byAdding: .day, value: -days, to: doc.expiry!),
                          let at = Calendar.current.date(bySettingHour: doc.kind.isTicket ? 7 : 10, minute: 0, second: 0, of: day), at > .now else { continue }
                    let c = UNMutableNotificationContent()
                    c.title = doc.name
                    c.body = doc.kind.isTicket ? "L'abbonamento \(text)." : "Questo documento \(text)."
                    c.sound = .default
                    let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
                    try? await center.add(UNNotificationRequest(identifier: "\(doc.id)-\(days)", content: c,
                        trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
                }
            }
        }
    }
}
