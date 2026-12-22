import Foundation
import Network
import Security
import CrosspadCore

/// TLS 1.3 TCP used by the laptop link and by the tablet helper on Wi-Fi.
enum LocalTLS {
    static func clientParameters(
        queue: DispatchQueue,
        verify: @escaping @Sendable (sec_trust_t, @escaping (Bool) -> Void) -> Void
    ) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let security = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv13)
        // A true result here is not the system's trust decision; each link checks the leaf itself.
        sec_protocol_options_set_verify_block(security, { _, trust, complete in
            verify(trust, complete)
        }, queue)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        return NWParameters(tls: tls, tcp: tcp)
    }

    static func leafDER(from trust: sec_trust_t) -> [UInt8]? {
        let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
        guard let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate],
              let leaf = chain.first
        else { return nil }
        return Array(SecCertificateCopyData(leaf) as Data)
    }

    static func fingerprint(from trust: sec_trust_t) -> [UInt8]? {
        guard let der = leafDER(from: trust) else { return nil }
        return PCCertificatePin.fingerprint(ofDER: der)
    }

    /// macOS reports a denied Local Network prompt as a DNS policy error or EPERM.
    static func isLocalNetworkDenied(_ error: NWError) -> Bool {
        switch error {
        case .dns(let code):
            return code == -65570
        case .posix(let code):
            return code == .EPERM
        default:
            return false
        }
    }
}
