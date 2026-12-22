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

    static func findDocument(_ img: UIImage) async -> Quad? {
        await Task.detached(priority: .userInitiated) { () -> Quad? in
            guard let cg = img.cgImage else { return nil }
            let r = VNDetectDocumentSegmentationRequest()
            try? VNImageRequestHandler(cgImage: cg).perform([r])
            guard let o = r.results?.first, o.confidence > 0.7 else { return nil }
            let corners: [CGPoint] = [o.topLeft, o.topRight, o.bottomRight, o.bottomLeft]
            let q: Quad = corners.map { (c: CGPoint) -> CGPoint in CGPoint(x: c.x, y: 1 - c.y) }
            var area: CGFloat = 0
            for i in 0..<4 {
                let a: CGPoint = q[i], b: CGPoint = q[(i + 1) % 4]
                area += a.x * b.y
                area -= b.x * a.y
            }
            let half: CGFloat = abs(area) / 2
            return half > 0.08 && half < 0.96 ? q : nil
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
        return UIImage(cgImage: r)
    }

    struct Reading: Sendable { var lines: [String] = []; var codes: [Code] = [] }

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
                if let c = o.topCandidates(1).first { out.lines.append(c.string) }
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
