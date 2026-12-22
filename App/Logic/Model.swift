import Foundation

enum Kind: String, Codable, CaseIterable, Identifiable {
    case identity, health, license, passport, payment, loyalty, transit, membership, other
    var id: String { rawValue }

    var title: String {
        switch self {
        case .identity: "Carta d'identità"
        case .health: "Tessera sanitaria"
        case .license: "Patente"
        case .passport: "Passaporto"
        case .payment: "Carta di pagamento"
        case .loyalty: "Carta fedeltà"
        case .transit: "Abbonamento"
        case .membership: "Tessera"
        case .other: "Documento"
        }
    }

    var symbol: String {
        switch self {
        case .identity: "person.text.rectangle"
        case .health: "cross.case"
        case .license: "car"
        case .passport: "globe.europe.africa"
        case .payment: "creditcard"
        case .loyalty: "cart"
        case .transit: "tram"
        case .membership: "person.crop.square"
        case .other: "doc.text"
        }
    }

    var tint: Int { Kind.allCases.firstIndex(of: self)! }
    var usesTaxCode: Bool { self == .identity || self == .health }
    var isTicket: Bool { self == .transit }
    /// Carte che devono sembrare quelle vere.
    var wearsPhoto: Bool { [.loyalty, .membership, .payment].contains(self) }
    /// Dove ha senso mostrare il viso preso dal documento.
    var hasFace: Bool { [.identity, .license, .passport, .membership, .transit].contains(self) }
}

enum Symbology: String, Codable, CaseIterable {
    case qr, code128, code39, ean13, ean8, itf, pdf417, aztec, other
    var is2D: Bool { self == .qr || self == .pdf417 || self == .aztec }
    var name: String {
        switch self {
        case .qr: "QR"
        case .code128: "Code 128"
        case .code39: "Code 39"
        case .ean13: "EAN-13"
        case .ean8: "EAN-8"
        case .itf: "ITF"
        case .pdf417: "PDF417"
        case .aztec: "Aztec"
        case .other: "Altro"
        }
    }
}

struct Code: Codable, Equatable, Hashable {
    var value: String
    var symbology: Symbology
    /// Code 128 di tipo GS1: comincia con un segnale speciale che la cassa si aspetta.
    var gs1: Bool?
}

struct Doc: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: Kind = .other
    var title = ""
    var holder = ""
    var number = ""
    var taxCode = ""
    var expiry: Date?
    var code: Code?
    var pages: [String] = []
    var tint: Int?
    var notes = ""
    // Aggiunti nella 1.1: opzionali, gli archivi della 1.0 non li hanno.
    var portrait: String?
    var photoTint: [UInt32]?
    var validFrom: Date?
    var route: String?
    /// Versione del viso ritagliato: 2 = scontornato.
    var look: Int?
    /// La foto del fronte ripulita, usata come carta vera.
    var skin: String?
    /// true = preferisce la carta disegnata alla foto.
    var drawn: Bool?

    /// Tutti i file che appartengono al documento.
    var files: [String] { pages + [portrait, skin].compactMap { $0 } }

    var name: String { title.isEmpty ? kind.title : title }

    /// La tessera sanitaria porta il codice fiscale in Code 39: lo ricaviamo da soli.
    var barcode: Code? {
        if let code, !code.value.isEmpty { return code }
        if kind == .health, TaxCode.isValid(taxCode) { return Code(value: taxCode, symbology: .code39) }
        return nil
    }

    var maskedNumber: String {
        guard kind == .payment else { return number }
        let digits = number.filter(\.isNumber)
        return digits.count > 4 ? "•••• " + digits.suffix(4) : number
    }

    var daysLeft: Int? {
        guard let expiry else { return nil }
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: .now), to: cal.startOfDay(for: expiry)).day
    }

    var expiryText: String? {
        guard let d = daysLeft else { return nil }
        switch d {
        case ..<0: return "Scaduta"
        case 0: return "Scade oggi"
        case 1: return "Scade domani"
        case 2...60: return "Scade tra \(d) giorni"
        default: return nil
        }
    }

    /// Versione corta per la carta chiusa, così il nome resta intero.
    var expiryShort: String? {
        guard let e = expiry, let t = expiryText else { return nil }
        // Sugli abbonamenti la validità è già scritta sotto: qui avvisa solo alla fine.
        if kind.isTicket, (daysLeft ?? 0) > 5 { return nil }
        guard let d = daysLeft, d > 1 else { return t }
        return "Scade " + e.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "it")))
    }

    enum Validity { case none, future, active, expired }
    var validity: Validity {
        let today = Calendar.current.startOfDay(for: .now)
        if let d = daysLeft, d < 0 { return .expired }
        if let f = validFrom, Calendar.current.startOfDay(for: f) > today { return .future }
        return expiry == nil ? .none : .active
    }

    /// Quanto resta dell'abbonamento, da 1 (appena iniziato) a 0.
    var remaining: Double? {
        guard let f = validFrom, let e = expiry, e > f else { return nil }
        let total = e.timeIntervalSince(f) + 86400
        return min(1, max(0, e.timeIntervalSince(Calendar.current.startOfDay(for: .now)) + 86400) / total)
    }

    var firstName: String { holder.split(separator: " ").first.map(String.init) ?? "" }
    var lastDigits: String { String(number.filter(\.isNumber).suffix(4)) }

    /// Il protagonista della carta aperta.
    enum Hero: Equatable { case skin, person, days, code, word(String), symbol }
    var hero: Hero {
        if kind.wearsPhoto, skin != nil, drawn != true { return .skin }
        if kind.isTicket, expiry != nil { return .days }
        if [.health, .loyalty, .transit].contains(kind), barcode != nil { return .code }
        if portrait != nil, kind.hasFace { return .person }
        if kind == .payment, lastDigits.count == 4 { return .word(lastDigits) }
        if barcode != nil, pages.isEmpty { return .code }
        return .symbol
    }
    var heroName: String {
        switch hero { case .code: "Codice"; default: "Carta" }
    }
    /// Scritta gigante sullo sfondo.
    var ghost: String {
        switch hero {
        case .person: return firstName
        case .days: return String(max(0, daysLeft ?? 0))
        case .word(let w): return w
        case .skin, .code, .symbol: return ""
        }
    }
}

enum Side: Hashable {
    case photo(String), code(Code)
}

extension Doc {
    var sides: [Side] { pages.map(Side.photo) + (barcode.map { [Side.code($0)] } ?? []) }
    /// Lati oltre a quello principale. Quello che si vede già non si ripete.
    var backs: [Side] {
        switch hero {
        case .skin: return pages.dropFirst().map(Side.photo)
        case .code: return pages.map(Side.photo)
        default: return sides
        }
    }
    var faces: Int { backs.count + 1 }

    func sideName(_ i: Int) -> String {
        guard i < pages.count else { return "Codice" }
        if pages.count == 1 { return "Foto" }
        return i == 0 ? "Fronte" : i == 1 ? "Retro" : "Pagina \(i + 1)"
    }
    func faceName(_ i: Int) -> String { i == 0 ? heroName : sideName(hero == .skin ? i : i - 1) }

    /// Da quale lato parte lo schermo intero.
    func presentIndex(_ side: Int) -> Int {
        let last = max(0, sides.count - 1)
        if side > 0 { return min(hero == .skin ? side : side - 1, last) }
        return hero == .code || (hero == .skin && barcode != nil) ? last : 0
    }
}
