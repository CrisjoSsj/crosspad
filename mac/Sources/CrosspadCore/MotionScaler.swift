/// Speed of the tablet pointer relative to the Mac's (already accelerated) motion.
/// Android accelerates the motion again, so full speed feels too fast.
public enum PointerSpeed: String, CaseIterable, Sendable {
    case verySlow, slow, standard, fast, veryFast

    public var factor: Double {
        switch self {
        case .verySlow: 0.25
        case .slow: 0.4
        case .standard: 0.55
        case .fast: 0.75
        case .veryFast: 1.0
        }
    }
}

/// Scales relative motion, carrying the fractional part so slow moves still add up.
public struct MotionScaler: Sendable {
    public var factor: Double {
        didSet { remainder = (0, 0) }
    }

    private var remainder = (dx: 0.0, dy: 0.0)

    public init(factor: Double) {
        precondition(factor > 0, "MotionScaler needs a positive factor")
        self.factor = factor
    }

    public mutating func scale(dx: Int, dy: Int) -> (dx: Int, dy: Int) {
        remainder.dx += Double(dx) * factor
        remainder.dy += Double(dy) * factor
        let out = (dx: Int(remainder.dx.rounded(.towardZero)), dy: Int(remainder.dy.rounded(.towardZero)))
        remainder.dx -= Double(out.dx)
        remainder.dy -= Double(out.dy)
        return out
    }
}
