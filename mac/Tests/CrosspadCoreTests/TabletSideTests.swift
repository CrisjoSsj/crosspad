import Foundation
import Testing
@testable import CrosspadCore

@Suite("Tablet side")
struct TabletSideTests {
    @Test("The standard side is the right of the Mac")
    func standardIsRight() {
        #expect(TabletSide.standard == .right)
    }

    @Test("The return strip sits on the tablet edge that faces the Mac")
    func returnEdgeFacesTheMac() {
        #expect(TabletSide.right.returnEdge == .left)
        #expect(TabletSide.left.returnEdge == .right)
    }

    @Test("Each return edge is one helper command byte")
    func returnStripCommands() {
        #expect(TabletSide.right.returnStripCommand.byte == 0x31)
        #expect(TabletSide.left.returnStripCommand.byte == 0x32)
        #expect(HelperCommand.returnStripOnLeft.byte == 0x31)
        #expect(HelperCommand.returnStripOnRight.byte == 0x32)
    }

    @Test("A stored placement can round-trip the side")
    func sideIsCodable() throws {
        let data = try JSONEncoder().encode(DevicePlacement(side: .left, centerY: 400))
        #expect(try JSONDecoder().decode(DevicePlacement.self, from: data) == DevicePlacement(side: .left, centerY: 400))
    }
}
