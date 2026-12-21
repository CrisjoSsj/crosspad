/// One relative mouse step used to park the tablet pointer.
public struct PointerParkMove: Equatable, Sendable {
    public let dx: Int
    public let dy: Int

    public init(dx: Int, dy: Int) {
        self.dx = dx
        self.dy = dy
    }
}

/// Pins the tablet pointer against its return edge, then steps just out of the strip so the
/// helper reports an exit that arms the way back to the Mac.
public enum PointerParking {
    public static func moves(onto returnEdge: TabletSide) -> [PointerParkMove] {
        switch returnEdge {
        case .left:
            [PointerParkMove(dx: -4000, dy: 0), PointerParkMove(dx: 6, dy: 0)]
        case .right:
            [PointerParkMove(dx: 4000, dy: 0), PointerParkMove(dx: -6, dy: 0)]
        }
    }
}
