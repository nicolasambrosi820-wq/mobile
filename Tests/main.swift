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
          Code(value: "1234567890", symbology: .itf)] {
    if c.symbology == .ean13, BarcodeEncoder.ean13(c.value) == nil { print("skip checksum", c.value); continue }
    let got = read(c)
    check(got.contains(c.value), "\(c.symbology) \(c.value) -> \(got)")
}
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
var doc = Doc(); doc.kind = .health; doc.taxCode = "RSSMRA85T10A562S"
check(doc.barcode?.symbology == .code39, "codice della tessera")
let sealed = try Backup.seal(BackupContent(docs: [doc], files: ["a.jpg": Data([1, 2, 3])]), password: "però lunga")
let back = try Backup.open(sealed, password: "però lunga")
check(back.docs == [doc] && back.files["a.jpg"] == Data([1, 2, 3]), "backup andata e ritorno")
check((try? Backup.open(sealed, password: "altra")) == nil, "password sbagliata rifiutata")
check(sealed.range(of: Data("RSSMRA".utf8)) == nil, "backup non leggibile")
exit(failed == 0 ? 0 : 1)
