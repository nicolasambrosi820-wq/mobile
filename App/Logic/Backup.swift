import CommonCrypto
import CryptoKit
import Foundation

struct BackupContent: Codable {
    var docs: [Doc]
    var files: [String: Data]
}

/// File .tasca: "TASCA1" + sale (16 byte) + AES-256-GCM, chiave derivata dalla password con PBKDF2.
enum Backup {
    enum Failure: LocalizedError {
        case notABackup, wrongPassword
        var errorDescription: String? {
            switch self {
            case .notABackup: "Questo file non è un backup di Tasca."
            case .wrongPassword: "Password sbagliata, oppure il file è rovinato."
            }
        }
    }

    private static let magic = Data("TASCA1".utf8)

    private static func key(_ password: String, salt: Data) throws -> SymmetricKey {
        var out = [UInt8](repeating: 0, count: 32)
        let pw = Array(password.precomposedStringWithCanonicalMapping.utf8).map { CChar(bitPattern: $0) }
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pw, pw.count, [UInt8](salt), salt.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &out, out.count)
        guard status == kCCSuccess else { throw Failure.wrongPassword }
        return SymmetricKey(data: out)
    }

    static func seal(_ content: BackupContent, password: String) throws -> Data {
        let enc = PropertyListEncoder()
        enc.outputFormat = .binary
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let box = try AES.GCM.seal(enc.encode(content), using: key(password, salt: salt))
        return magic + salt + box.combined!
    }

    static func open(_ data: Data, password: String) throws -> BackupContent {
        let d = Data(data)
        guard d.count > 50, d.prefix(6) == magic else { throw Failure.notABackup }
        let salt = d.subdata(in: 6..<22)
        do {
            let box = try AES.GCM.SealedBox(combined: d.subdata(in: 22..<d.count))
            let plain = try AES.GCM.open(box, using: key(password, salt: salt))
            return try PropertyListDecoder().decode(BackupContent.self, from: plain)
        } catch { throw Failure.wrongPassword }
    }
}
