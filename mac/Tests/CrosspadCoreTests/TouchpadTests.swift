import Testing
@testable import CrosspadCore

@Suite("Virtual touchpad reports")
struct HIDTouchpadTests {
    @Test("The descriptor is the precision touchpad verified to scroll smoothly on a Redmi Pad 2 Pro")
    func descriptor() {
        #expect(HIDTouchpad.reportDescriptor.count == 273)
        #expect(HIDTouchpad.reportDescriptor.prefix(4) == [0x05, 0x0D, 0x09, 0x05])
    }

    @Test("A report is id 1, two contacts (flags, id, x, y little-endian), scan time, count and button")
    func reportLayout() {
        let report = HIDTouchpad.report(
            contacts: [.init(id: 0, x: 1800, y: 500), .init(id: 1, x: 2200, y: 500)], scanTime: 300)
        #expect(report == [
            0x01,
            0x03, 0, 0x08, 0x07, 0xF4, 0x01,
            0x03, 1, 0x98, 0x08, 0xF4, 0x01,
            0x2C, 0x01, 2, 0,
        ])
    }

    @Test("Lifting the fingers sends both slots up and a contact count of 0")
    func liftedReport() {
        let report = HIDTouchpad.report(contacts: [], scanTime: 0)
        #expect(report[1] == 0x01 && report[7] == 0x01)
        #expect(report[15] == 0)
    }
}

@Suite("Two-finger scroll from the Mac trackpad")
struct TwoFingerScrollTests {
    private func fingers(_ report: [UInt8]) -> (down: Bool, y: Int, count: UInt8) {
        (report[1] & 0x02 != 0, Int(report[5]) | Int(report[6]) << 8, report[15])
    }

    @Test("A scroll that begins puts two fingers down at the center and moves them by the delta")
    func begins() {
        var scroll = TwoFingerScroll(unitsPerPoint: 2)
        let reports = scroll.handle(phase: .began, dx: 0, dy: 10, momentum: false, micros: 0)
        #expect(reports.count == 1)
        let first = fingers(reports[0])
        #expect(first.down && first.count == 2)
        #expect(first.y == HIDTouchpad.center.y + 20)
    }

    @Test("Changes move the fingers; positive deltas move them down, so content follows the Mac's direction")
    func moves() {
        var scroll = TwoFingerScroll(unitsPerPoint: 2)
        _ = scroll.handle(phase: .began, dx: 0, dy: 0, momentum: false, micros: 0)
        let moved = scroll.handle(phase: .changed, dx: 0, dy: -15, momentum: false, micros: 10_000)
        #expect(fingers(moved[0]).y == HIDTouchpad.center.y - 30)
    }

    @Test("Ending lifts the fingers, so Android can fling with its own inertia")
    func ends() {
        var scroll = TwoFingerScroll(unitsPerPoint: 2)
        _ = scroll.handle(phase: .began, dx: 0, dy: 5, momentum: false, micros: 0)
        let ended = scroll.handle(phase: .ended, dx: 0, dy: 0, momentum: false, micros: 20_000)
        #expect(!fingers(ended[0]).down && fingers(ended[0]).count == 0)
    }

    @Test("macOS momentum events are ignored: the tablet makes its own inertia")
    func ignoresMomentum() {
        var scroll = TwoFingerScroll(unitsPerPoint: 2)
        #expect(scroll.handle(phase: .none, dx: 0, dy: 30, momentum: true, micros: 0).isEmpty)
    }

    @Test("A change without a began (missed event) still starts the gesture")
    func implicitBegin() {
        var scroll = TwoFingerScroll(unitsPerPoint: 1)
        let reports = scroll.handle(phase: .changed, dx: 0, dy: 4, momentum: false, micros: 0)
        #expect(fingers(reports[0]).down)
    }

    @Test("Fingers stay on the pad even for very long scrolls")
    func clamps() {
        var scroll = TwoFingerScroll(unitsPerPoint: 10)
        _ = scroll.handle(phase: .began, dx: 0, dy: 0, momentum: false, micros: 0)
        let far = scroll.handle(phase: .changed, dx: 0, dy: 100_000, momentum: false, micros: 0)
        #expect(fingers(far[0]).y == HIDTouchpad.size.height - 1)
    }

    @Test("Scan time counts in 100 µs units and wraps at 16 bits")
    func scanTime() {
        #expect(TwoFingerScroll.scanTime(micros: 300) == 3)
        #expect(TwoFingerScroll.scanTime(micros: 6_553_600) == 0)
    }
}
