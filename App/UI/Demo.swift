import SwiftUI

/// Dati finti per provare la grafica nel simulatore. Non esiste nella versione che si installa.
enum Demo {
    #if DEBUG
    static let on = ProcessInfo.processInfo.arguments.contains("-demo")
    static var shot: String { UserDefaults.standard.string(forKey: "shot") ?? "" }
    #else
    static let on = false
    static let shot = ""
    #endif

    static func docs() -> [Doc] {
        if shot == "empty" { return [] }
        func d(_ s: Int) -> Date { Calendar.current.date(byAdding: .day, value: s, to: .now)! }
        return [
            Doc(kind: .identity, holder: "Mario Rossi", number: "CA00000AA", taxCode: "RSSMRA85T10A562S", expiry: d(1900), pages: ["id-a", "id-b"]),
            Doc(kind: .health, holder: "Mario Rossi", number: "80380001234567890123", taxCode: "RSSMRA85T10A562S", expiry: d(41), pages: ["ts-a", "ts-b"]),
            Doc(kind: .license, holder: "Mario Rossi", number: "U1234567A", expiry: d(900), pages: ["pt-a", "pt-b"]),
            Doc(kind: .payment, title: "Carta prepagata", holder: "Mario Rossi", number: "4111 1111 1111 1111", expiry: d(500), pages: ["cc-a"]),
            Doc(kind: .loyalty, title: "Supermercato", code: Code(value: "4006381333931", symbology: .ean13)),
            Doc(kind: .transit, title: "Autobus", holder: "Mario Rossi", code: Code(value: "ESEMPIO-0001", symbology: .qr)),
        ]
    }

    @MainActor static func image(_ name: String) -> UIImage {
        let size = CGSize(width: 1016, height: 640)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let hue = CGFloat(abs(name.utf8.reduce(0) { $0 + Int($1) }) % 100) / 100
            UIColor(hue: hue, saturation: 0.16, brightness: 0.95, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor(hue: hue, saturation: 0.35, brightness: 0.65, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 60, y: 170, width: 250, height: 330), cornerRadius: 20).fill()
            for i in 0..<5 {
                UIBezierPath(roundedRect: CGRect(x: 360, y: 180 + i * 68, width: 520 - i * 60, height: 26), cornerRadius: 13).fill()
            }
            (name.hasSuffix("a") ? "FOTO DI ESEMPIO" : "RETRO DI ESEMPIO" as NSString)
                .draw(at: CGPoint(x: 60, y: 60), withAttributes: [.font: UIFont.systemFont(ofSize: 52, weight: .bold), .foregroundColor: UIColor(white: 0.15, alpha: 1)])
        }
    }

    /// Una tessera finta fotografata storta su un tavolo.
    @MainActor static func tableShot() -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 1500, height: 2000), format: f).image { c in
            UIColor(red: 0.25, green: 0.17, blue: 0.12, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: 1500, height: 2000))
            c.cgContext.translateBy(x: 750, y: 1000); c.cgContext.rotate(by: 0.14)
            UIColor(red: 0.85, green: 0.95, blue: 0.93, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: -580, y: -366, width: 1160, height: 732), cornerRadius: 40).fill()
            for (i, t) in ["TESSERA SANITARIA", "ESEMPIO", "RSSMRA85T10A562S", "MARIO ROSSI", "05/03/2031"].enumerated() {
                (t as NSString).draw(at: CGPoint(x: -500, y: -300 + i * 120), withAttributes: [.font: UIFont.systemFont(ofSize: 62, weight: .semibold), .foregroundColor: UIColor.black])
            }
        }
    }

    /// Prova salvataggio, rilettura dal disco, backup, ripristino ed eliminazione sull'archivio vero (solo simulatore).
    @MainActor static func selfTest() {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-selftest") else { return }
        let store = Store.shared
        var log: [String] = []
        func check(_ ok: Bool, _ s: String) { log.append((ok ? "ok   " : "FAIL ") + s) }
        do {
            for d in store.docs { store.delete(d) }
            let img = tableShot()
            let doc = Doc(kind: .health, holder: "Mario Rossi", taxCode: "rssmra85t10a562s")
            try store.save(Draft(doc: doc, pages: [DraftPage(original: img, image: img), DraftPage(original: img, image: img)], isNew: true))
            let disk = Store.peek()
            check(disk.count == 1 && disk[0].pages.count == 2, "salvato e riletto dal disco")
            check(disk[0].barcode?.value == "RSSMRA85T10A562S", "codice a barre dal codice fiscale")
            let files = disk[0].pages.map { Store.folder.appending(path: $0) }
            check(files.allSatisfy { UIImage(contentsOfFile: $0.path) != nil }, "foto leggibili")
            var edited = Draft(doc: disk[0], pages: [DraftPage(file: disk[0].pages[0], original: img, image: img)])
            edited.doc.title = "Cambiata"
            try store.save(edited)
            check(Store.peek()[0].name == "Cambiata" && !FileManager.default.fileExists(atPath: files[1].path) && FileManager.default.fileExists(atPath: files[0].path), "modifica: tiene la foto giusta, toglie l'altra")
            let sealed = try Backup.seal(store.backupContent(), password: "password di prova")
            store.delete(store.docs[0])
            check(Store.peek().isEmpty && !FileManager.default.fileExists(atPath: files[0].path), "eliminato davvero")
            let n = try store.restore(Backup.open(sealed, password: "password di prova"))
            check(n == 1 && FileManager.default.fileExists(atPath: files[0].path) && Store.peek().count == 1, "ripristinato dal backup")
            check(try store.restore(Backup.open(sealed, password: "password di prova")) == 0, "nessun doppione")
            check(Photocopy.pdf([img, img], note: "Prova").count > 1000, "pdf")
        } catch { check(false, "\(error)") }
        try? log.joined(separator: "\n").write(to: URL.documentsDirectory.appending(path: "selftest.txt"), atomically: true, encoding: .utf8)
        #endif
    }
}
