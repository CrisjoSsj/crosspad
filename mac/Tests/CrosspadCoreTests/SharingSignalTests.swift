import Testing
@testable import CrosspadCore

@Suite("Sharing signal")
struct SharingSignalTests {
    @Test("On encodes as 1 and off as 0")
    func encodeOnAndOff() {
        #expect(SharingSignal.encode(isOn: true) == 1)
        #expect(SharingSignal.encode(isOn: false) == 0)
    }

    @Test("Only the encoded on value reads as on")
    func onlyOneReadsAsOn() {
        #expect(SharingSignal.isOn(state: 1))
        #expect(!SharingSignal.isOn(state: 0))
    }

    @Test("An unknown state value reads as off")
    func unknownStateReadsAsOff() {
        #expect(!SharingSignal.isOn(state: 2))
        #expect(!SharingSignal.isOn(state: 99))
        #expect(!SharingSignal.isOn(state: .max))
    }

    @Test("Encoding then reading returns the same on or off value")
    func encodeThenReadRoundTrips() {
        #expect(SharingSignal.isOn(state: SharingSignal.encode(isOn: true)))
        #expect(!SharingSignal.isOn(state: SharingSignal.encode(isOn: false)))
    }

    @Test("The Darwin names and the control kind stay the ones the spike proved")
    func namesMatchTheProvenSpike() {
        #expect(SharingSignal.stateName == "app.crosspad.mac.sharing")
        #expect(SharingSignal.turnOnName == "app.crosspad.mac.turnOn")
        #expect(SharingSignal.turnOffName == "app.crosspad.mac.turnOff")
        #expect(SharingSignal.controlKind == "app.crosspad.mac.sharing")
    }
}
