import SwiftUI
import UIKit

/// The real colours of a cover (black-and-white covers give greys), darkened for use as a background.
enum Palette {
    private static var cache: [String: [Color]] = [:]

    @MainActor
    static func colors(for key: String, image: UIImage) -> [Color] {
        if let c = cache[key] { return c }
        let c = extract(image)
        cache[key] = c
        return c
    }

    static func extract(_ image: UIImage, count: Int = 5) -> [Color] {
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
        var buckets: [Int: (r: Double, g: Double, b: Double, n: Int)] = [:]
        for i in 0..<(side * side) {
            let r = Int(px[i * 4]), g = Int(px[i * 4 + 1]), b = Int(px[i * 4 + 2])
            let key = (r >> 4) << 8 | (g >> 4) << 4 | (b >> 4)
            var e = buckets[key] ?? (0, 0, 0, 0)
            e.r += Double(r); e.g += Double(g); e.b += Double(b); e.n += 1
            buckets[key] = e
        }
        let sorted = buckets.values.map { (r: $0.r / Double($0.n) / 255, g: $0.g / Double($0.n) / 255, b: $0.b / Double($0.n) / 255, n: $0.n) }
            .sorted { $0.n > $1.n }

        var picked: [(Double, Double, Double)] = []
        for c in sorted {
            let far = picked.allSatisfy { p in
                let d = (p.0 - c.r) * (p.0 - c.r) + (p.1 - c.g) * (p.1 - c.g) + (p.2 - c.b) * (p.2 - c.b)
                return d > 0.02
            }
            if far { picked.append((c.r, c.g, c.b)) }
            if picked.count == count { break }
        }
        while picked.count < count { picked.append(picked.last ?? (0.15, 0.15, 0.15)) }

        // Keep them deep enough for white text on top.
        return picked.map { r, g, b in
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let k = lum > 0.5 ? 0.5 / lum : 1
            return Color(red: r * k * 0.85, green: g * k * 0.85, blue: b * k * 0.85)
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
