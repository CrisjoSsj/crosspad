import Foundation
import IOKit
import os
// IOUSBHost types are not annotated for Sendable. Each pipe is handed to one thread (the reader
// owns the IN pipe, the serial queue the device and OUT pipe), so the import is marked as such.
@preconcurrency import IOUSBHost
import CrosspadCore

enum UsbAccessoryError: Error, Equatable, CustomStringConvertible {
    case noTablet
    case protocolTooOld(Int?)
    case didNotReappear
    case busy
    case linkMissing
    case helperNotAnswering

    var description: String {
        switch self {
        case .noTablet: "no Android tablet on USB"
        case let .protocolTooOld(version): "the tablet speaks AOA \(version.map(String.init) ?? "?"), Crosspad needs 2"
        case .didNotReappear: "the tablet did not come back in accessory mode"
        case .busy: "another program (usually adb) holds the tablet's USB connection"
        case .linkMissing: "the accessory data interface was not found"
        case .helperNotAnswering: "the Crosspad app on the tablet did not answer"
        }
    }
}

/// Mouse, keyboard and the helper link over one USB cable with Android Open Accessory v2.
/// Needs no adb and no developer options: only the Crosspad app on the tablet, allowed once.
final class UsbAccessoryConnection: TabletConnection, @unchecked Sendable {
    private static let mouseID: UInt16 = 1
    private static let keyboardID: UInt16 = 2
    private static let touchpadID: UInt16 = 3
    private static let reappearTimeout = 5.0
    private static let greetingTimeout: TimeInterval = 3
    /// Unplugging the cable must not stall stop(); a live tablet answers well under this.
    private static let goodbyeTimeout: TimeInterval = 0.2
    private static let readSize = 16384
    /// When the helper is not listening on a tablet already in accessory mode (its app was
    /// restarted, or the Mac app was), a USB reset makes Android attach the accessory again and
    /// reopen the app. At most every 30 s, so an app that never answers is not reset in a loop.
    private static let resetThrottle = OSAllocatedUnfairLock(initialState: ResetThrottle(interval: 30))

    let summary = "cable USB"
    let supportsTouchpad = true
    /// USB product name from the tablet, read before accessory mode when possible.
    private(set) var productName: String?
    var deviceName: String? { productName }

    /// Every control transfer runs here, in order, so the event tap never waits on USB.
    private let queue = DispatchQueue(label: "app.crosspad.usb")
    private var device: IOUSBHostDevice?
    private var interface: IOUSBHostInterface?
    private var inPipe: IOUSBHostPipe?
    private var outPipe: IOUSBHostPipe?
    private var lostReported = false

    /// Blocking: finds the tablet, switches it to accessory mode, registers the HID devices and
    /// waits for the helper's greeting. Call off the main thread.
    func start(onEvent: @escaping @Sendable (HelperEvent) -> Void,
               onLost: @escaping @Sendable (String) -> Void) throws {
        var accessory = Self.findDevice { AndroidUSB.isAccessoryMode(vendor: $0, product: $1) }
        let wasAlreadyAccessory = accessory != 0
        if accessory == 0 {
            let normal = Self.findDevice { vendor, _ in AndroidUSB.isCandidate(vendor: vendor) }
            guard normal != 0 else { throw UsbAccessoryError.noTablet }
            productName = Self.stringProperty(normal, "USB Product Name")
            try Self.switchToAccessoryMode(normal)
            accessory = try Self.waitForAccessoryMode()
        } else {
            productName = Self.stringProperty(accessory, "USB Product Name")
        }
        let device = try Self.open(accessory)
        self.device = device
        try Self.control(device, .registerHID(id: Self.mouseID, descriptorLength: HIDMouse.reportDescriptor.count))
        try Self.control(device, .setHIDReportDescriptor(id: Self.mouseID, descriptor: HIDMouse.reportDescriptor))
        try Self.control(device, .registerHID(id: Self.keyboardID, descriptorLength: HIDKeyboard.reportDescriptor.count))
        try Self.control(device, .setHIDReportDescriptor(id: Self.keyboardID, descriptor: HIDKeyboard.reportDescriptor))
        try Self.control(device, .registerHID(id: Self.touchpadID, descriptorLength: HIDTouchpad.reportDescriptor.count))
        try Self.control(device, .setHIDReportDescriptor(id: Self.touchpadID, descriptor: HIDTouchpad.reportDescriptor))
        try openDataLink()
        guard let inPipe, let outPipe else { throw UsbAccessoryError.linkMissing }

        var decoder = EdgeEventDecoder()
        let firstEvents: [HelperEvent]
        do {
            // The helper greets when it opens the accessory; ask again in case it opened it earlier.
            try outPipe.__sendIORequest(with: NSMutableData(bytes: [HelperCommand.hello.byte], length: 1),
                                        bytesTransferred: nil, completionTimeout: Self.greetingTimeout)
            firstEvents = try Self.readGreeting(from: inPipe, decoder: &decoder)
        } catch {
            if wasAlreadyAccessory, Self.resetThrottle.withLock({ $0.allow(at: Date().timeIntervalSince1970) }) {
                Log.app.notice("Tablet app not listening; resetting USB so Android reopens it")
                try? device.reset()
            }
            throw UsbAccessoryError.helperNotAnswering
        }
        // Deliver the greeting before the reader starts, so later availability cannot be overtaken.
        firstEvents.forEach(onEvent)
        let handshakeDecoder = decoder
        let reader = Thread { [weak self] in
            var decoder = handshakeDecoder
            let buffer = NSMutableData(length: Self.readSize)!
            while true {
                var read = 0
                do {
                    // A timeout of 0 waits until the helper writes; unplugging or stop() ends it with an error.
                    try inPipe.__sendIORequest(with: buffer, bytesTransferred: &read, completionTimeout: 0)
                    for event in try decoder.feed(Array(Data(bytes: buffer.bytes, count: read))) {
                        onEvent(event)
                    }
                } catch {
                    self?.reportLost("USB link ended: \(error.localizedDescription)", onLost)
                    return
                }
            }
        }
        reader.name = "crosspad-usb-reader"
        reader.start()
    }

