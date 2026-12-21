import Testing
@testable import CrosspadCore

@Suite("Three-finger swipe to switch apps on the tablet")
struct AppSwitchSwipeTests {
    // Values measured on a MacBook Air trackpad: fingers to the left end with positive progress (+0.56…+0.81).
    @Test("A finished horizontal swipe with fingers to the left goes to the next app")
    func leftIsNext() {
        #expect(AppSwitchSwipe.direction(motion: 1, phase: 4, progress: 0.7) == .next)
    }

    @Test("A finished horizontal swipe with fingers to the right goes to the previous app")
    func rightIsPrevious() {
        #expect(AppSwitchSwipe.direction(motion: 1, phase: 4, progress: -0.5) == .previous)
    }

    @Test("Only the end of the swipe triggers, so one swipe switches once")
    func onlyEndTriggers() {
        #expect(AppSwitchSwipe.direction(motion: 1, phase: 1, progress: 0.7) == nil)
        #expect(AppSwitchSwipe.direction(motion: 1, phase: 2, progress: 0.7) == nil)
    }

    @Test("A cancelled swipe does nothing")
    func cancelled() {
        #expect(AppSwitchSwipe.direction(motion: 1, phase: 8, progress: 0.7) == nil)
    }

    @Test("Tiny touches do not switch apps")
    func tiny() {
        #expect(AppSwitchSwipe.direction(motion: 1, phase: 4, progress: 0.05) == nil)
        #expect(AppSwitchSwipe.direction(motion: 1, phase: 4, progress: -0.05) == nil)
    }

    // Measured: fingers up end with negative progress (-0.37, -0.42) and fingers down with positive.
    @Test("Fingers up show all apps and fingers down go to the home screen")
    func verticalSwipes() {
        #expect(AppSwitchSwipe.gesture(motion: 2, phase: 4, progress: -0.43) == .toggleRecents)
        #expect(AppSwitchSwipe.gesture(motion: 2, phase: 4, progress: 0.6) == .home)
    }

    @Test("An unfinished or tiny vertical swipe does nothing")
    func verticalNeedsAFullSwipe() {
        #expect(AppSwitchSwipe.gesture(motion: 2, phase: 2, progress: 0.6) == nil)
        #expect(AppSwitchSwipe.gesture(motion: 2, phase: 2, progress: -0.6) == nil)
        #expect(AppSwitchSwipe.gesture(motion: 2, phase: 4, progress: 0.05) == nil)
        #expect(AppSwitchSwipe.gesture(motion: 2, phase: 4, progress: -0.05) == nil)
    }

    @Test("A finished horizontal swipe is an app switch in the gesture reading")
    func horizontalGesture() {
        #expect(AppSwitchSwipe.gesture(motion: 1, phase: 4, progress: -0.5) == .switchApp(.previous))
    }

    @Test("Each direction is one command byte for the tablet helper")
    func commandBytes() {
        #expect(HelperCommand.switchApp(.next).byte == 0x21)
        #expect(HelperCommand.switchApp(.previous).byte == 0x22)
        #expect(HelperCommand.toggleRecents.byte == 0x23)
        #expect(HelperCommand.home.byte == 0x24)
    }
}
