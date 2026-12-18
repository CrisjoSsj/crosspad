import Testing
@testable import CrosspadCore

@Suite("scrcpy control messages")
struct ScrcpyControlTests {
    @Test("UHID input is type 13, big-endian id and length, then the report")
    func uhidInput() {
        #expect(ScrcpyControl.uhidInput(id: 2, report: [0x01, 0xFF, 0x05]) == [13, 0x00, 0x02, 0x00, 0x03, 0x01, 0xFF, 0x05])
    }

    @Test("UHID create carries ids, a 1-byte name length and a 2-byte descriptor length")
    func uhidCreate() {
        let bytes = ScrcpyControl.uhidCreate(
            id: 0x0102, vendorID: 0x18D1, productID: 0x5000, name: "Ab", reportDescriptor: [0xA1, 0xC0])
        #expect(bytes == [12, 0x01, 0x02, 0x18, 0xD1, 0x50, 0x00, 2, 0x41, 0x62, 0x00, 0x02, 0xA1, 0xC0])
    }

    @Test("UHID create truncates names longer than 255 bytes")
    func uhidCreateLongName() {
        let bytes = ScrcpyControl.uhidCreate(
            id: 1, vendorID: 0, productID: 0, name: String(repeating: "x", count: 300), reportDescriptor: [])
        #expect(bytes[7] == 255)
        #expect(bytes.count == 1 + 6 + 1 + 255 + 2)
    }

    @Test("UHID destroy is type 14 and the id")
    func uhidDestroy() {
        #expect(ScrcpyControl.uhidDestroy(id: 7) == [14, 0x00, 0x07])
    }
}
