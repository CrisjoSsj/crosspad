public struct MouseButtons: OptionSet, Sendable, Equatable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let left = MouseButtons(rawValue: 1 << 0)
    public static let right = MouseButtons(rawValue: 1 << 1)
    public static let middle = MouseButtons(rawValue: 1 << 2)
    public static let back = MouseButtons(rawValue: 1 << 3)
    public static let forward = MouseButtons(rawValue: 1 << 4)
}

/// Relative HID mouse: 5 buttons, X, Y, wheel and horizontal pan, one signed byte each.
/// Same descriptor as scrcpy's `hid_mouse.c`, so Android shows its normal arrow pointer.
public enum HIDMouse {
    public static let reportDescriptor: [UInt8] = [
        0x05, 0x01, 0x09, 0x02, 0xA1, 0x01, 0x09, 0x01, 0xA1, 0x00,
        0x05, 0x09, 0x19, 0x01, 0x29, 0x05, 0x15, 0x00, 0x25, 0x01,
        0x95, 0x05, 0x75, 0x01, 0x81, 0x02, 0x95, 0x01, 0x75, 0x03, 0x81, 0x01,
        0x05, 0x01, 0x09, 0x30, 0x09, 0x31, 0x09, 0x38, 0x15, 0x81, 0x25, 0x7F,
        0x75, 0x08, 0x95, 0x03, 0x81, 0x06,
        0x05, 0x0C, 0x0A, 0x38, 0x02, 0x15, 0x81, 0x25, 0x7F, 0x75, 0x08, 0x95, 0x01, 0x81, 0x06,
        0xC0, 0xC0,
    ]

    private static let axisLimit = 127

    /// Reports for one motion; values past ±127 are spread over several reports so no distance is lost.
    public static func reports(dx: Int, dy: Int, wheel: Int = 0, pan: Int = 0, buttons: MouseButtons) -> [[UInt8]] {
        var remaining = (dx: dx, dy: dy, wheel: wheel, pan: pan)
        var result: [[UInt8]] = []
        repeat {
            let step = (
                dx: clamp(remaining.dx), dy: clamp(remaining.dy),
                wheel: clamp(remaining.wheel), pan: clamp(remaining.pan))
            result.append([buttons.rawValue, byte(step.dx), byte(step.dy), byte(step.wheel), byte(step.pan)])
            remaining = (
                remaining.dx - step.dx, remaining.dy - step.dy,
                remaining.wheel - step.wheel, remaining.pan - step.pan)
        } while remaining != (0, 0, 0, 0)
        return result
    }

    private static func clamp(_ value: Int) -> Int {
        min(max(value, -axisLimit), axisLimit)
    }

    private static func byte(_ value: Int) -> UInt8 {
        UInt8(bitPattern: Int8(value))
    }
}
