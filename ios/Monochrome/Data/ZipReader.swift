import Compression
import Foundation

/// Minimal .zip reader (stored and deflate entries), enough for Exportify's "Export All" archive.
enum ZipReader {
    struct Entry {
        let name: String
        let data: Data
    }

    static func isZip(_ data: Data) -> Bool {
        data.count > 4 && data.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04])
    }

    static func entries(_ data: Data) -> [Entry] {
        let bytes = [UInt8](data)
        func u16(_ o: Int) -> Int { o + 1 < bytes.count ? Int(bytes[o]) | Int(bytes[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> Int { o + 3 < bytes.count ? u16(o) | u16(o + 2) << 16 : 0 }

        // End of central directory record.
        var eocd = -1
        var i = bytes.count - 22
        while i >= max(0, bytes.count - 65_557) {
            if u32(i) == 0x0605_4B50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return [] }
        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        var out: [Entry] = []
        for _ in 0..<count {
            guard u32(p) == 0x0201_4B50 else { break }
            let method = u16(p + 10)
            let compSize = u32(p + 20)
            let size = u32(p + 24)
            let nameLen = u16(p + 28), extraLen = u16(p + 30), commentLen = u16(p + 32)
            let local = u32(p + 42)
            let nameBytes = Array(bytes[(p + 46)..<min(bytes.count, p + 46 + nameLen)])
            let name = String(decoding: nameBytes, as: UTF8.self)
            p += 46 + nameLen + extraLen + commentLen

            guard u32(local) == 0x0403_4B50 else { continue }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + compSize <= bytes.count, !name.hasSuffix("/") else { continue }
            let raw = Data(bytes[start..<(start + compSize)])
            switch method {
            case 0: out.append(Entry(name: name, data: raw))
            case 8: if let d = inflate(raw, size: size) { out.append(Entry(name: name, data: d)) }
            default: continue
            }
        }
        return out
    }

    private static func inflate(_ data: Data, size: Int) -> Data? {
        guard size > 0 else { return Data() }
        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_decode_buffer(
                    dst.bindMemory(to: UInt8.self).baseAddress!, size,
                    src.bindMemory(to: UInt8.self).baseAddress!, data.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        return written > 0 ? out.prefix(written) : nil
    }
}
