import CryptoKit
import Foundation

/// SHA-256 of the certificate DER bytes. Pairing has no pin yet; later connections must match.
public enum PCCertificatePin {
    public static func fingerprint(ofDER der: [UInt8]) -> [UInt8] {
        Array(SHA256.hash(data: Data(der)))
    }

    public static func accepts(der: [UInt8], pinned: [UInt8]?) -> Bool {
        let seen = fingerprint(ofDER: der)
        guard let pinned else { return true }
        return constantTimeEqual(seen, pinned)
    }

    private static func constantTimeEqual(_ left: [UInt8], _ right: [UInt8]) -> Bool {
        guard left.count == right.count else { return false }
        var diff: UInt8 = 0
        for index in left.indices {
            diff |= left[index] ^ right[index]
        }
        return diff == 0
    }
}
