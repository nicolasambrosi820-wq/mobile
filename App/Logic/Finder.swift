import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// Angoli normalizzati (0...1, origine in alto a sinistra): alto-sx, alto-dx, basso-dx, basso-sx.
typealias Quad = [CGPoint]

/// Trova la tessera in una foto e ne pulisce la luce.
enum Finder {
    static let cardRatio: CGFloat = 85.6 / 53.98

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

    /// Una tessera fotografata resta quasi un rettangolo: angoli troppo storti o strisce lunghe sono errori.
    private static func sane(_ q: Quad, _ size: CGSize) -> Bool {
        guard ratio(q, size) < 1.9 else { return false }
        for i in 0..<4 {
            let p: CGPoint = q[i], a: CGPoint = q[(i + 3) % 4], b: CGPoint = q[(i + 1) % 4]
            let ux: CGFloat = (a.x - p.x) * size.width, uy: CGFloat = (a.y - p.y) * size.height
            let vx: CGFloat = (b.x - p.x) * size.width, vy: CGFloat = (b.y - p.y) * size.height
            let len: CGFloat = (ux * ux + uy * uy).squareRoot() * (vx * vx + vy * vy).squareRoot()
            guard len > 1, abs(ux * vx + uy * vy) / len < 0.34 else { return false }  // tra 70 e 110 gradi
        }
        return true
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
    static func quad(_ cg: CGImage) -> Quad? {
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
                guard a > 0.08, a < 0.985, sane(q, size) else { continue }
                let off: CGFloat = abs(ratio(q, size) / cardRatio - 1)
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
    }

    static func clean(_ cg: CGImage) -> CGImage? {
        let w = cg.width, h = cg.height
        let space = CGColorSpaceCreateDeviceRGB(), info = CGImageAlphaInfo.noneSkipLast.rawValue
        guard w > 32, h > 32, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info),
              let raw = ctx.data else { return nil }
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
        guard let flat = ctx.makeImage() else { return nil }
        let f = CIFilter.unsharpMask()
        f.inputImage = CIImage(cgImage: flat); f.radius = 1.8; f.intensity = 0.45
        guard let o = f.outputImage, let out = CIContext().createCGImage(o, from: CGRect(x: 0, y: 0, width: w, height: h)) else { return flat }
        return out
    }

    // MARK: tessera come nuova

    /// Pulisce il fronte di una tessera. "hide" sono i riquadri da coprire (0...1, dall'alto a sinistra).
    static func polish(_ cg: CGImage, hide: [CGRect] = []) -> CGImage? {
        let long = max(cg.width, cg.height), short = min(cg.width, cg.height)
        guard short > 100, cg.width > cg.height, abs(CGFloat(long) / CGFloat(short) / cardRatio - 1) < 0.16 else { return nil }
        let w = 1600, h = 1009
        guard let ctx = bitmap(w, h) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let raw = ctx.data else { return nil }
        let px = raw.bindMemory(to: UInt8.self, capacity: w * h * 4)
        for r in hide {
            let pad: CGFloat = r.height * 0.28
            cover_box(px, Int32(w), Int32(h), Int32((r.minX - pad * 0.5) * CGFloat(w)), Int32((r.minY - pad) * CGFloat(h)),
                      Int32((r.width + pad) * CGFloat(w)), Int32((r.height + pad * 2) * CGFloat(h)))
        }
        guard polish_card(px, Int32(w), Int32(h)) == 0 else { return nil }
        return ctx.makeImage()
    }

    // MARK: persona scontornata

    private static func bitmap(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Maschera (0...1) riportata alla misura w x h.
    private static func grid(_ b: CVPixelBuffer, _ w: Int, _ h: Int) -> [Float] {
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(b) else { return [] }
        let bw = CVPixelBufferGetWidth(b), bh = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        let isFloat = CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_OneComponent32Float
        func at(_ x: Int, _ y: Int) -> Float {
            let line = base + y * row
            if isFloat { return line.assumingMemoryBound(to: Float.self)[x] }
            return Float(line.assumingMemoryBound(to: UInt8.self)[x]) / 255
        }
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let fy: Float = max(0, min(Float(bh - 1), (Float(y) + 0.5) * Float(bh) / Float(h) - 0.5))
            let y0 = Int(fy), y1 = min(bh - 1, y0 + 1), ty: Float = fy - Float(y0)
            for x in 0..<w {
                let fx: Float = max(0, min(Float(bw - 1), (Float(x) + 0.5) * Float(bw) / Float(w) - 0.5))
                let x0 = Int(fx), x1 = min(bw - 1, x0 + 1), tx: Float = fx - Float(x0)
                let up: Float = at(x0, y0) * (1 - tx) + at(x1, y0) * tx
                let dn: Float = at(x0, y1) * (1 - tx) + at(x1, y1) * tx
                out[y * w + x] = up * (1 - ty) + dn * ty
            }
        }
        return out
    }

    /// Passata orizzontale e verticale: minimo (stringe il bordo) o media (lo ammorbidisce).
    private static func pass(_ a: [Float], _ w: Int, _ h: Int, _ r: Int, erode: Bool) -> [Float] {
        guard r > 0 else { return a }
        var src = a
        for vertical in [false, true] {
            var dst = src
            for y in 0..<h {
                for x in 0..<w {
                    var v: Float = erode ? 1 : 0
                    for d in -r...r {
                        let xx = vertical ? x : min(w - 1, max(0, x + d)), yy = vertical ? min(h - 1, max(0, y + d)) : y
                        let s = src[yy * w + xx]
                        if erode { v = min(v, s) } else { v += s }
                    }
                    dst[y * w + x] = erode ? v : v / Float(2 * r + 1)
                }
            }
            src = dst
        }
        return src
    }

