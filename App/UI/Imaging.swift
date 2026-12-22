import CoreImage.CIFilterBuiltins
import SwiftUI
import Vision

struct CodeView: View {
    let code: Code
    var body: some View {
        if let img = CodeImage.make(code) {
            if code.symbology.is2D {
                Image(uiImage: img).interpolation(.none).resizable().scaledToFit()
            } else {
                Image(uiImage: img).interpolation(.none).resizable()
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "barcode").font(.largeTitle)
                Text("Questo formato non si può ridisegnare: mostra la foto.").font(.footnote).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

enum CodeImage {
    static func make(_ code: Code) -> UIImage? {
        if let m = BarcodeEncoder.modules(for: code) {
            let quiet = 11, fmt = UIGraphicsImageRendererFormat()
            fmt.scale = 1
            return UIGraphicsImageRenderer(size: CGSize(width: m.count + quiet * 2, height: 1), format: fmt).image { c in
                UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: m.count + quiet * 2, height: 1))
                UIColor.black.setFill()
                for (i, b) in m.enumerated() where b { c.fill(CGRect(x: i + quiet, y: 0, width: 1, height: 1)) }
            }
        }
        let data = Data(code.value.utf8)
        let out: CIImage?
        switch code.symbology {
        case .qr: let f = CIFilter.qrCodeGenerator(); f.message = data; f.correctionLevel = "M"; out = f.outputImage
        case .code128: let f = CIFilter.code128BarcodeGenerator(); f.message = data; f.quietSpace = 0; f.barcodeHeight = 32; out = f.outputImage
        case .pdf417: let f = CIFilter.pdf417BarcodeGenerator(); f.message = data; out = f.outputImage
        case .aztec: let f = CIFilter.aztecCodeGenerator(); f.message = data; out = f.outputImage
        default: out = nil
        }
        guard let out, let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

enum Imaging {
    static let fullQuad: Quad = [.init(x: 0, y: 0), .init(x: 1, y: 0), .init(x: 1, y: 1), .init(x: 0, y: 1)]

    static func upright(_ img: UIImage, limit: CGFloat = 2600) -> UIImage {
        let px = CGSize(width: img.size.width * img.scale, height: img.size.height * img.scale)
        let k = min(1, limit / max(px.width, px.height))
        let size = CGSize(width: (px.width * k).rounded(), height: (px.height * k).rounded())
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: size, format: f).image { c in
            UIColor.white.setFill(); c.fill(CGRect(origin: .zero, size: size))
            img.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static func rotated(_ img: UIImage) -> UIImage {
        guard let cg = img.cgImage else { return img }
        return upright(UIImage(cgImage: cg, scale: 1, orientation: .right))
    }

    static func findDocument(_ img: UIImage) async -> Quad? {
        await Task.detached(priority: .userInitiated) { () -> Quad? in img.cgImage.flatMap(Finder.quad) }.value
    }

    static func crop(_ img: UIImage, _ q: Quad) -> UIImage {
        guard let cg = img.cgImage else { return img }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let f = CIFilter.perspectiveCorrection()
        f.inputImage = CIImage(cgImage: cg)
        func p(_ i: Int) -> CGPoint { CGPoint(x: q[i].x * w, y: (1 - q[i].y) * h) }
        f.topLeft = p(0); f.topRight = p(1); f.bottomRight = p(2); f.bottomLeft = p(3)
        guard let o = f.outputImage, o.extent.width > 40, o.extent.height > 40,
              let r = CIContext().createCGImage(o, from: o.extent) else { return img }
        return exact(UIImage(cgImage: r))
    }

    /// Le tessere hanno tutte la stessa misura: se ci siamo quasi, la rendiamo perfetta.
    private static func exact(_ img: UIImage) -> UIImage {
        let wide = img.size.width > img.size.height
        let long = max(img.size.width, img.size.height), short = min(img.size.width, img.size.height)
        guard abs(long / short / CardMetrics.ratio - 1) < 0.1 else { return img }
        let l: CGFloat = long.rounded(), sh: CGFloat = (long / CardMetrics.ratio).rounded()
        let size = wide ? CGSize(width: l, height: sh) : CGSize(width: sh, height: l)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// Una tessera uscita in verticale viene girata dal verso in cui il testo si legge meglio.
    static func straighten(_ img: UIImage) async -> UIImage {
        guard img.size.height > img.size.width, abs(img.size.height / img.size.width / CardMetrics.ratio - 1) < 0.1 else { return img }
        let right = rotated(img), left = rotated(rotated(right))
        let a = await read(right), b = await read(left)
        return b.trust > a.trust ? left : right
    }

    /// Toglie ombre e luce irregolare e rende più nitido, senza cambiare quello che c'è scritto o stampato.
    static func clean(_ img: UIImage) async -> UIImage {
        await Task.detached(priority: .userInitiated) { () -> UIImage in img.cgImage.flatMap(Finder.clean).map { UIImage(cgImage: $0) } ?? img }.value
    }

    static func tone(_ img: UIImage) async -> [UInt32] {
        await Task.detached(priority: .userInitiated) { () -> [UInt32] in img.cgImage.map(tint) ?? [] }.value
    }

    struct Look: Sendable { var portrait: UIImage?; var tint: [UInt32] = []; var skin: UIImage? }

    /// Tutto quello che serve alla carta digitale, preso dalla prima foto: viso, colori e fronte ripulito.
    static func derive(_ img: UIImage, kind: Kind) async -> Look {
        var hide: [CGRect] = []
        if kind == .payment {
            // Numero, scadenza e codici non devono vedersi sulla carta.
            for l in await read(img).found where l.text.filter(\.isNumber).count >= 3 { hide.append(l.box) }
        }
        let boxes = hide
        return await Task.detached(priority: .userInitiated) { () -> Look in
            guard let cg = img.cgImage else { return Look() }
            var out = Look()
            if kind.wearsPhoto, let s = Finder.polish(cg, hide: boxes) {
                out.skin = UIImage(cgImage: s)
                out.tint = tint(s)
            } else { out.tint = tint(cg) }
            if kind.hasFace { out.portrait = Finder.person(cg).map { UIImage(cgImage: $0) } }
            return out
        }.value
    }

    /// La tinta più presente nel documento, portata a toni su cui il bianco si legge.
    private static func tint(_ cg: CGImage) -> [UInt32] {
        let n = 32
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = px.withUnsafeMutableBytes { p in
            guard let c = CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.interpolationQuality = .medium
            c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return [] }
        var weight = [CGFloat](repeating: 0, count: 24), sats = weight
        for i in 0..<(n * n) {
            let c = UIColor(red: CGFloat(px[i * 4]) / 255, green: CGFloat(px[i * 4 + 1]) / 255, blue: CGFloat(px[i * 4 + 2]) / 255, alpha: 1)
            var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, al: CGFloat = 0
            c.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &al)
            guard bri > 0.15 else { continue }
            let k = min(23, Int(hue * 24)), v: CGFloat = sat * bri
            weight[k] += v; sats[k] += v * sat
        }
        guard let k = weight.indices.max(by: { weight[$0] < weight[$1] }) else { return [] }
        if weight[k] < 6 { return [0x5A6270, 0x2A2F39] }  // documento grigio: grafite
        let hue = (CGFloat(k) + 0.5) / 24, sat = min(0.72, max(0.42, sats[k] / weight[k] * 1.5))
        func hex(_ s: CGFloat, _ b: CGFloat) -> UInt32 {
            var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0, a: CGFloat = 0
            UIColor(hue: hue, saturation: s, brightness: b, alpha: 1).getRed(&r, green: &g, blue: &bl, alpha: &a)
            let ri = UInt32(max(0, min(255, r * 255))), gi = UInt32(max(0, min(255, g * 255))), bi = UInt32(max(0, min(255, bl * 255)))
            return ri << 16 | gi << 8 | bi
        }
        // Gialli e verdi sembrano più chiari: li scurisco.
        let bright: CGFloat = (0.1...0.5).contains(hue) ? 0.55 : 0.66
        return [hex(sat, bright), hex(min(0.85, sat + 0.12), bright * 0.46)]
    }

    struct Reading: Sendable {
        struct Line: Sendable { var text: String; var box: CGRect }  // box 0...1, origine in alto a sinistra
        var found: [Line] = []
        var codes: [Code] = []
        var trust: Float = 0
        var lines: [String] { found.map(\.text) }
    }

    static func read(_ img: UIImage) async -> Reading {
        await Task.detached(priority: .userInitiated) { () -> Reading in
            guard let cg = img.cgImage else { return Reading() }
            let t = VNRecognizeTextRequest()
            t.recognitionLevel = .accurate
            t.usesLanguageCorrection = false
            t.recognitionLanguages = ["it-IT", "en-US"]
            let b = VNDetectBarcodesRequest()
            let h = VNImageRequestHandler(cgImage: cg)
            try? h.perform([t]); try? h.perform([b])
            var out = Reading()
            for o in t.results ?? [] {
                guard let c = o.topCandidates(1).first else { continue }
                let b = o.boundingBox
                out.found.append(.init(text: c.string, box: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)))
                // Il testo dritto sta in riquadri larghi: vale di più.
                if b.width * CGFloat(cg.width) > b.height * CGFloat(cg.height) { out.trust += c.confidence * Float(c.string.count) }
            }
            for o in b.results ?? [] {
                if let v = o.payloadStringValue { out.codes.append(Code(value: v, symbology: Symbology(o.symbology), gs1: o.isGS1DataCarrier ? true : nil)) }
            }
            return out
        }.value
    }
}

extension Symbology {
    init(_ v: VNBarcodeSymbology) {
        switch v {
        case .qr: self = .qr
        case .code128: self = .code128
        case .code39, .code39Checksum, .code39FullASCII, .code39FullASCIIChecksum: self = .code39
        case .ean13: self = .ean13
        case .ean8: self = .ean8
        case .itf14, .i2of5, .i2of5Checksum: self = .itf
        case .pdf417: self = .pdf417
        case .aztec: self = .aztec
        default: self = .other
        }
    }
}

/// Fotocopia: fronte e retro su un foglio A4, con dicitura facoltativa.
enum Photocopy {
    static let page = CGRect(x: 0, y: 0, width: 595, height: 842)

    typealias Placed = (UIImage, CGRect)

    static func layout(_ images: [UIImage]) -> [[Placed]] {
        var sheets: [[Placed]] = []
        let cards = images.allSatisfy { $0.size.width > $0.size.height }
        guard cards else {
            for img in images {
                let box = page.insetBy(dx: 36, dy: 36)
                let k: CGFloat = min(box.width / img.size.width, box.height / img.size.height)
                let w: CGFloat = img.size.width * k, h: CGFloat = img.size.height * k
                sheets.append([(img, CGRect(x: page.midX - w / 2, y: page.midY - h / 2, width: w, height: h))])
            }
            return sheets
        }
        let gap: CGFloat = 48
        var i = 0
        while i < images.count {
            let pair = Array(images[i..<min(i + 2, images.count)])
            var sizes: [CGSize] = []
            var total: CGFloat = CGFloat(pair.count - 1) * gap
            for img in pair {
                let shape: CGFloat = img.size.height / img.size.width
                let h: CGFloat = min(330, 364 * shape)  // una volta e mezza la tessera vera
                sizes.append(CGSize(width: h / shape, height: h))
                total += h
            }
            var y: CGFloat = (page.height - total) / 2
            var sheet: [Placed] = []
            for (n, img) in pair.enumerated() {
                let s = sizes[n]
                sheet.append((img, CGRect(x: page.midX - s.width / 2, y: y, width: s.width, height: s.height)))
                y += s.height + gap
            }
            sheets.append(sheet)
            i += 2
        }
        return sheets
    }

    static func draw(_ items: [(UIImage, CGRect)], note: String) {
        for (img, r) in items {
            guard let ctx = UIGraphicsGetCurrentContext() else { return }
            ctx.saveGState()
            UIBezierPath(roundedRect: r, cornerRadius: r.width > r.height ? 14 : 0).addClip()
            img.draw(in: r)
            if !note.isEmpty {
                let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15, weight: .bold), .foregroundColor: UIColor.black.withAlphaComponent(0.42)]
                let s = note as NSString, size = s.size(withAttributes: a)
                ctx.translateBy(x: r.midX, y: r.midY); ctx.rotate(by: -0.42)
                for row in -4...4 {
                    var x = -r.width
                    while x < r.width { s.draw(at: CGPoint(x: x + CGFloat(row & 1) * 40, y: CGFloat(row) * 62), withAttributes: a); x += size.width + 50 }
                }
            }
            ctx.restoreGState()
        }
    }

    static func preview(_ images: [UIImage], note: String) -> UIImage {
        UIGraphicsImageRenderer(size: page.size).image { c in
            UIColor.white.setFill(); c.fill(page)
            if let first = layout(images).first { draw(first, note: note) }
        }
    }

    static func pdf(_ images: [UIImage], note: String) -> Data {
        UIGraphicsPDFRenderer(bounds: page).pdfData { c in
            for items in layout(images) { c.beginPage(); draw(items, note: note) }
        }
    }
}
