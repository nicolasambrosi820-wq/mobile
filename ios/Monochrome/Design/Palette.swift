import SwiftUI
import UIKit

/// The real colours of a cover (black-and-white covers give greys), darkened for use as a background.
@MainActor
enum Palette {
    private static var cache: [String: [Color]] = [:]

    static func colors(for key: String, image: UIImage) -> [Color] {
        if let c = cache[key] { return c }
        let c = extract(image)
        cache[key] = c
        return c
    }

    nonisolated static func extract(_ image: UIImage, count: Int = 5) -> [Color] {
        let side = 32
        guard let cg = image.cgImage,
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return [Color(white: 0.18), Color(white: 0.1), .black]
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = ctx.data else { return [Color(white: 0.18), .black] }
        let px = data.bindMemory(to: UInt8.self, capacity: side * side * 4)

        // Bucket colours (4 bits per channel) and count them.
        var sumR: [Int: Int] = [:], sumG: [Int: Int] = [:], sumB: [Int: Int] = [:], counts: [Int: Int] = [:]
        for i in 0..<(side * side) {
            let r = Int(px[i * 4])
            let g = Int(px[i * 4 + 1])
            let b = Int(px[i * 4 + 2])
            let key: Int = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4)
            sumR[key, default: 0] += r
            sumG[key, default: 0] += g
            sumB[key, default: 0] += b
            counts[key, default: 0] += 1
        }
        struct Avg { let r: Double; let g: Double; let b: Double; let n: Int }
        var avgs: [Avg] = []
        for (key, n) in counts {
            let d = Double(n) * 255
            avgs.append(Avg(r: Double(sumR[key] ?? 0) / d, g: Double(sumG[key] ?? 0) / d, b: Double(sumB[key] ?? 0) / d, n: n))
        }
        let sorted = avgs.sorted { $0.n > $1.n }

        var picked: [(Double, Double, Double)] = []
        for c in sorted {
            let far = picked.allSatisfy { p in
                let dr: Double = p.0 - c.r
                let dg: Double = p.1 - c.g
                let db: Double = p.2 - c.b
                return dr * dr + dg * dg + db * db > 0.02
            }
            if far { picked.append((c.r, c.g, c.b)) }
            if picked.count == count { break }
        }
        while picked.count < count { picked.append(picked.last ?? (0.15, 0.15, 0.15)) }

        // Keep them deep enough for white text on top.
        return picked.map { (r: Double, g: Double, b: Double) -> Color in
            let lum: Double = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let k: Double = (lum > 0.5 ? 0.5 / lum : 1) * 0.85
            return Color(red: r * k, green: g * k, blue: b * k)
        }
    }
}

/// Fine film grain drawn once and tiled over backgrounds.
enum Grain {
    @MainActor static let image: UIImage = {
        let side = 160
        let r = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        return r.image { ctx in
            var rng = SystemRandomNumberGenerator()
            for y in 0..<side {
                for x in 0..<side {
                    let v = CGFloat(Int.random(in: 0...255, using: &rng)) / 255
                    ctx.cgContext.setFillColor(UIColor(white: v, alpha: 1).cgColor)
                    ctx.cgContext.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }()
}
