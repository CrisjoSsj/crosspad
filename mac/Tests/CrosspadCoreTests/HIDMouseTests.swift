import Testing
@testable import CrosspadCore

@Suite("HID mouse reports")
struct HIDMouseTests {
    @Test("A small motion is one 5-byte report with two's complement axes")
    func smallMotion() {
        #expect(HIDMouse.reports(dx: 5, dy: -4, buttons: [.left]) == [[0x01, 0x05, 0xFC, 0x00, 0x00]])
    }

    @Test("A motion past 127 is split so the total distance is preserved")
    func splitsLargeMotion() {
        let reports = HIDMouse.reports(dx: 300, dy: -130, buttons: [])
        #expect(reports.map { Int8(bitPattern: $0[1]) } == [127, 127, 46])
        #expect(reports.map { Int8(bitPattern: $0[2]) } == [-127, -3, 0])
    }

    @Test("Button changes without motion still produce one report")
    func buttonsOnly() {
        #expect(HIDMouse.reports(dx: 0, dy: 0, buttons: [.left, .right]) == [[0x03, 0, 0, 0, 0]])
    }

    @Test("Wheel and horizontal pan use bytes 3 and 4")
    func wheelAndPan() {
        #expect(HIDMouse.reports(dx: 0, dy: 0, wheel: -1, pan: 2, buttons: []) == [[0x00, 0, 0, 0xFF, 0x02]])
    }

    @Test("Every split report keeps the pressed buttons so a drag is not released midway")
    func splitKeepsButtons() {
        let reports = HIDMouse.reports(dx: 260, dy: 0, buttons: [.left])
        #expect(reports.count == 3)
        #expect(reports.allSatisfy { $0[0] == 0x01 })
    }

    @Test("The descriptor is the 5-button, wheel and pan mouse scrcpy uses")
    func descriptor() {
        #expect(HIDMouse.reportDescriptor.count == 67)
        #expect(HIDMouse.reportDescriptor.prefix(4) == [0x05, 0x01, 0x09, 0x02])
        #expect(HIDMouse.reportDescriptor.suffix(2) == [0xC0, 0xC0])
    }
}
