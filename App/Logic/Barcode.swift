import Foundation

/// Codici lineari disegnati da noi (quelli che iOS non sa generare). true = barra nera.
enum BarcodeEncoder {
    static func modules(for code: Code) -> [Bool]? {
        switch code.symbology {
        case .code39: code39(code.value)
        case .ean13: ean13(code.value)
        case .ean8: ean8(code.value)
        case .itf: itf(code.value)
        default: nil
        }
    }

    private static let t39: [Character: String] = [
        "0": "nnnwwnwnn", "1": "wnnwnnnnw", "2": "nnwwnnnnw", "3": "wnwwnnnnn", "4": "nnnwwnnnw",
        "5": "wnnwwnnnn", "6": "nnwwwnnnn", "7": "nnnwnnwnw", "8": "wnnwnnwnn", "9": "nnwwnnwnn",
        "A": "wnnnnwnnw", "B": "nnwnnwnnw", "C": "wnwnnwnnn", "D": "nnnnwwnnw", "E": "wnnnwwnnn",
        "F": "nnwnwwnnn", "G": "nnnnnwwnw", "H": "wnnnnwwnn", "I": "nnwnnwwnn", "J": "nnnnwwwnn",
        "K": "wnnnnnnww", "L": "nnwnnnnww", "M": "wnwnnnnwn", "N": "nnnnwnnww", "O": "wnnnwnnwn",
        "P": "nnwnwnnwn", "Q": "nnnnnnwww", "R": "wnnnnnwwn", "S": "nnwnnnwwn", "T": "nnnnwnwwn",
        "U": "wwnnnnnnw", "V": "nwwnnnnnw", "W": "wwwnnnnnn", "X": "nwnnwnnnw", "Y": "wwnnwnnnn",
        "Z": "nwwnwnnnn", "-": "nwnnnnwnw", ".": "wwnnnnwnn", " ": "nwwnnnwnn", "$": "nwnwnwnnn",
        "/": "nwnwnnnwn", "+": "nwnnnwnwn", "%": "nnnwnwnwn", "*": "nwnnwnwnn",
    ]

    static func code39(_ s: String) -> [Bool]? {
        var out: [Bool] = []
        guard !s.isEmpty, !s.contains("*") else { return nil }
        for ch in "*" + s.uppercased() + "*" {
            guard let p = t39[ch] else { return nil }
            for (i, w) in p.enumerated() { out += Array(repeating: i % 2 == 0, count: w == "w" ? 3 : 1) }
            out.append(false)
        }
        out.removeLast()
        return out
    }

    private static let L = ["0001101", "0011001", "0010011", "0111101", "0100011", "0110001", "0101111", "0111011", "0110111", "0001011"]
    private static let parity = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG", "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"]
    private static func r(_ d: Int) -> String { String(L[d].map { $0 == "0" ? "1" : "0" }) }
    private static func g(_ d: Int) -> String { String(r(d).reversed()) }
    private static func bits(_ s: String) -> [Bool] { s.map { $0 == "1" } }

    static func checksumOK(_ d: [Int]) -> Bool {
        let body = d.dropLast().reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 3 : 1) }
        return (10 - body % 10) % 10 == d.last
    }

    static func digits(_ s: String) -> [Int]? {
        let d = s.compactMap(\.wholeNumberValue)
        return d.count == s.count ? d : nil
    }

    static func ean13(_ s: String) -> [Bool]? {
        guard let d = digits(s), d.count == 13, checksumOK(d) else { return nil }
        var out = "101"
        for (i, p) in parity[d[0]].enumerated() { out += p == "L" ? L[d[i + 1]] : g(d[i + 1]) }
        out += "01010"
        for i in 7..<13 { out += r(d[i]) }
        return bits(out + "101")
    }

    static func ean8(_ s: String) -> [Bool]? {
        guard let d = digits(s), d.count == 8, checksumOK(d) else { return nil }
        return bits("101" + d[0..<4].map { L[$0] }.joined() + "01010" + d[4..<8].map(r).joined() + "101")
    }

    static func itf(_ s: String) -> [Bool]? {
        guard let d = digits(s), !d.isEmpty, d.count % 2 == 0 else { return nil }
        let t = ["nnwwn", "wnnnw", "nwnnw", "wwnnn", "nnwnw", "wnwnn", "nwwnn", "nnnww", "wnnwn", "nwnwn"].map(Array.init)
        var out = bits("1010")
        for i in stride(from: 0, to: d.count, by: 2) {
            for k in 0..<5 {
                out += Array(repeating: true, count: t[d[i]][k] == "w" ? 3 : 1)
                out += Array(repeating: false, count: t[d[i + 1]][k] == "w" ? 3 : 1)
            }
        }
        return out + bits("11101")
    }

    /// Quando si scrive un numero a mano: scegliamo noi il formato più probabile.
    static func guess(_ s: String) -> Symbology {
        if ean13(s) != nil { return .ean13 }
        if ean8(s) != nil { return .ean8 }
        return .code128
    }
}