    /// La persona della foto tessera: senza sfondo, in bianco e nero, con il contrasto sistemato.
    static func person(_ cg: CGImage) -> CGImage? {
        let faces = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([faces])
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        guard let big = faces.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width })?.boundingBox, big.height * H > 50 else { return nil }
        let face = CGRect(x: big.minX * W, y: (1 - big.maxY) * H, width: big.width * W, height: big.height * H)
        let side = max(face.width, face.height)
        let area = CGRect(x: face.midX - side * 1.05, y: face.midY - side * 1.12, width: side * 2.1, height: side * 2.24)
            .intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
        guard let part = cg.cropping(to: area) else { return nil }
        let k: CGFloat = 1000 / area.height
        let w = Int(area.width * k), h = 1000
        guard w > 50, let ctx = bitmap(w, h) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let img = ctx.makeImage() else { return nil }
        let fx = Int((face.midX - area.minX) * k), fy = Int((face.midY - area.minY) * k), fr = Int(side * k * 0.25)

        var masks: [[Float]] = []
        let handler = VNImageRequestHandler(cgImage: img)
        let subject = VNGenerateForegroundInstanceMaskRequest()
        if (try? handler.perform([subject])) != nil, let o = subject.results?.first {
            // Solo il soggetto che contiene il viso, non scritte o stemmi.
            let m = o.instanceMask
            CVPixelBufferLockBaseAddress(m, .readOnly)
            var label = 0
            if let base = CVPixelBufferGetBaseAddress(m) {
                let mx = min(CVPixelBufferGetWidth(m) - 1, max(0, fx * CVPixelBufferGetWidth(m) / w))
                let my = min(CVPixelBufferGetHeight(m) - 1, max(0, fy * CVPixelBufferGetHeight(m) / h))
                label = Int((base + my * CVPixelBufferGetBytesPerRow(m)).assumingMemoryBound(to: UInt8.self)[mx])
            }
            CVPixelBufferUnlockBaseAddress(m, .readOnly)
            if label > 0, let b = try? o.generateScaledMaskForImage(forInstances: IndexSet(integer: label), from: handler) { masks.append(grid(b, w, h)) }
        }
        let people = VNGeneratePersonSegmentationRequest()
        people.qualityLevel = .accurate
        people.outputPixelFormat = kCVPixelFormatType_OneComponent8
        if (try? handler.perform([people])) != nil, let b = people.results?.first?.pixelBuffer { masks.append(grid(b, w, h)) }

        func mean(_ m: [Float], _ xs: Range<Int>, _ ys: Range<Int>) -> Float {
            var s: Float = 0, n: Float = 0
            for y in ys.clamped(to: 0..<h) { for x in xs.clamped(to: 0..<w) { s += m[y * w + x]; n += 1 } }
            return n > 0 ? s / n : 0
        }
        func score(_ m: [Float]) -> Float {
            let inside = mean(m, (fx - fr)..<(fx + fr), (fy - fr)..<(fy + fr))
            let corners = mean(m, 0..<(w / 8), 0..<(h / 6)) + mean(m, (w - w / 8)..<w, 0..<(h / 6))
            return inside - corners
        }
        guard let best = masks.filter({ $0.count == w * h }).max(by: { score($0) < score($1) }), score(best) > 0.6 else { return nil }
        var alpha = best.map { (v: Float) -> Float in min(1, max(0, (v - 0.4) / 0.4)) }
        alpha = pass(alpha, w, h, 3, erode: true)   // via l'alone chiaro
        alpha = pass(alpha, w, h, 2, erode: false)

        // La trama stampata sul documento si attenua un po'.
        let soft = CIFilter.noiseReduction()
        soft.inputImage = CIImage(cgImage: img); soft.noiseLevel = 0.04; soft.sharpness = 0.5
        let smooth = soft.outputImage.flatMap { CIContext().createCGImage($0, from: CGRect(x: 0, y: 0, width: w, height: h)) } ?? img
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(smooth, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let raw = ctx.data else { return nil }
        let px = raw.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var gray = [Float](repeating: 0, count: w * h)
        var histogram = [Int](repeating: 0, count: 256)
        for i in 0..<(w * h) {
            let l: Float = Float(px[i * 4]) * 0.3 + Float(px[i * 4 + 1]) * 0.59 + Float(px[i * 4 + 2]) * 0.11
            gray[i] = l
            if alpha[i] > 0.8 { histogram[min(255, Int(l))] += 1 }
        }
        let total = histogram.reduce(0, +)
        guard total > w * h / 12 else { return nil }
        var lo = 0, hi = 255, acc = 0
        while lo < 254 { acc += histogram[lo]; if acc > total / 100 { break }; lo += 1 }
        acc = 0
        while hi > lo + 1 { acc += histogram[hi]; if acc > total / 100 { break }; hi -= 1 }
        var top = h, bottom = 0, left = w, right = 0
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x, a = alpha[i]
                if a > 0.5 { top = min(top, y); bottom = max(bottom, y); left = min(left, x); right = max(right, x) }
                let g: Float = min(1, max(0, (gray[i] - Float(lo)) / Float(hi - lo)))
                let curve: Float = (g * g * (3 - 2 * g) * 0.3 + g * 0.7) * 0.9 + 0.03
                let v = UInt8(max(0, min(255, curve * a * 255)))
                px[i * 4] = v; px[i * 4 + 1] = v; px[i * 4 + 2] = v; px[i * 4 + 3] = UInt8(a * 255)
            }
        }
        guard bottom - top > h / 3, right > left, let out = ctx.makeImage() else { return nil }
        let cut = max(1, Int(CGFloat(bottom - top) * 0.975))
        return out.cropping(to: CGRect(x: left, y: top, width: right - left + 1, height: cut))
    }
}
