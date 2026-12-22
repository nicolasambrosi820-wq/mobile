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
}
