import Testing
@testable import CrosspadCore

@Suite("Tablet pointer parking")
struct PointerParkingTests {
    @Test("Parking on the left return edge slams left, then steps just inside")
    func parksOnLeftReturnEdge() {
        #expect(PointerParking.moves(onto: .left) == [
            PointerParkMove(dx: -4000, dy: 0),
            PointerParkMove(dx: 6, dy: 0),
        ])
    }

    @Test("Parking on the right return edge slams right, then steps just inside")
    func parksOnRightReturnEdge() {
        #expect(PointerParking.moves(onto: .right) == [
            PointerParkMove(dx: 4000, dy: 0),
            PointerParkMove(dx: -6, dy: 0),
        ])
    }
}
