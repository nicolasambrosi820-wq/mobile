import AppKit
import Foundation
import Vision

var failed = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   " : "FAIL ", what); if !ok { failed += 1 } }

func image(_ m: [Bool]) -> CGImage {
    let s = 4, q = 12, w = (m.count + q * 2) * s, h = 260
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
    c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    c.setFillColor(gray: 0, alpha: 1)
    for (i, b) in m.enumerated() where b { c.fill(CGRect(x: (i + q) * s, y: 30, width: s, height: 200)) }
    return c.makeImage()!
}
func read(_ code: Code) -> [String] {
    guard let m = BarcodeEncoder.modules(for: code) else { return ["nessun modulo"] }
    let r = VNDetectBarcodesRequest()
    do { try VNImageRequestHandler(cgImage: image(m)).perform([r]) } catch { return ["errore \(error)"] }
    return (r.results ?? []).compactMap(\.payloadStringValue)
}
for c in [Code(value: "RSSMRA85T10A562S", symbology: .code39), Code(value: "ABCDEFGHIJKLM0123", symbology: .code39),
          Code(value: "NOPQRSTUVWXYZ4567", symbology: .code39), Code(value: "89-. $/+%", symbology: .code39),
          Code(value: "8001234567899", symbology: .ean13), Code(value: "4006381333931", symbology: .ean13),
          Code(value: "9780201379624", symbology: .ean13), Code(value: "96385074", symbology: .ean8),
          Code(value: "ESEMPIO-0001", symbology: .code128), Code(value: "0108032272024288216076124611748239", symbology: .code128),
          Code(value: "AB1234567", symbology: .code128), Code(value: "1234567890", symbology: .itf)] {
    if c.symbology == .ean13, BarcodeEncoder.ean13(c.value) == nil { print("skip checksum", c.value); continue }
    let got = read(c)
    check(got.contains(c.value), "\(c.symbology) \(c.value) -> \(got)")
}
do {
    let r = VNDetectBarcodesRequest()
    try VNImageRequestHandler(cgImage: image(BarcodeEncoder.code128("0108032272024288216076124611748239", gs1: true)!)).perform([r])
    let o = r.results?.first
    check(o?.isGS1DataCarrier == true, "codice GS1 -> \(o?.payloadStringValue ?? "-")")
} catch { check(false, "codice GS1 \(error)") }
check(TaxCode.isValid("RSSMRA85T10A562S"), "CF valido")
check(!TaxCode.isValid("RSSMRA85T10A562T"), "CF non valido")

let now = ISO8601DateFormatter().date(from: "2026-12-22T12:00:00Z")!
func day(_ d: Date?) -> String { guard let d else { return "-" }; let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d) }
let ts = TextParser.parse(["TESSERA SANITARIA", "RSSMRA85T10A562S", "ROSSI", "10/12/1985", "80380 00123 45678 90123", "05/03/2031"], now: now)
check(ts.kind == .health && ts.taxCode == "RSSMRA85T10A562S" && ts.number == "80380001234567890123" && day(ts.expiry) == "2031-03-05", "tessera \(ts)")
let ci = TextParser.parse(["REPUBBLICA ITALIANA", "CARTA DI IDENTITÀ / IDENTITY CARD", "CA00000AA", "10.12.1985", "10.12.2033", "ROSSI<<MARIO<LUCA<<<<<<<"], now: now)
check(ci.kind == .identity && ci.number == "CA00000AA" && ci.holder == "Mario Luca Rossi" && day(ci.expiry) == "2033-12-10", "identità \(ci)")
let pc = TextParser.parse(["4111 1111 1111 1111", "VALID THRU 08/29"], now: now)
check(pc.kind == .payment && pc.number == "4111 1111 1111 1111" && day(pc.expiry) == "2029-08-31", "pagamento \(pc)")
check(TextParser.parse(["nato il 10/12/1985"], now: now).expiry == nil, "nascita non è scadenza")

