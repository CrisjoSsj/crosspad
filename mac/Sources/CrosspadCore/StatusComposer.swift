/// One device's contribution to the menu line. The Mac composes these; no device writes the line alone.
public struct DeviceMenuStatus: Equatable, Sendable {
    public var id: String
    public var hasCursor: Bool
    public var usingText: String?
    /// Something the person can fix: a pause, a missing permission, a failed identity check.
    public var problemText: String?
    /// Searching or reconnecting. Shown only when nothing is ready and nothing needs a fix.
    public var waitingText: String?
    /// "derecho" or "izquierdo" when this device can take the cursor.
    public var readyEdge: String?

    public init(
        id: String, hasCursor: Bool, usingText: String?, problemText: String?,
        waitingText: String?, readyEdge: String?
    ) {
        self.id = id
        self.hasCursor = hasCursor
        self.usingText = usingText
        self.problemText = problemText
        self.waitingText = waitingText
        self.readyEdge = readyEdge
    }
}

/// Builds the menu bar line from every device: the cursor holder, then problems, then Listo.
public enum StatusComposer {
    public static func line(sharingOn: Bool, devices: [DeviceMenuStatus]) -> String {
        if !sharingOn { return "Desactivado" }
        if let holder = devices.first(where: \.hasCursor), let text = holder.usingText {
            return text
        }
        let problems = devices.compactMap(\.problemText)
        if !problems.isEmpty {
            return problems.joined(separator: " · ")
        }
        let edges = uniqueEdges(devices.compactMap(\.readyEdge))
        if !edges.isEmpty {
            return "Listo: lleva el cursor al borde \(edges.joined(separator: " o "))"
        }
        let waiting = devices.compactMap(\.waitingText)
        if !waiting.isEmpty {
            return waiting.joined(separator: " · ")
        }
        return "Desactivado"
    }

    private static func uniqueEdges(_ edges: [String]) -> [String] {
        var seen: [String] = []
        for edge in edges where !seen.contains(edge) {
            seen.append(edge)
        }
        return seen
    }
}
