import Testing
@testable import CrosspadCore

@Suite("Tablet availability")
struct TabletAvailabilityTests {
    @Test("Only accepting availability lets the Mac send the cursor")
    func onlyAcceptingTakesCursor() {
        #expect(!TabletAvailability.switchedOff.acceptsCursor)
        #expect(TabletAvailability.accepting.acceptsCursor)
        #expect(!TabletAvailability.serviceMissing.acceptsCursor)
    }

    @Test("A missing accessibility service has its own pause text")
    func pauseTexts() {
        #expect(TabletAvailability.switchedOff.pauseStatus
            == "Desactivado en la tablet: actívalo en sus ajustes rápidos")
        #expect(TabletAvailability.serviceMissing.pauseStatus
            == "Activa Crosspad en Accesibilidad en la tablet")
    }
}
