import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Turns a key press into the characters the Mac's current keyboard layout produces,
/// keeping dead-key state so Option+E then E gives "é", as on the Mac.
@MainActor
final class MacKeyTranslator {
    struct Output {
        let text: String
        let deadKeyPending: Bool
    }

    private var deadKeyState: UInt32 = 0

    func translate(keyCode: UInt16, flags: CGEventFlags) -> Output? {
        guard let layoutData = Self.currentLayoutData() else { return nil }
        var modifierState: UInt32 = 0
        if flags.contains(.maskShift) { modifierState |= UInt32(shiftKey >> 8) }
        if flags.contains(.maskAlternate) { modifierState |= UInt32(optionKey >> 8) }
        if flags.contains(.maskAlphaShift) { modifierState |= UInt32(alphaLock >> 8) }
        var characters = [UniChar](repeating: 0, count: 8)
        var length = 0
        let status = layoutData.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return OSStatus(paramErr)
            }
            return UCKeyTranslate(
                layout, keyCode, UInt16(kUCKeyActionDown), modifierState, UInt32(LMGetKbdType()),
                0, &deadKeyState, characters.count, &length, &characters)
        }
        guard status == noErr else {
            deadKeyState = 0
            return nil
        }
        return Output(text: String(utf16CodeUnits: characters, count: length), deadKeyPending: deadKeyState != 0)
    }

    func reset() {
        deadKeyState = 0
    }

    /// The layout in use; input methods without one (for example Japanese) fall back to their ASCII layout.
    private static func currentLayoutData() -> Data? {
        for copySource in [TISCopyCurrentKeyboardLayoutInputSource, TISCopyCurrentASCIICapableKeyboardLayoutInputSource] {
            guard let source = copySource()?.takeRetainedValue(),
                  let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
            else { continue }
            return Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        }
        return nil
    }
}
