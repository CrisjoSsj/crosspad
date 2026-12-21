import CoreGraphics

/// Where the person put a device: the side of the Mac and the height of its centre, in the Mac's
/// global display coordinates (origin at the top left, like `CGEvent.location`).
public struct DevicePlacement: Equatable, Codable, Sendable {
    public var side: TabletSide
    public var centerY: Double

    public init(side: TabletSide, centerY: Double) {
        self.side = side
        self.centerY = centerY
    }

    /// Right of the Mac, centred on the main display.
    public static func standard(on display: CGRect) -> DevicePlacement {
        DevicePlacement(side: .right, centerY: display.midY)
    }
}

public struct ArrangedDevice: Equatable, Sendable {
    public let id: String
    /// Size to draw it with, on the same scale as the Mac's displays.
    public let size: CGSize
    public var placement: DevicePlacement

    public init(id: String, size: CGSize, placement: DevicePlacement) {
        self.id = id
        self.size = size
        self.placement = placement
    }
}

/// The Mac's displays with the other devices beside them, like the arrangement in macOS Displays
/// settings. It decides which device the pointer reaches when it is pushed past a side.
public struct DeviceArrangement: Equatable, Sendable {
    public let displays: [CGRect]
    public private(set) var devices: [ArrangedDevice]

    public init(displays: [CGRect], devices: [ArrangedDevice]) {
        precondition(!displays.isEmpty, "DeviceArrangement needs at least one display")
        self.displays = displays
        self.devices = devices
    }

    public var desktop: CGRect {
        displays.dropFirst().reduce(displays[0]) { $0.union($1) }
    }

    /// The placement kept beside the current desktop. The stored one is not changed, so the device
    /// goes back to its place when an unplugged display returns.
    public func placement(of id: String) -> DevicePlacement? {
        devices.first { $0.id == id }.map(effectivePlacement)
    }

    public func frame(of id: String) -> CGRect? {
        devices.first { $0.id == id }.map(frame)
    }

    /// The device reached by leaving `display` on that side: only devices beside that display, as
    /// drawn. Its whole edge counts, so with several the one at that height or the nearest is chosen.
    public func device(on side: TabletSide, of display: CGRect, atHeight height: Double) -> String? {
        devices.filter { $0.placement.side == side && isBeside($0, display) }
            .min { distance(from: height, to: $0) < distance(from: height, to: $1) }?.id
    }

    /// The displays whose edge leads to the device. Between two displays, both do.
    public func displaysBeside(_ id: String) -> [CGRect] {
        guard let device = devices.first(where: { $0.id == id }) else { return [] }
        return displays.filter { isBeside(device, $0) }
    }

    /// The display a cursor coming from the device lands on: the one it shares most of its height with.
    public func displayFacing(_ id: String) -> CGRect? {
        guard let device = frame(of: id) else { return nil }
        return displaysBeside(id).max { shared(device, $0) < shared(device, $1) }
    }

    private func shared(_ frame: CGRect, _ display: CGRect) -> Double {
        min(frame.maxY, display.maxY) - max(frame.minY, display.minY)
    }

    /// The arrangement after dropping a device with its centre at `center`.
    public func moving(_ id: String, toCenter center: CGPoint) -> DeviceArrangement {
        guard let index = devices.firstIndex(where: { $0.id == id }) else { return self }
        let side: TabletSide = center.x < desktop.midX ? .left : .right
        var moved = self
        moved.devices[index].placement = freePlacement(for: devices[index], side: side, centerY: center.y)
            ?? freePlacement(for: devices[index], side: side.returnEdge, centerY: center.y)
            ?? DevicePlacement(side: side, centerY: clamped(center.y, height: devices[index].size.height))
        return moved
    }

    /// The nearest height on that side where the device does not cover another one.
    private func freePlacement(for device: ArrangedDevice, side: TabletSide, centerY: Double) -> DevicePlacement? {
        let half = Double(device.size.height) / 2
        let wanted = clamped(centerY, height: device.size.height)
        let neighbours = devices.filter { $0.id != device.id && $0.placement.side == side }.map(frame)
        let candidates: [Double] = [wanted] + neighbours.flatMap { frame -> [Double] in
            [frame.minY - half, frame.maxY + half]
        }
        return candidates
            .filter { candidate in
                clamped(candidate, height: device.size.height) == candidate
                    && neighbours.allSatisfy { candidate + half <= $0.minY || candidate - half >= $0.maxY }
            }
            .min { abs($0 - wanted) < abs($1 - wanted) }
            .map { DevicePlacement(side: side, centerY: $0) }
    }

    private func effectivePlacement(_ device: ArrangedDevice) -> DevicePlacement {
        DevicePlacement(
            side: device.placement.side, centerY: clamped(device.placement.centerY, height: device.size.height))
    }

    private func frame(_ device: ArrangedDevice) -> CGRect {
        let top = effectivePlacement(device).centerY - device.size.height / 2
        let beside = displays.filter { $0.minY < top + device.size.height && $0.maxY > top }
        let x = switch device.placement.side {
        case .left: (beside.map(\.minX).min() ?? desktop.minX) - device.size.width
        case .right: beside.map(\.maxX).max() ?? desktop.maxX
        }
        return CGRect(origin: CGPoint(x: x, y: top), size: device.size)
    }

    /// Sharing at least a quarter of the shorter height, so brushing a display does not count.
    private func isBeside(_ device: ArrangedDevice, _ display: CGRect) -> Bool {
        let frame = frame(device)
        return shared(frame, display) >= min(frame.height, display.height) / 4
    }

    private func distance(from height: Double, to device: ArrangedDevice) -> Double {
        let frame = frame(device)
        return max(frame.minY - height, height - frame.maxY, 0)
    }

    private func clamped(_ centerY: Double, height: Double) -> Double {
        let half = height / 2
        guard height < desktop.height else { return desktop.midY }
        return min(max(centerY, desktop.minY + half), desktop.maxY - half)
    }
}
