/// A precision touchpad (HID digitizer, two contacts). Android scrolls smoothly, with its own
/// inertia, when two fingers move on a touchpad, unlike a mouse wheel, which it applies in steps.
/// Pad: 4000 × 2500 units over 100 × 62.5 mm (40 units per mm). Tested on a Redmi Pad 2 Pro (Android 16) over AOA.
public enum HIDTouchpad {
    public struct Contact: Equatable, Sendable {
        public let id: UInt8
        public let x: Int
        public let y: Int

        public init(id: UInt8, x: Int, y: Int) {
            self.id = id
            self.x = x
            self.y = y
        }
    }

    public static let size = (width: 4000, height: 2500)
    public static let center = (x: 2000, y: 1250)
    private static let reportID: UInt8 = 1
    private static let confidence: UInt8 = 0x01
    private static let tipSwitch: UInt8 = 0x02

    private static func contactCollection() -> [UInt8] {
        [
            0x09, 0x22, 0xA1, 0x02,                         // Finger, Collection (Logical)
            0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x01,
            0x09, 0x47, 0x81, 0x02,                         //   Confidence
            0x09, 0x42, 0x81, 0x02,                         //   Tip Switch
            0x95, 0x06, 0x81, 0x03,                         //   6 bits padding
            0x75, 0x08, 0x95, 0x01, 0x25, 0x0F,
            0x09, 0x51, 0x81, 0x02,                         //   Contact Identifier
            0x05, 0x01,                                     //   Generic Desktop
            0x15, 0x00, 0x26, 0xA0, 0x0F,                   //   Logical 0...4000
            0x75, 0x10, 0x95, 0x01,
            0x55, 0x0E, 0x65, 0x11,                         //   Unit exponent -2, cm
            0x35, 0x00, 0x46, 0xE8, 0x03,                   //   Physical 0...1000 (10 cm)
            0x09, 0x30, 0x81, 0x02,                         //   X
            0x26, 0xC4, 0x09, 0x46, 0x71, 0x02,             //   Logical 0...2500, physical 6.25 cm
            0x09, 0x31, 0x81, 0x02,                         //   Y
            0x05, 0x0D, 0xC0,                               //   Digitizer, End Collection
        ]
    }

    public static let reportDescriptor: [UInt8] =
        [0x05, 0x0D, 0x09, 0x05, 0xA1, 0x01, 0x85, reportID]  // Digitizer, Touch Pad, Application, Report ID 1
        + contactCollection() + contactCollection()
        + [
            0x55, 0x0C, 0x66, 0x01, 0x10,                   // Unit exponent -4, seconds
            0x47, 0xFF, 0xFF, 0x00, 0x00, 0x27, 0xFF, 0xFF, 0x00, 0x00,
            0x75, 0x10, 0x95, 0x01, 0x09, 0x56, 0x81, 0x02, // Scan Time
            0x65, 0x00, 0x55, 0x00, 0x35, 0x00, 0x45, 0x00, // Units reset
            0x09, 0x54, 0x25, 0x7F, 0x95, 0x01, 0x75, 0x08, 0x81, 0x02, // Contact Count
            0x05, 0x09, 0x09, 0x01, 0x25, 0x01, 0x75, 0x01, 0x95, 0x01, 0x81, 0x02, // Button 1
            0x95, 0x07, 0x81, 0x03,                         // 7 bits padding
            0x05, 0x0D, 0x85, 0x02,                         // Report ID 2: features
            0x09, 0x55, 0x09, 0x59, 0x75, 0x04, 0x95, 0x02, 0x25, 0x0F, 0xB1, 0x02, // Contact Count Max, Pad Type
            0xC0,
            0x05, 0x0D, 0x09, 0x0E, 0xA1, 0x01,             // Configuration
            0x85, 0x03, 0x09, 0x22, 0xA1, 0x02,
            0x09, 0x52, 0x15, 0x00, 0x25, 0x0A, 0x75, 0x08, 0x95, 0x01, 0xB1, 0x02, // Input Mode
            0xC0,
            0x09, 0x22, 0xA1, 0x00, 0x85, 0x04,
            0x09, 0x57, 0x09, 0x58, 0x75, 0x01, 0x95, 0x02, 0x25, 0x01, 0xB1, 0x02, // Surface and button switch
            0x95, 0x06, 0xB1, 0x03,
            0xC0, 0xC0,
        ]

    /// Fingers on the pad (up to two); an empty list lifts every finger.
    public static func report(contacts: [Contact], scanTime: UInt16, buttonDown: Bool = false) -> [UInt8] {
        var report: [UInt8] = [reportID]
        for slot in 0..<2 {
            if slot < contacts.count {
                let contact = contacts[slot]
                report += [confidence | tipSwitch, contact.id] + littleEndian(contact.x) + littleEndian(contact.y)
            } else {
                report += [confidence, UInt8(slot), 0, 0, 0, 0]
            }
        }
        return report + littleEndian(Int(scanTime)) + [UInt8(contacts.count), buttonDown ? 1 : 0]
    }

    private static func littleEndian(_ value: Int) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
    }
}

/// Phases of a macOS trackpad scroll (CGEvent scroll phase field).
public enum ScrollPhase: Sendable {
    case none, mayBegin, began, changed, ended, cancelled
}

/// Turns the Mac trackpad's two-finger scroll into two virtual fingers on the tablet's touchpad.
/// Positive deltas move the fingers down, which keeps the content moving the way it does on the
/// Mac (Android touchpads scroll content with the fingers).
public struct TwoFingerScroll: Sendable {
    private static let fingerGap = 200
    private let unitsPerPoint: Double
    private var active = false
    private var position = (x: Double(HIDTouchpad.center.x), y: Double(HIDTouchpad.center.y))

    public init(unitsPerPoint: Double) {
        self.unitsPerPoint = unitsPerPoint
    }

    public mutating func handle(phase: ScrollPhase, dx: Double, dy: Double, momentum: Bool, micros: UInt64) -> [[UInt8]] {
        // macOS keeps scrolling after the fingers lift (momentum); Android flings by itself.
        guard !momentum else { return [] }
        let scan = Self.scanTime(micros: micros)
        switch phase {
        case .mayBegin:
            return []
        case .ended, .cancelled:
            guard active else { return [] }
            active = false
            return [HIDTouchpad.report(contacts: [], scanTime: scan)]
        case .began, .changed, .none:
            if phase == .began || !active {
                active = true
                position = (Double(HIDTouchpad.center.x), Double(HIDTouchpad.center.y))
            }
            let gap = Double(Self.fingerGap)
            position.x = min(max(position.x + dx * unitsPerPoint, gap), Double(HIDTouchpad.size.width - 1) - gap)
            position.y = min(max(position.y + dy * unitsPerPoint, 0), Double(HIDTouchpad.size.height - 1))
            let x = Int(position.x.rounded())
            let y = Int(position.y.rounded())
            return [HIDTouchpad.report(
                contacts: [.init(id: 0, x: x - Self.fingerGap, y: y), .init(id: 1, x: x + Self.fingerGap, y: y)],
                scanTime: scan)]
        }
    }

    /// HID scan time counts 100 µs units and wraps at 16 bits.
    public static func scanTime(micros: UInt64) -> UInt16 {
        UInt16(truncatingIfNeeded: micros / 100)
    }
}
