/// A USB control request of the Android Open Accessory protocol v2 (AOSP "Android Open
/// Accessory Protocol"): identify, switch to accessory mode, and drive HID devices without adb.
public struct AOARequest: Equatable, Sendable {
    public enum StringIndex: UInt16, Sendable {
        case manufacturer = 0, model, description, version, uri, serial
    }

    public let requestType: UInt8
    public let request: UInt8
    public let value: UInt16
    public let index: UInt16
    /// Bytes sent with an OUT request.
    public let data: [UInt8]
    /// Bytes expected back from an IN request.
    public let readLength: UInt16

    public init(requestType: UInt8, request: UInt8, value: UInt16, index: UInt16, data: [UInt8], readLength: UInt16 = 0) {
        self.requestType = requestType
        self.request = request
        self.value = value
        self.index = index
        self.data = data
        self.readLength = readLength
    }

    private static let vendorOut: UInt8 = 0x40
    private static let vendorIn: UInt8 = 0xC0

    public static let getProtocol = AOARequest(requestType: vendorIn, request: 51, value: 0, index: 0, data: [], readLength: 2)
    public static let start = AOARequest(requestType: vendorOut, request: 53, value: 0, index: 0, data: [])

    public static func sendString(_ index: StringIndex, _ text: String) -> AOARequest {
        AOARequest(requestType: vendorOut, request: 52, value: 0, index: index.rawValue, data: Array(text.utf8) + [0])
    }

    public static func registerHID(id: UInt16, descriptorLength: Int) -> AOARequest {
        AOARequest(requestType: vendorOut, request: 54, value: id, index: UInt16(descriptorLength), data: [])
    }

    public static func unregisterHID(id: UInt16) -> AOARequest {
        AOARequest(requestType: vendorOut, request: 55, value: id, index: 0, data: [])
    }

    /// The whole descriptor in one request; Crosspad's descriptors are far below the 64-byte-packet limits of EP0 transfers.
    public static func setHIDReportDescriptor(id: UInt16, descriptor: [UInt8]) -> AOARequest {
        AOARequest(requestType: vendorOut, request: 56, value: id, index: 0, data: descriptor)
    }

    public static func sendHIDEvent(id: UInt16, report: [UInt8]) -> AOARequest {
        AOARequest(requestType: vendorOut, request: 57, value: id, index: 0, data: report)
    }

    /// 1 means accessory only; 2 adds HID and audio. Crosspad needs 2.
    public static func protocolVersion(from bytes: [UInt8]) -> Int? {
        guard bytes.count >= 2 else { return nil }
        return Int(bytes[0]) | Int(bytes[1]) << 8
    }
}

/// Telling Android devices apart on the USB bus.
public enum AndroidUSB {
    public static let googleVendor = 0x18D1
    public static let accessoryProducts = 0x2D00...0x2D05

    /// The strings the tablet app's accessory filter matches (`res/xml/accessory_filter.xml`).
    public static let identity: [AOARequest.StringIndex: String] = [
        .manufacturer: "Crosspad",
        .model: "Crosspad",
        .description: "Crosspad for Mac",
        .version: "1",
        .uri: "https://github.com/",
        .serial: "0001",
    ]

    /// USB vendor ids of Android makers and of the chip makers behind most generic tablets.
    /// Only these are probed with AOA requests, so hubs, docks and network adapters are left alone.
    private static let androidVendors: Set<Int> = [
        0x18D1, // Google
        0x04E8, // Samsung
        0x2717, // Xiaomi
        0x22B8, // Motorola
        0x1004, // LG
        0x0FCE, // Sony
        0x0BB4, // HTC
        0x12D1, // Huawei
        0x17EF, // Lenovo
        0x2A70, // OnePlus
        0x22D9, // OPPO / realme
        0x2D95, // vivo
        0x0B05, // ASUS
        0x19D2, // ZTE
        0x2E04, // HMD (Nokia)
        0x1949, // Amazon
        0x0502, // Acer
        0x04DD, // Sharp
        0x2AE5, // Fairphone
        0x1BBB, // TCL / Alcatel
        0x2A45, // Meizu
        0x0E8D, // MediaTek
        0x05C6, // Qualcomm
        0x1782, // Unisoc / Spreadtrum
        0x2207, // Rockchip
        0x1F3A, // Allwinner
    ]

    public static func isAccessoryMode(vendor: Int, product: Int) -> Bool {
        vendor == googleVendor && accessoryProducts.contains(product)
    }

    public static func isCandidate(vendor: Int) -> Bool {
        androidVendors.contains(vendor)
    }
}

/// Limits USB resets of the tablet, so a tablet whose app never answers is not reset in a loop.
public struct ResetThrottle: Sendable {
    private let interval: Double
    private var lastReset: Double?

    public init(interval: Double) {
        self.interval = interval
    }

    /// Whether a reset may happen at `time` (seconds); records it when allowed.
    public mutating func allow(at time: Double) -> Bool {
        if let lastReset, time - lastReset < interval {
            return false
        }
        lastReset = time
        return true
    }
}
