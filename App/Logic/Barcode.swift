import Foundation

/// Codici lineari disegnati da noi (quelli che iOS non sa generare). true = barra nera.
enum BarcodeEncoder {
    static func modules(for code: Code) -> [Bool]? {
        switch code.symbology {
        case .code39: code39(code.value)
        case .ean13: ean13(code.value)
        case .ean8: ean8(code.value)
        case .itf: itf(code.value)
        case .code128: code128(code.value, gs1: code.gs1 == true)
        default: nil
        }
    }

    private static let t128 = "212222 222122 222221 121223 121322 131222 122213 122312 132212 221213 221312 231212 112232 122132 122231 113222 123122 123221 223211 221132 221231 213212 223112 312131 311222 321122 321221 312212 322112 322211 212123 212321 232121 111323 131123 131321 112313 132113 132311 211313 231113 231311 112133 112331 132131 113123 113321 133121 313121 211331 231131 213113 213311 213131 311123 311321 331121 312113 312311 332111 314111 221411 431111 111224 111422 121124 121421 141122 141221 112214 112412 122114 122411 142112 142211 241211 221114 413111 241112 134111 111242 121142 121241 114212 124112 124211 411212 421112 421211 212141 214121 412121 111143 111341 131141 114113 114311 411113 411311 113141 114131 311141 411131 211412 211214 211232 2331112"
        .split(separator: " ").map { $0.map { $0.wholeNumberValue! } }

    /// Coppie di cifre nel set C, il resto nel set B: viene il codice più corto e quindi più facile da leggere.
    static func code128(_ text: String, gs1: Bool) -> [Bool]? {
        let s = Array(text.utf8)
        guard !s.isEmpty, s.count <= 80, s.allSatisfy({ (32...126).contains($0) || $0 == 29 }) else { return nil }
        func digit(_ i: Int) -> Bool { i < s.count && (48...57).contains(s[i]) }
        func run(_ i: Int) -> Int { var n = 0; while digit(i + n) { n += 1 }; return n }
        var i = 0, inC = run(0) >= 4 || (run(0) == s.count && s.count % 2 == 0)
        var out = [inC ? 105 : 104]
        if gs1 { out.append(102) }
        while i < s.count {
            if s[i] == 29 { out.append(102); i += 1; continue }
            let r = run(i)
            if inC {
                if r >= 2 { out.append(Int(s[i] - 48) * 10 + Int(s[i + 1] - 48)); i += 2 } else { out.append(100); inC = false }
            } else if r % 2 == 0, r >= (i + r == s.count ? 4 : 6) { out.append(99); inC = true }
            else { out.append(Int(s[i]) - 32); i += 1 }
        }
        var sum = out[0]
        for (k, v) in out.enumerated().dropFirst() { sum += k * v }
        out += [sum % 103, 106]
        return out.flatMap { v in t128[v].enumerated().flatMap { k, w in Array(repeating: k % 2 == 0, count: w) } }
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
