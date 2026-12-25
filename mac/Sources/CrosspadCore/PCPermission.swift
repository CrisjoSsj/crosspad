/// Whether an incoming frame from the PC may be used, ignored, or must end the session.
public enum PCPermission {
    public enum Decision: Equatable, Sendable {
        case accept
        case ignore
        case endSession
    }

    public static func decide(
        _ message: PCMessage,
        main: PCComputer,
        macAllowsPCControl: Bool,
        mainChangePending: Bool,
        unsettled: Bool = false
    ) -> Decision {
        if (mainChangePending || unsettled), isInput(message) || isAnswer(message) {
            return .ignore
        }
        if isInput(message) {
            return main == .pc && macAllowsPCControl ? .accept : .endSession
        }
        if isAnswer(message) {
            return main == .mac ? .accept : .endSession
        }
        if isMacToPC(message) {
            return .endSession
        }
        return .accept
    }

    static func isInput(_ message: PCMessage) -> Bool {
        switch message {
        case .enter, .leave, .move, .buttons, .scroll, .keys:
            true
        default:
            false
        }
    }

    static func isAnswer(_ message: PCMessage) -> Bool {
        switch message {
        case .entered, .returned, .availability:
            true
        default:
            false
        }
    }

    private static func isMacToPC(_ message: PCMessage) -> Bool {
        switch message {
        case .hello, .pairNonce, .pairConfirmFromMac, .pairToken, .ping, .goodbyeFromMac, .placement, .text:
            true
        default:
            false
        }
    }
}
