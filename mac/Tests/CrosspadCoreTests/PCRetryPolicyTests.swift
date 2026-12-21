import Testing
@testable import CrosspadCore

@Suite("PC reconnect waits")
struct PCRetryPolicyTests {
    @Test("Waits grow and stop at 30 seconds")
    func waitsGrowUpToThirtySeconds() {
        var policy = PCRetryPolicy()
        #expect(policy.nextWait() == 1)
        #expect(policy.nextWait() == 2)
        #expect(policy.nextWait() == 4)
        #expect(policy.nextWait() == 8)
        #expect(policy.nextWait() == 16)
        #expect(policy.nextWait() == 30)
        #expect(policy.nextWait() == 30)
    }

    @Test("A successful connection or a network change starts the waits over")
    func resetStartsOver() {
        var policy = PCRetryPolicy()
        _ = policy.nextWait()
        _ = policy.nextWait()
        policy.reset()
        #expect(policy.nextWait() == 1)
    }
}
