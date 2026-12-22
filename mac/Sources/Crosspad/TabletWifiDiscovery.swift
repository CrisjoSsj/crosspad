import Foundation
import Network
import CrosspadCore

/// Bonjour browse for `_crosspad-tablet._tcp`. Trust still comes from the tablet proof.
enum TabletWifiDiscovery {
    static let serviceType = "_crosspad-tablet._tcp"

    /// One browse that `stopLink` can cancel while it is still waiting.
    final class Browse: @unchecked Sendable {
        private let queue = DispatchQueue(label: "app.crosspad.tablet.wifi.browse")
        private let box = BrowseBox()
        private let done = DispatchSemaphore(value: 0)
        private var browser: NWBrowser?

        func cancel() {
            queue.async { [self] in
                box.cancelled = true
                browser?.cancel()
                browser = nil
                done.signal()
            }
        }

        /// Collects announced helpers. Returns shortly after the first result so others can join,
        /// and waits the full limit only when nothing appears. Call off the main thread.
        func run(seconds: TimeInterval = TabletWifiAuth.browseSeconds) throws -> [NWEndpoint] {
            let started = Date()
            queue.sync {
                guard !box.cancelled else { return }
                let browser = NWBrowser(for: .bonjour(type: serviceType, domain: nil), using: .tcp)
                browser.stateUpdateHandler = { [box, done] state in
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
                browser.browseResultsChangedHandler = { [box, done, queue] results, _ in
                    box.endpoints = results.map(\.endpoint)
                    guard !results.isEmpty, !box.sawFirst else { return }
                    box.sawFirst = true
                    let remaining = seconds - Date().timeIntervalSince(started)
                    let gather = min(TabletWifiAuth.browseGatherSeconds, max(0, remaining))
                    queue.asyncAfter(deadline: .now() + gather) {
                        done.signal()
                    }
                }
                browser.start(queue: queue)
                self.browser = browser
            }
            if queue.sync(execute: { box.cancelled }) {
                return []
            }
            _ = done.wait(timeout: .now() + seconds)
            return try queue.sync {
                browser?.cancel()
                browser = nil
                if box.denied {
                    throw TabletWifiError.localNetworkDenied
                }
                return box.cancelled ? [] : box.endpoints
            }
        }
    }

    /// Collects announced helpers. Call off the main thread.
    static func browse(seconds: TimeInterval = TabletWifiAuth.browseSeconds) throws -> [NWEndpoint] {
        try Browse().run(seconds: seconds)
    }
}

private final class BrowseBox: @unchecked Sendable {
    var endpoints: [NWEndpoint] = []
    var denied = false
    var sawFirst = false
    var cancelled = false
}
