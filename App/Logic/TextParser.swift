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
    var title = ""
    var validFrom: Date?
    var route = ""
}

enum TextParser {
    static func matches(_ pattern: String, in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    /// Il nome di una tessera è di solito la scritta più grande.
    static func cardName(_ lines: [(text: String, height: Double)]) -> String {
        let good = lines.compactMap { l -> (String, Double)? in
            let t = l.text.filter { $0.isLetter || $0.isNumber || " &'.-".contains($0) }.trimmingCharacters(in: .whitespaces)
            let letters = t.filter(\.isLetter).count
            return (3...24).contains(t.count) && letters * 10 >= t.count * 7 ? (t, l.height) : nil
        }
        guard let best = good.max(by: { $0.1 < $1.1 })?.0 else { return "" }
        return best == best.uppercased() && best.count > 4 ? best.capitalized : best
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
        else if flat.contains("ABBONAMENT") || flat.contains("AZIENDA TRASPORTI") || flat.contains("MOVER")
                    || !matches("(?<![A-Z])ATV(?![A-Z])", in: flat).isEmpty { out.kind = .transit }

        else if flat.contains("EDU.IT") || flat.contains("ISTITUTO") || flat.contains("STUDENTE") || flat.contains("BADGE") { out.kind = .membership }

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
        if out.kind == .transit { ticket(flat, into: &out, now: now); return out }
        out.expiry = expiry(in: all, payment: out.kind == .payment, now: now)
        return out
    }

    private static let months = ["GENNAIO", "FEBBRAIO", "MARZO", "APRILE", "MAGGIO", "GIUGNO", "LUGLIO", "AGOSTO", "SETTEMBRE", "OTTOBRE", "NOVEMBRE", "DICEMBRE"]

    /// Abbonamento dell'autobus: inizio, fine e tratta.
    static func ticket(_ text: String, into out: inout Parsed, now: Date) {
        if !matches("(?<![A-Z])ATV(?![A-Z])", in: text).isEmpty || text.contains("TRASPORTI VERONA") || text.contains("MOVER") { out.title = "Abbonamento ATV" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        // Niente date di nascita o di stampa: solo quelle vicine a oggi.
        let near = dates(in: text, shortYear: true).filter { $0 > now.addingTimeInterval(-500 * 86400) && $0 < now.addingTimeInterval(800 * 86400) }
        if let a = near.min(), let b = near.max(), a < b { out.validFrom = a; out.expiry = b }
        else if let hit = matches("(" + months.joined(separator: "|") + ")[ \\n/]+20[0-9]{2}", in: text).first {
            let p = hit.components(separatedBy: CharacterSet(charactersIn: " \n/")).filter { !$0.isEmpty }
            if p.count == 2, let m = months.firstIndex(of: p[0]), let y = Int(p[1]) {
                out.validFrom = cal.date(from: DateComponents(year: y, month: m + 1, day: 1))
                out.expiry = cal.date(from: DateComponents(year: y, month: m + 2, day: 0))
            }
        } else if let only = near.first, only >= cal.startOfDay(for: now) { out.expiry = only }

        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        for (i, l) in lines.enumerated() {
            guard let r = l.range(of: "^(TRATTA|PERCORSO|LINEA|RELAZIONE|ZONA|ZONE)(?![A-Z])[ :.]*", options: .regularExpression) else { continue }
            var v = String(l[r.upperBound...])
            if v.isEmpty, i + 1 < lines.count { v = lines[i + 1] }
            if !v.isEmpty { out.route = v.count > 4 ? v.capitalized : v; break }
        }
        if out.number.isEmpty {
            out.number = matches("(?:TESSERA|CARD|ABBONAMENTO|N\\.?|NR\\.?)[ :.N°]*[0-9]{6,14}(?![0-9])", in: text).first
                .map { String($0.reversed().prefix { $0.isNumber }.reversed()) } ?? ""
        }
    }

    static func dates(in text: String, shortYear: Bool = false) -> [Date] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let year = shortYear ? "(?:(?:19|20)[0-9]{2}|[0-9]{2})" : "(?:19|20)[0-9]{2}"
        return matches("(?<![0-9])[0-3]?[0-9] ?[./-] ?[01]?[0-9] ?[./-] ?" + year + "(?![0-9])", in: text).compactMap { s -> Date? in
            let p = s.components(separatedBy: CharacterSet(charactersIn: "./- ")).compactMap { Int($0) }
            guard p.count == 3, (1...31).contains(p[0]), (1...12).contains(p[1]) else { return nil }
            return cal.date(from: DateComponents(year: p[2] < 100 ? 2000 + p[2] : p[2], month: p[1], day: p[0]))
        }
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
        let dates = dates(in: text)
        // Una scadenza è la data più lontana; se è solo nel passato remoto è una data di nascita o di rilascio.
        guard let last = dates.max(), last > now.addingTimeInterval(-3 * 365 * 86400) else { return nil }
        if dates.count == 1, last < now { return nil }
        return last
    }
}
