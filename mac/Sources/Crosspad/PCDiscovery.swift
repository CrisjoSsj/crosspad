import Foundation
import Network
import CrosspadCore

/// Bonjour hint for `_crosspad._tcp`. Trust still comes from the pin and the token.
final class PCDiscovery: @unchecked Sendable {
    struct Hit: Sendable {
        var name: String
        var hint: PCDiscoveryHint
        var endpoint: NWEndpoint
    }

    private let queue: DispatchQueue
    private var browser: NWBrowser?

    var onHits: (([Hit]) -> Void)?

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func start() {
        queue.async { [self] in
            guard browser == nil else { return }
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_crosspad._tcp", domain: nil), using: .tcp)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                self?.publish(results)
            }
            browser.start(queue: queue)
            self.browser = browser
        }
    }

    func stop() {
        queue.async { [self] in
            browser?.cancel()
            browser = nil
        }
    }

    private func publish(_ results: Set<NWBrowser.Result>) {
        var hits: [Hit] = []
        for result in results {
            guard case .bonjour(let txt) = result.metadata,
                  let hint = PCDiscoveryHint.parse(txt: txt.dictionary)
            else { continue }
            let name: String
            if case .service(let serviceName, _, _, _) = result.endpoint {
                name = serviceName
            } else {
                name = "Laptop"
            }
            hits.append(Hit(name: name, hint: hint, endpoint: result.endpoint))
        }
        onHits?(hits)
    }
}
