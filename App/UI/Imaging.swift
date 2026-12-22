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
            let quiet = 10, fmt = UIGraphicsImageRendererFormat()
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
        case .code128: let f = CIFilter.code128BarcodeGenerator(); f.message = data; f.quietSpace = 10; f.barcodeHeight = 1; out = f.outputImage
        case .pdf417: let f = CIFilter.pdf417BarcodeGenerator(); f.message = data; out = f.outputImage
        case .aztec: let f = CIFilter.aztecCodeGenerator(); f.message = data; out = f.outputImage
        default: out = nil
        }
        guard let out, let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Angoli normalizzati (0...1, origine in alto a sinistra): alto-sx, alto-dx, basso-dx, basso-sx.
typealias Quad = [CGPoint]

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

    /// Proporzioni reali del quadrilatero (lato lungo / lato corto).
    private static func ratio(_ q: Quad, _ size: CGSize) -> CGFloat {
        func side(_ i: Int, _ j: Int) -> CGFloat {
            let dx: CGFloat = (q[i].x - q[j].x) * size.width
            let dy: CGFloat = (q[i].y - q[j].y) * size.height
            return (dx * dx + dy * dy).squareRoot()
        }
        let w: CGFloat = (side(0, 1) + side(3, 2)) / 2
        let h: CGFloat = (side(0, 3) + side(1, 2)) / 2
        guard min(w, h) > 1 else { return 0 }
        return max(w, h) / min(w, h)
    }

    private static func area(_ q: Quad) -> CGFloat {
        var sum: CGFloat = 0
        for i in 0..<4 {
            let a: CGPoint = q[i], b: CGPoint = q[(i + 1) % 4]
            sum += a.x * b.y
            sum -= b.x * a.y
        }
        return abs(sum) / 2
    }

    /// Cerca il documento con due metodi e sceglie quello che somiglia di più a una tessera vera.
    static func findDocument(_ img: UIImage) async -> Quad? {
        await Task.detached(priority: .userInitiated) { () -> Quad? in
            guard let cg = img.cgImage else { return nil }
            let size = CGSize(width: cg.width, height: cg.height)
            var found: [(quad: Quad, trust: CGFloat)] = []
            func add(_ o: VNRectangleObservation, _ trust: CGFloat) {
                let corners: [CGPoint] = [o.topLeft, o.topRight, o.bottomRight, o.bottomLeft]
                found.append((corners.map { (c: CGPoint) -> CGPoint in CGPoint(x: c.x, y: 1 - c.y) }, trust))
            }
            let seg = VNDetectDocumentSegmentationRequest()
            try? VNImageRequestHandler(cgImage: cg).perform([seg])
            for o in seg.results ?? [] where o.confidence > 0.5 { add(o, 0.25) }

            var inputs: [CIImage] = [CIImage(cgImage: cg)]
            let strong = CIFilter.colorControls()
            strong.inputImage = inputs[0]; strong.contrast = 1.7; strong.saturation = 0
            if let o = strong.outputImage { inputs.append(o) }
            for input in inputs {
                let r = VNDetectRectanglesRequest()
                r.minimumAspectRatio = 0.5; r.maximumAspectRatio = 1
                r.minimumSize = 0.35; r.quadratureTolerance = 22
                r.minimumConfidence = 0.5; r.maximumObservations = 6
                try? VNImageRequestHandler(ciImage: input).perform([r])
                for o in r.results ?? [] { add(o, 0) }
            }
            var best: Quad?
            var top: CGFloat = 0
            for (q, trust) in found {
                let a = area(q)
                guard a > 0.08, a < 0.985 else { continue }
                let off: CGFloat = abs(ratio(q, size) / CardMetrics.ratio - 1)
                let card: CGFloat = off < 0.12 ? 1 : 0
                let score: CGFloat = card + trust + a
                // Senza forma da tessera ci fidiamo solo del riconoscimento di fogli.
                if card == 0 && trust == 0 { continue }
                if score > top { top = score; best = q }
            }
            guard let best else { return nil }
            // Un filo verso l'interno, così non resta il bordo del tavolo.
            let cx: CGFloat = best.reduce(0) { $0 + $1.x } / 4
            let cy: CGFloat = best.reduce(0) { $0 + $1.y } / 4
            return best.map { (p: CGPoint) -> CGPoint in CGPoint(x: cx + (p.x - cx) * 0.992, y: cy + (p.y - cy) * 0.992) }
        }.value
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
        await Task.detached(priority: .userInitiated) { () -> UIImage in cleanNow(img) }.value
    }

    private static func cleanNow(_ img: UIImage) -> UIImage {
        guard let cg = img.cgImage else { return img }
        let w = cg.width, h = cg.height
        let space = CGColorSpaceCreateDeviceRGB(), info = CGImageAlphaInfo.noneSkipLast.rawValue
        guard w > 32, h > 32, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info),
              let raw = ctx.data else { return img }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = raw.bindMemory(to: UInt8.self, capacity: w * h * 4)

        // Mappa della luce, piccola e molto sfumata.
        let gw = 24, gh = max(8, 24 * h / w)
        var light = [Float](repeating: 0, count: gw * gh)
        var histogram = [Int](repeating: 0, count: 256)
        for gy in 0..<gh {
            for gx in 0..<gw {
                var sum = 0, n = 0
                let y0 = gy * h / gh, y1 = (gy + 1) * h / gh, x0 = gx * w / gw, x1 = (gx + 1) * w / gw
                for y in stride(from: y0, to: y1, by: 4) {
                    for x in stride(from: x0, to: x1, by: 4) {
                        let i = (y * w + x) * 4
                        let l = (Int(px[i]) * 3 + Int(px[i + 1]) * 6 + Int(px[i + 2])) / 10
                        histogram[l] += 1
                        sum += l; n += 1
                    }
                }
                light[gy * gw + gx] = n > 0 ? Float(sum) / Float(n) : 128
            }
        }
        for _ in 0..<10 {
            var next = light
            for y in 0..<gh {
                for x in 0..<gw {
                    var s: Float = 0, n: Float = 0
                    for dy in -1...1 {
                        for dx in -1...1 where x + dx >= 0 && x + dx < gw && y + dy >= 0 && y + dy < gh {
                            s += light[(y + dy) * gw + x + dx]; n += 1
                        }
                    }
                    next[y * gw + x] = s / n
                }
            }
            light = next
        }
        let mean: Float = light.reduce(0, +) / Float(light.count)
        let gain: [Float] = light.map { (l: Float) -> Float in min(1.35, max(0.85, (mean / max(l, 1)).squareRoot())) }

        // Punto di nero e di bianco, con prudenza.
        let total = histogram.reduce(0, +)
        var lo = 0, hi = 255, acc = 0
        while lo < 60 { acc += histogram[lo]; if acc > total / 200 { break }; lo += 1 }
        acc = 0
        while hi > 170 { acc += histogram[hi]; if acc > total / 60 { break }; hi -= 1 }
        let black = Float(lo) * 0.7, stretch: Float = min(1.3, 246 / max(1, Float(hi) - black))

        for y in 0..<h {
            let fy: Float = max(0, min(Float(gh - 1), (Float(y) + 0.5) * Float(gh) / Float(h) - 0.5))
            let y0 = Int(fy), y1 = min(gh - 1, y0 + 1), ty = fy - Float(y0)
            for x in 0..<w {
                let fx: Float = max(0, min(Float(gw - 1), (Float(x) + 0.5) * Float(gw) / Float(w) - 0.5))
                let x0 = Int(fx), x1 = min(gw - 1, x0 + 1), tx = fx - Float(x0)
                let up: Float = gain[y0 * gw + x0] * (1 - tx) + gain[y0 * gw + x1] * tx
                let dn: Float = gain[y1 * gw + x0] * (1 - tx) + gain[y1 * gw + x1] * tx
                let k: Float = (up * (1 - ty) + dn * ty) * stretch
                let i = (y * w + x) * 4
                for c in 0..<3 {
                    let v: Float = (Float(px[i + c]) - black) * k
                    px[i + c] = UInt8(max(0, min(255, v)))
                }
            }
        }
        guard let flat = ctx.makeImage() else { return img }
        let f = CIFilter.unsharpMask()
        f.inputImage = CIImage(cgImage: flat); f.radius = 1.8; f.intensity = 0.45
        guard let o = f.outputImage, let out = CIContext().createCGImage(o, from: CGRect(x: 0, y: 0, width: w, height: h)) else { return UIImage(cgImage: flat) }
        return UIImage(cgImage: out)
    }

    /// Viso e colori per la carta digitale, presi dalla prima foto.
    static func derive(_ img: UIImage) async -> (portrait: UIImage?, tint: [UInt32]) {
        await Task.detached(priority: .userInitiated) { () -> (portrait: UIImage?, tint: [UInt32]) in
            guard let cg = img.cgImage else { return (nil, []) }
            return (face(cg), tint(cg))
        }.value
    }

    private static func face(_ cg: CGImage) -> UIImage? {
        let r = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([r])
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        guard let big = r.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }), big.boundingBox.height * h > 60 else { return nil }
        let b = big.boundingBox
        let fh: CGFloat = b.height * h * 1.75, fw: CGFloat = fh * 0.8
        let cx: CGFloat = b.midX * w, cy: CGFloat = (1 - b.midY) * h - b.height * h * 0.06
        let rect = CGRect(x: cx - fw / 2, y: cy - fh / 2, width: fw, height: fh).intersection(CGRect(x: 0, y: 0, width: w, height: h))
        return cg.cropping(to: rect).map { upright(UIImage(cgImage: $0), limit: 600) }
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
                if let v = o.payloadStringValue { out.codes.append(Code(value: v, symbology: Symbology(o.symbology))) }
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
