import Testing
@testable import CrosspadCore

@Suite("Android Open Accessory (AOA v2) requests")
struct AOARequestTests {
    @Test("Get protocol is a vendor IN request 51 reading 2 bytes")
    func getProtocol() {
        #expect(AOARequest.getProtocol == AOARequest(requestType: 0xC0, request: 51, value: 0, index: 0, data: [], readLength: 2))
    }

    @Test("Identification strings are vendor OUT request 52, indexed and NUL-terminated")
    func sendString() {
        #expect(AOARequest.sendString(.model, "Crosspad")
            == AOARequest(requestType: 0x40, request: 52, value: 0, index: 1, data: Array("Crosspad".utf8) + [0]))
    }

    @Test("Start accessory mode is request 53 with no data")
    func start() {
        #expect(AOARequest.start == AOARequest(requestType: 0x40, request: 53, value: 0, index: 0, data: []))
    }

    @Test("Registering a HID device gives its id and descriptor length; the descriptor follows at offset 0")
    func registerHID() {
        #expect(AOARequest.registerHID(id: 2, descriptorLength: 63)
            == AOARequest(requestType: 0x40, request: 54, value: 2, index: 63, data: []))
        #expect(AOARequest.setHIDReportDescriptor(id: 2, descriptor: [0x05, 0x01])
            == AOARequest(requestType: 0x40, request: 56, value: 2, index: 0, data: [0x05, 0x01]))
    }

    @Test("HID events and unregistering address the device by id")
    func eventsAndUnregister() {
        #expect(AOARequest.sendHIDEvent(id: 1, report: [0, 8, 0, 0, 0])
            == AOARequest(requestType: 0x40, request: 57, value: 1, index: 0, data: [0, 8, 0, 0, 0]))
        #expect(AOARequest.unregisterHID(id: 1) == AOARequest(requestType: 0x40, request: 55, value: 1, index: 0, data: []))
    }

    @Test("The protocol version is read little-endian")
    func protocolVersion() {
        #expect(AOARequest.protocolVersion(from: [2, 0]) == 2)
        #expect(AOARequest.protocolVersion(from: [1]) == nil)
    }
}

@Suite("Recognizing Android tablets on USB")
struct AndroidUSBTests {
    @Test("A Google 2D00…2D05 device is already in accessory mode")
    func accessoryMode() {
        #expect(AndroidUSB.isAccessoryMode(vendor: 0x18D1, product: 0x2D00))
        #expect(AndroidUSB.isAccessoryMode(vendor: 0x18D1, product: 0x2D01))
        #expect(AndroidUSB.isAccessoryMode(vendor: 0x18D1, product: 0x2D05))
        #expect(!AndroidUSB.isAccessoryMode(vendor: 0x18D1, product: 0x4EE7))
        #expect(!AndroidUSB.isAccessoryMode(vendor: 0x2717, product: 0x2D00))
    }

    @Test("Devices from Android makers are probed; others (hubs, network adapters) are left alone")
    func candidates() {
        #expect(AndroidUSB.isCandidate(vendor: 0x2717)) // Xiaomi
        #expect(AndroidUSB.isCandidate(vendor: 0x04E8)) // Samsung
        #expect(AndroidUSB.isCandidate(vendor: 0x18D1)) // Google
        #expect(!AndroidUSB.isCandidate(vendor: 0x1A86)) // WCH, a common USB network adapter
        #expect(!AndroidUSB.isCandidate(vendor: 0x05AC)) // Apple
    }

    @Test("Crosspad identifies itself with strings the tablet app filters on")
    func identity() {
        #expect(AndroidUSB.identity[.manufacturer] == "Crosspad")
        #expect(AndroidUSB.identity[.model] == "Crosspad")
        #expect(AndroidUSB.identity[.version] == "1")
    }
}

@Suite("Helper greeting")
struct HelperGreetingTests {
    @Test("Hello asks the tablet helper to announce itself again (byte 0x01)")
    func hello() {
        #expect(HelperCommand.hello.byte == 0x01)
    }

    @Test("Goodbye tells the tablet the Mac is leaving the USB accessory link (byte 0x02)")
    func goodbye() {
        #expect(HelperCommand.goodbye.byte == 0x02)
    }
}

@Suite("USB reset throttle")
struct ResetThrottleTests {
    @Test("The first reset is allowed, a second within the interval is not, and later it is again")
    func throttles() {
        var throttle = ResetThrottle(interval: 30)
        let first = throttle.allow(at: 100)
        let tooSoon = throttle.allow(at: 110)
        let stillTooSoon = throttle.allow(at: 129.9)
        let later = throttle.allow(at: 130)
        #expect(first)
        #expect(!tooSoon)
        #expect(!stillTooSoon)
        #expect(later)
    }
}
