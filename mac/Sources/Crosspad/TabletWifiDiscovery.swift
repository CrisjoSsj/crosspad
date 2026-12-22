import Foundation
import Network
import CrosspadCore

/// Bonjour browse for `_crosspad-tablet._tcp`. Trust still comes from the tablet proof.
enum TabletWifiDiscovery {
    static let serviceType = "_crosspad-tablet._tcp"

    /// Collects announced helpers for a short time. Call off the main thread.
    static func browse(seconds: TimeInterval = TabletWifiAuth.browseSeconds) throws -> [NWEndpoint] {
        let queue = DispatchQueue(label: "app.crosspad.tablet.wifi.browse")
        let browser = NWBrowser(for: .bonjour(type: serviceType, domain: nil), using: .tcp)
        let box = BrowseBox()
        let done = DispatchSemaphore(value: 0)
        browser.stateUpdateHandler = { state in
            switch state {
            case .failed(let error), .waiting(let error):
                if LocalTLS.isLocalNetworkDenied(error) {
                    box.denied = true
                    done.signal()
                }
            default:
                break
            }
        }
        browser.browseResultsChangedHandler = { results, _ in
            box.endpoints = results.map(\.endpoint)
        }
        browser.start(queue: queue)
        _ = done.wait(timeout: .now() + seconds)
        browser.cancel()
        return try queue.sync {
            if box.denied {
                throw TabletWifiError.localNetworkDenied
            }
            return box.endpoints
        }
    }
}

private final class BrowseBox: @unchecked Sendable {
    var endpoints: [NWEndpoint] = []
    var denied = false
}
