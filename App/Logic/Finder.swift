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
                guard a > 0.08, a < 0.985 else { continue }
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
}