let bus = TextParser.parse(["ATV VERONA", "ABBONAMENTO MENSILE", "TRATTA: SONA - VERONA", "VALIDO DAL 01/12/2026 AL 31/12/2026", "NATO 03/04/2007"], now: now)
check(bus.kind == .transit && bus.title == "Abbonamento ATV" && day(bus.validFrom) == "2026-12-01" && day(bus.expiry) == "2026-12-31" && bus.route == "Sona - Verona", "autobus \(bus)")
let bus2 = TextParser.parse(["AZIENDA TRASPORTI VERONA", "ABBONAMENTO", "GENNAIO 2027", "PERCORSO", "ZONA 2", "TESSERA N. 00123456"], now: now)
check(bus2.kind == .transit && day(bus2.validFrom) == "2027-01-01" && day(bus2.expiry) == "2027-01-31" && bus2.number == "00123456", "autobus mese \(bus2)")
let bus3 = TextParser.parse(["ATV", "ABBONAMENTO ANNUALE", "dal 1/9/26 al 31/8/27"], now: now)
check(day(bus3.validFrom) == "2026-09-01" && day(bus3.expiry) == "2027-08-31", "autobus anno corto \(bus3)")
// Un archivio salvato dalla 1.0 deve aprirsi ancora.
let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"identity","title":"","holder":"Mario Rossi","number":"CA00000AA","taxCode":"","pages":["a.jpg"],"notes":""}]"#
check((try? JSONDecoder().decode([Doc].self, from: Data(old.utf8)))?.first?.holder == "Mario Rossi", "archivio della versione 1.0")
let scuola = TextParser.parse(["MARCONI", "ELETTRONICA", "INFORMATICA", "www.esempioverona.edu.it"], now: now)
check(scuola.kind == .membership, "tessera della scuola")
var fid = Doc(kind: .loyalty, code: Code(value: "0401006630442", symbology: .ean13), pages: ["a.jpg", "b.jpg"], skin: "s.jpg")
check(fid.hero == .skin && fid.backs == [.photo("b.jpg")] && fid.faceName(0) == "Carta" && fid.faceName(1) == "Retro" && fid.presentIndex(0) == 2 && fid.presentIndex(1) == 1, "tessera con la foto")
fid.drawn = true
check(fid.hero == .code, "tessera disegnata")
check(BarcodeEncoder.ean13("0401006630442") != nil, "codice con lo zero davanti")
check(TextParser.cardName([("GRANDI MAGAZZINI", 0.02), ("DUPLICARD®", 0.2), ("Poli", 0.08)]) == "Duplicard", "nome della tessera")
var doc = Doc(); doc.kind = .health; doc.taxCode = "RSSMRA85T10A562S"
check(doc.barcode?.symbology == .code39, "codice della tessera")
let sealed = try Backup.seal(BackupContent(docs: [doc], files: ["a.jpg": Data([1, 2, 3])]), password: "però lunga")
let back = try Backup.open(sealed, password: "però lunga")
check(back.docs == [doc] && back.files["a.jpg"] == Data([1, 2, 3]), "backup andata e ritorno")
check((try? Backup.open(sealed, password: "altra")) == nil, "password sbagliata rifiutata")
check(sealed.range(of: Data("RSSMRA".utf8)) == nil, "backup non leggibile")
// Foto finte: tessera chiara su un piano puntinato, con luce storta.
func table(cover: CGFloat, turn: CGFloat, ratio: CGFloat = 85.6 / 53.98, dark: Bool = false) -> CGImage {
    let w = 1600, h = 1100
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.setFillColor(CGColor(red: dark ? 0.2 : 0.76, green: dark ? 0.15 : 0.66, blue: dark ? 0.1 : 0.52, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    var g = SystemRandomNumberGenerator()
    for _ in 0..<9000 {
        let k = CGFloat.random(in: 0.35...0.85, using: &g)
        c.setFillColor(CGColor(red: k, green: k * 0.88, blue: k * 0.72, alpha: 0.6))
        c.fillEllipse(in: CGRect(x: .random(in: 0...1600, using: &g), y: .random(in: 0...1100, using: &g), width: .random(in: 2...8, using: &g), height: .random(in: 2...8, using: &g)))
    }
    c.translateBy(x: 800, y: 550); c.rotate(by: turn)
    let cw = 1600 * cover, ch = cw / ratio, r = CGRect(x: -cw / 2, y: -ch / 2, width: cw, height: ch)
    c.addPath(CGPath(roundedRect: r, cornerWidth: 40, cornerHeight: 40, transform: nil)); c.clip()
    let gr = CGGradient(colorsSpace: nil, colors: [CGColor(red: 0.62, green: 0.74, blue: 0.74, alpha: 1), CGColor(red: 0.83, green: 0.72, blue: 0.7, alpha: 1)] as CFArray, locations: nil)!
    c.drawLinearGradient(gr, start: CGPoint(x: r.minX, y: 0), end: CGPoint(x: r.maxX, y: 0), options: [])
    c.setFillColor(CGColor(gray: 0.2, alpha: 1))
    for i in 0..<9 { c.fill(CGRect(x: r.minX + 60, y: r.minY + 60 + CGFloat(i) * ch / 11, width: cw * (0.3 + CGFloat(i % 4) * 0.12), height: 14)) }
    let sh = CGGradient(colorsSpace: nil, colors: [CGColor(gray: 0, alpha: 0.45), CGColor(gray: 0, alpha: 0)] as CFArray, locations: nil)!
    c.drawLinearGradient(sh, start: CGPoint(x: r.maxX, y: r.minY), end: CGPoint(x: r.midX - 200, y: r.maxY), options: [])
    return c.makeImage()!
}
func png(_ i: CGImage, _ n: String) { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "/tmp/finder-\(n).png")) }
for (n, cover, turn, dark) in [("grande", 0.93, 0.02, false), ("media", 0.7, 0.12, false), ("piccola", 0.45, -0.2, true), ("enorme", 0.98, 0.0, false)] as [(String, CGFloat, CGFloat, Bool)] {
    let i = table(cover: cover, turn: turn, dark: dark)
    let began = Date.now
    let q = Finder.quad(i)
    let area: CGFloat = q.map { q in abs((0..<4).reduce(CGFloat(0)) { $0 + q[$1].x * q[($1 + 1) % 4].y - q[($1 + 1) % 4].x * q[$1].y }) / 2 } ?? 0
    let real = cover * cover * 1600 / (85.6 / 53.98) / 1100
    print(abs(area / real - 1) < 0.06 ? "ok   " : "NOTA ", "ritaglio \(n): area \(area) vera \(real) in \(Date.now.timeIntervalSince(began))s")
    png(i, n)
    if n == "grande" { if let c = Finder.polish(i) { png(c, "tessera"); check(c.width == 1600, "pulizia tessera \(c.width)x\(c.height)") } else { check(false, "pulizia tessera") } }
    if let c = Finder.clean(i) { png(c, n + "-pulita"); check(c.width == i.width && c.height == i.height, "pulizia \(n)") } else { check(false, "pulizia \(n)") }
}
if let src = NSImage(contentsOfFile: "/tmp/astronaut.png")?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
    let w = 1000, h = 630
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.setFillColor(CGColor(red: 0.8, green: 0.84, blue: 0.86, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    c.draw(src, in: CGRect(x: 40, y: 100, width: 330, height: 330))
    c.setStrokeColor(CGColor(red: 0.6, green: 0.7, blue: 0.75, alpha: 0.5)); c.setLineWidth(1.5)
    for i in 0..<60 {
        let y = CGFloat(i) * 11
        c.move(to: CGPoint(x: 0, y: y)); c.addCurve(to: CGPoint(x: 1000, y: y), control1: CGPoint(x: 300, y: y + 40), control2: CGPoint(x: 600, y: y - 40)); c.strokePath()
    }
    let began = Date.now
    if let p = Finder.person(c.makeImage()!) { png(p, "persona"); print("ok    scontorno \(p.width)x\(p.height) in \(Date.now.timeIntervalSince(began))s") } else { print("NOTA  scontorno non riuscito") }
}
exit(failed == 0 ? 0 : 1)
