import Testing
@testable import CrosspadCore

@Suite("Motion scaling for the tablet pointer")
struct MotionScalerTests {
    @Test("Half speed halves the distance over a run of moves")
    func halfSpeedHalvesDistance() {
        var scaler = MotionScaler(factor: 0.5)
        let moves = (0..<4).map { _ in scaler.scale(dx: 3, dy: -3) }
        #expect(moves.map(\.dx).reduce(0, +) == 6)
        #expect(moves.map(\.dy).reduce(0, +) == -6)
    }

    @Test("Slow one-point moves are kept as a remainder instead of being lost")
    func slowMotionIsNotLost() {
        var scaler = MotionScaler(factor: 0.5)
        let total = (0..<10).map { _ in scaler.scale(dx: 1, dy: 0).dx }.reduce(0, +)
        #expect(total == 5)
    }

    @Test("Factor 1 passes motion through unchanged")
    func identity() {
        var scaler = MotionScaler(factor: 1)
        #expect(scaler.scale(dx: 7, dy: -4) == (7, -4))
    }

    @Test("Changing the factor drops the old remainder")
    func changeFactorResets() {
        var scaler = MotionScaler(factor: 0.5)
        _ = scaler.scale(dx: 1, dy: 1)
        scaler.factor = 1
        #expect(scaler.scale(dx: 2, dy: 2) == (2, 2))
    }

    @Test("Speed presets grow from slowest to fastest and the default is below full speed")
    func presets() {
        let factors = PointerSpeed.allCases.map(\.factor)
        #expect(factors == factors.sorted())
        #expect(Set(factors).count == factors.count)
        #expect(PointerSpeed.standard.factor < 1)
    }
}
