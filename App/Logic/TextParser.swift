import Foundation

enum TaxCode {
    private static let odd: [Character: Int] = {
        let v = [1, 0, 5, 7, 9, 13, 15, 17, 19, 21, 2, 4, 18, 20, 11, 3, 6, 8, 12, 14, 16, 10, 22, 25, 24, 23]
        var m: [Character: Int] = [:]
        for (i, c) in "ABCDEFGHIJKLMNOPQRSTUVWXYZ".enumerated() { m[c] = v[i] }
        for (i, c) in "0123456789".enumerated() { m[c] = v[i] }
        return m
    }()

    static func isValid(_ s: String) -> Bool {
        let c = Array(s.uppercased())
        guard c.count == 16,
              s.uppercased().range(of: "^[A-Z]{6}[0-9LMNPQRSTUV]{2}[A-Z][0-9LMNPQRSTUV]{2}[A-Z][0-9LMNPQRSTUV]{3}[A-Z]$",
                                   options: .regularExpression) != nil else { return false }
        var sum = 0
        for i in 0..<15 {
            if i % 2 == 0 { sum += odd[c[i]] ?? 0 }
            else if let n = c[i].wholeNumberValue { sum += n }
            else { sum += Int(c[i].asciiValue! - 65) }
        }
        return Int(c[15].asciiValue! - 65) == sum % 26
    }
}

/// Quello che riusciamo a leggere da una foto del documento.
struct Parsed: Equatable {
    var kind: Kind?
    var holder = ""
    var number = ""
    var taxCode = ""
    var expiry: Date?
}

enum TextParser {
    static func matches(_ pattern: String, in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    static func luhn(_ digits: String) -> Bool {
        var sum = 0
        for (i, c) in digits.reversed().enumerated() {
            guard var n = c.wholeNumberValue else { return false }
            if i % 2 == 1 { n *= 2; if n > 9 { n -= 9 } }
            sum += n
        }
        return sum % 10 == 0
    }

    static func parse(_ lines: [String], now: Date = .now) -> Parsed {
        var out = Parsed()
        let up = lines.map { $0.uppercased() }
        let all = up.joined(separator: "\n")
        let flat = all.folding(options: .diacriticInsensitive, locale: Locale(identifier: "it"))
        let compact = up.map { $0.replacingOccurrences(of: " ", with: "") }

        for line in compact {
            if let cf = matches("[A-Z]{6}[0-9LMNPQRSTUV]{2}[A-Z][0-9LMNPQRSTUV]{2}[A-Z][0-9LMNPQRSTUV]{3}[A-Z]", in: line)
                .first(where: TaxCode.isValid) { out.taxCode = cf; break }
        }

        let card = compact.flatMap { matches("(?<![0-9])[2-6][0-9]{14,15}(?![0-9])", in: $0) }.first(where: luhn)

        if flat.contains("TESSERA SANITARIA") || flat.contains("ASSICURAZIONE MALATTIA") { out.kind = .health }
        else if flat.contains("PATENTE") || flat.contains("DRIVING LICENCE") { out.kind = .license }
        else if flat.contains("PASSAPORTO") || flat.contains("PASSPORT") || compact.contains(where: { $0.hasPrefix("P<") }) { out.kind = .passport }
        else if flat.contains("IDENTITA") || flat.contains("IDENTITY CARD") || compact.contains(where: { $0.hasPrefix("C<ITA") }) { out.kind = .identity }
        else if card != nil { out.kind = .payment }

        switch out.kind {
        case .health: out.number = compact.flatMap { matches("(?<![0-9])80380[0-9]{15}(?![0-9])", in: $0) }.first ?? ""
        case .identity: out.number = compact.flatMap { matches("(?<![A-Z0-9])[A-Z]{2}[0-9]{5}[A-Z]{2}(?![A-Z0-9])", in: $0) }.first ?? ""
        case .license: out.number = compact.flatMap { matches("(?<![A-Z0-9])[A-Z]{1,2}[0-9A-Z][0-9]{6}[A-Z](?![A-Z0-9])", in: $0) }.first ?? ""
        case .passport: out.number = compact.flatMap { matches("(?<![A-Z0-9])[A-Z]{2}[0-9]{7}(?![A-Z0-9])", in: $0) }.first ?? ""
        case .payment:
            if let card { out.number = stride(from: 0, to: card.count, by: 4).map { i in
                String(card.dropFirst(i).prefix(4)) }.joined(separator: " ") }
        default: break
        }

        out.holder = mrzName(compact) ?? ""
        out.expiry = expiry(in: all, payment: out.kind == .payment, now: now)
        return out
    }

    /// Riga del nome nella zona a lettura ottica: COGNOME<<NOME<<<<
    static func mrzName(_ lines: [String]) -> String? {
        for var l in lines where l.contains("<<") {
            if l.hasPrefix("P<") { l = String(l.dropFirst(5)) }
            while l.hasSuffix("<") { l.removeLast() }
            guard l.range(of: "^[A-Z]+(<[A-Z]+)*<<[A-Z]+(<[A-Z]+)*$", options: .regularExpression) != nil else { continue }
            let p = l.components(separatedBy: "<<")
            return (p[1] + " " + p[0]).replacingOccurrences(of: "<", with: " ").capitalized
        }
        return nil
    }

    static func expiry(in text: String, payment: Bool, now: Date) -> Date? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        if payment {
            let d = matches("(?<![0-9/])(0[1-9]|1[0-2]) ?/ ?[0-9]{2}(?![0-9/])", in: text).compactMap { s -> Date? in
                let p = s.replacingOccurrences(of: " ", with: "").split(separator: "/").compactMap { Int($0) }
                guard p.count == 2 else { return nil }
                return cal.date(from: DateComponents(year: 2000 + p[1], month: p[0] + 1, day: 0))
            }
            return d.max()
        }
        let dates = matches("(?<![0-9])[0-3][0-9] ?[./-] ?[01][0-9] ?[./-] ?(19|20)[0-9]{2}(?![0-9])", in: text).compactMap { s -> Date? in
            let p = s.components(separatedBy: CharacterSet(charactersIn: "./- ")).compactMap { Int($0) }
            guard p.count == 3, (1...31).contains(p[0]), (1...12).contains(p[1]) else { return nil }
            return cal.date(from: DateComponents(year: p[2], month: p[1], day: p[0]))
        }
        // Una scadenza è la data più lontana; se è solo nel passato remoto è una data di nascita o di rilascio.
        guard let last = dates.max(), last > now.addingTimeInterval(-3 * 365 * 86400) else { return nil }
        if dates.count == 1, last < now { return nil }
        return last
    }
}
