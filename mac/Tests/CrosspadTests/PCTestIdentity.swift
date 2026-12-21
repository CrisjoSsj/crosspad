import CrosspadCore
import Foundation
import Security

/// Throwaway TLS identity made at test time. Keys stay in a temporary folder and are deleted afterwards.
enum PCTestIdentity {
    struct Material {
        var identity: SecIdentity
        var der: [UInt8]
        var fingerprint: [UInt8]
        var directory: URL
    }

    static func make() throws -> Material {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("crosspad-pc-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let key = directory.appendingPathComponent("key.pem")
        let cert = directory.appendingPathComponent("cert.pem")
        let p12 = directory.appendingPathComponent("id.p12")
        try runOpenSSL([
            "req", "-x509", "-newkey", "rsa:2048",
            "-keyout", key.path, "-out", cert.path,
            "-days", "1", "-nodes", "-subj", "/CN=crosspad-test-loopback",
        ])
        if (try? runOpenSSL([
            "pkcs12", "-export", "-out", p12.path,
            "-inkey", key.path, "-in", cert.path, "-passout", "pass:test",
        ])) == nil {
            try runOpenSSL([
                "pkcs12", "-export", "-legacy", "-out", p12.path,
                "-inkey", key.path, "-in", cert.path, "-passout", "pass:test",
            ])
        }
        let imported = try importIdentity(from: p12)
        let der = Array(SecCertificateCopyData(imported.certificate) as Data)
        return Material(
            identity: imported.identity,
            der: der,
            fingerprint: PCCertificatePin.fingerprint(ofDER: der),
            directory: directory
        )
    }

    static func destroy(_ material: Material) {
        try? FileManager.default.removeItem(at: material.directory)
    }

    private static func importIdentity(from url: URL) throws -> (identity: SecIdentity, certificate: SecCertificate) {
        let data = try Data(contentsOf: url)
        var items: CFArray?
        let options: [String: Any] = [
            kSecImportExportPassphrase as String: "test",
            kSecImportToMemoryOnly as String: true,
        ]
        let status = SecPKCS12Import(data as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess,
              let array = items as? [[String: Any]],
              let first = array.first,
              let identity = first[kSecImportItemIdentity as String]
        else {
            throw PCTestIdentityError.importFailed(status)
        }
        let secIdentity = identity as! SecIdentity
        var certificate: SecCertificate?
        let certStatus = SecIdentityCopyCertificate(secIdentity, &certificate)
        guard certStatus == errSecSuccess, let certificate else {
            throw PCTestIdentityError.importFailed(certStatus)
        }
        return (secIdentity, certificate)
    }

    private static func runOpenSSL(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: opensslPath())
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw PCTestIdentityError.opensslFailed(arguments.joined(separator: " "))
        }
    }

    private static func opensslPath() -> String {
        let candidates = ["/opt/homebrew/bin/openssl", "/usr/bin/openssl", "/usr/local/bin/openssl"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/openssl"
    }
}

enum PCTestIdentityError: Error {
    case opensslFailed(String)
    case importFailed(OSStatus)
}