    /// The greeting is `PNT1` plus one availability frame, and USB may split those bytes across reads.
    private static func readGreeting(from inPipe: IOUSBHostPipe, decoder: inout EdgeEventDecoder) throws -> [HelperEvent] {
        var events: [HelperEvent] = []
        let deadline = Date().addingTimeInterval(greetingTimeout)
        while !events.contains(where: { if case .availability = $0 { true } else { false } }) {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw UsbAccessoryError.helperNotAnswering }
            let greeting = NSMutableData(length: readSize)!
            var count = 0
            try inPipe.__sendIORequest(with: greeting, bytesTransferred: &count, completionTimeout: remaining)
            guard count > 0 else { throw UsbAccessoryError.helperNotAnswering }
            events += try decoder.feed(Array(Data(bytes: greeting.bytes, count: count)))
        }
        return events
    }

    func sendMouse(dx: Int, dy: Int, wheel: Int, pan: Int, buttons: MouseButtons) {
        let reports = HIDMouse.reports(dx: dx, dy: dy, wheel: wheel, pan: pan, buttons: buttons)
        queue.async { [weak self] in
            guard let device = self?.device else { return }
            for report in reports {
                _ = try? Self.control(device, .sendHIDEvent(id: Self.mouseID, report: report))
            }
        }
    }

    func parkPointer(at returnEdge: TabletSide) {
        for move in PointerParking.moves(onto: returnEdge) {
            sendMouse(dx: move.dx, dy: move.dy, wheel: 0, pan: 0, buttons: [])
        }
    }

    func sendKeyboard(_ report: [UInt8]) {
        queue.async { [weak self] in
            guard let device = self?.device else { return }
            _ = try? Self.control(device, .sendHIDEvent(id: Self.keyboardID, report: report))
        }
    }

    func sendTouchpad(_ report: [UInt8]) {
        queue.async { [weak self] in
            guard let device = self?.device else { return }
            _ = try? Self.control(device, .sendHIDEvent(id: Self.touchpadID, report: report))
        }
    }

    func send(_ command: HelperCommand) {
        queue.async { [weak self] in
            guard let outPipe = self?.outPipe else { return }
            try? outPipe.__sendIORequest(with: NSMutableData(bytes: [command.byte], length: 1),
                                         bytesTransferred: nil, completionTimeout: 1)
        }
    }

    func stop() {
        queue.sync {
            // Releases queued by endRemote run first on this serial queue. Goodbye then tells the
            // tablet the Mac left; the accessory stays open, so without it the tile would stay Connected.
            if let outPipe {
                try? outPipe.__sendIORequest(with: NSMutableData(bytes: [HelperCommand.goodbye.byte], length: 1),
                                             bytesTransferred: nil, completionTimeout: Self.goodbyeTimeout)
            }
            if let device {
                _ = try? Self.control(device, .unregisterHID(id: Self.mouseID))
                _ = try? Self.control(device, .unregisterHID(id: Self.keyboardID))
                _ = try? Self.control(device, .unregisterHID(id: Self.touchpadID))
            }
            interface?.destroy()
            device?.destroy()
            inPipe = nil
            outPipe = nil
            interface = nil
            device = nil
        }
    }

    private func reportLost(_ reason: String, _ onLost: @Sendable (String) -> Void) {
        let first = queue.sync { () -> Bool in
            defer { lostReported = true }
            return !lostReported
        }
        if first {
            onLost(reason)
        }
    }

    /// Interface 0 of the accessory-mode device carries the data link (bulk IN and OUT).
    private func openDataLink() throws {
        guard let device else { throw UsbAccessoryError.linkMissing }
        let deviceID = Self.registryID(of: device.ioService)
        let service = Self.find("IOUSBHostInterface") { candidate in
            Self.property(candidate, "bInterfaceNumber") == 0 && Self.parentRegistryID(of: candidate) == deviceID
        }
        guard service != 0 else { throw UsbAccessoryError.linkMissing }
        let interface = try IOUSBHostInterface(__ioService: service, options: [], queue: nil, interestHandler: nil)
        self.interface = interface
        inPipe = (0x81...0x8F).lazy.compactMap { try? interface.copyPipe(withAddress: $0) }.first
        outPipe = (0x01...0x0F).lazy.compactMap { try? interface.copyPipe(withAddress: $0) }.first
    }

    /// Right after the tablet (re)appears, macOS is still matching drivers to it for a moment, so
    /// opening is retried for up to 2 s before concluding another program holds it.
    private static func open(_ service: io_service_t) throws -> IOUSBHostDevice {
        for _ in 0..<10 {
            if let device = try? IOUSBHostDevice(__ioService: service, options: [], queue: nil, interestHandler: nil) {
                return device
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        throw UsbAccessoryError.busy
    }

    private static func switchToAccessoryMode(_ service: io_service_t) throws {
        let device = try open(service)
        defer { device.destroy() }
        let version = AOARequest.protocolVersion(from: try control(device, .getProtocol))
        guard let version, version >= 2 else { throw UsbAccessoryError.protocolTooOld(version) }
        for (index, text) in AndroidUSB.identity.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            try control(device, .sendString(index, text))
        }
        try control(device, .start)
    }

    private static func waitForAccessoryMode() throws -> io_service_t {
        let deadline = Date().addingTimeInterval(reappearTimeout)
        while Date() < deadline {
            let service = findDevice { AndroidUSB.isAccessoryMode(vendor: $0, product: $1) }
            if service != 0 {
                return service
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        throw UsbAccessoryError.didNotReappear
    }

    @discardableResult
    private static func control(_ device: IOUSBHostDevice, _ request: AOARequest) throws -> [UInt8] {
        let setup = IOUSBDeviceRequest(
            bmRequestType: request.requestType, bRequest: request.request, wValue: request.value,
            wIndex: request.index, wLength: request.readLength > 0 ? request.readLength : UInt16(request.data.count))
        let buffer: NSMutableData? = if request.readLength > 0 {
            NSMutableData(length: Int(request.readLength))
        } else if request.data.isEmpty {
            nil
        } else {
            NSMutableData(bytes: request.data, length: request.data.count)
        }
        var transferred = 0
        try device.__send(setup, data: buffer, bytesTransferred: &transferred, completionTimeout: 1)
        guard request.readLength > 0, let buffer else { return [] }
        return Array(Data(bytes: buffer.bytes, count: transferred))
    }

    private static func findDevice(_ matches: (Int, Int) -> Bool) -> io_service_t {
        find("IOUSBHostDevice") { service in
            guard let vendor = property(service, "idVendor"), let product = property(service, "idProduct") else {
                return false
            }
            return matches(vendor, product)
        }
    }

    private static func find(_ className: String, where matches: (io_service_t) -> Bool) -> io_service_t {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS
        else { return 0 }
        defer { IOObjectRelease(iterator) }
        while case let candidate = IOIteratorNext(iterator), candidate != 0 {
            if matches(candidate) {
                return candidate
            }
            IOObjectRelease(candidate)
        }
        return 0
    }

    private static func property(_ service: io_service_t, _ key: String) -> Int? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
    }

    private static func stringProperty(_ service: io_service_t, _ key: String) -> String? {
        let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func registryID(of service: io_service_t) -> UInt64 {
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(service, &id)
        return id
    }

    private static func parentRegistryID(of service: io_service_t) -> UInt64? {
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(parent) }
        return registryID(of: parent)
    }
}
