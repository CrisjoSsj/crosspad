/// Control messages understood by scrcpy-server 4.0 (`ControlMessageReader.java`), big-endian.
public enum ScrcpyControl {
    private static let typeInjectText: UInt8 = 1
    private static let typeSetClipboard: UInt8 = 9
    private static let typeUHIDCreate: UInt8 = 12
    private static let typeUHIDInput: UInt8 = 13
    private static let typeUHIDDestroy: UInt8 = 14

    /// Types `text` on the tablet through Android's virtual key map (letters, symbols, accents, ñ).
    public static func injectText(_ text: String) -> [UInt8] {
        let bytes = Array(text.utf8)
        let length = UInt32(bytes.count)
        return [typeInjectText, UInt8(length >> 24), UInt8((length >> 16) & 0xFF),
                UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)] + bytes
    }

    /// Puts `text` on the tablet clipboard; sequence 0 asks for no acknowledgement.
    public static func setClipboard(_ text: String, paste: Bool) -> [UInt8] {
        let bytes = Array(text.utf8)
        let length = UInt32(bytes.count)
        return [typeSetClipboard] + [UInt8](repeating: 0, count: 8) + [paste ? 1 : 0]
            + [UInt8(length >> 24), UInt8((length >> 16) & 0xFF), UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)]
            + bytes
    }

    public static func uhidCreate(
        id: UInt16, vendorID: UInt16, productID: UInt16, name: String, reportDescriptor: [UInt8]
    ) -> [UInt8] {
        let nameBytes = Array(name.utf8.prefix(Int(UInt8.max)))
        precondition(reportDescriptor.count <= Int(UInt16.max), "HID descriptor too long for scrcpy")
        return [typeUHIDCreate] + bigEndian(id) + bigEndian(vendorID) + bigEndian(productID)
            + [UInt8(nameBytes.count)] + nameBytes
            + bigEndian(UInt16(reportDescriptor.count)) + reportDescriptor
    }

    public static func uhidInput(id: UInt16, report: [UInt8]) -> [UInt8] {
        precondition(report.count <= Int(UInt16.max), "HID report too long for scrcpy")
        return [typeUHIDInput] + bigEndian(id) + bigEndian(UInt16(report.count)) + report
    }

    public static func uhidDestroy(id: UInt16) -> [UInt8] {
        [typeUHIDDestroy] + bigEndian(id)
    }

    private static func bigEndian(_ value: UInt16) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xFF)]
    }
}
