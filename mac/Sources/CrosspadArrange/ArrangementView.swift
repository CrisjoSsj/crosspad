import AppKit
import CrosspadCore
import SwiftUI

public struct ArrangementDisplay: Identifiable {
    public let id: Int
    public let name: String
    public let frame: CGRect
    public let isMain: Bool
    public let wallpaper: NSImage?

    public init(id: Int, name: String, frame: CGRect, isMain: Bool, wallpaper: NSImage?) {
        self.id = id
        self.name = name
        self.frame = frame
        self.isMain = isMain
        self.wallpaper = wallpaper
    }
}

public struct ArrangementDevice: Identifiable {
    public let id: String
    public let name: String
    public let status: String
    public let isConnected: Bool
    public let symbol: String

    public init(
        id: String, name: String, status: String, isConnected: Bool, symbol: String = "ipad.landscape"
    ) {
        self.id = id
        self.name = name
        self.status = status
        self.isConnected = isConnected
        self.symbol = symbol
    }
}

/// Lets the person place the tablet around the Mac's displays, the way macOS arranges displays.
/// The tablet can be dragged, moved with the arrow keys or with its picker.
public struct ArrangementView: View {
    public let displays: [ArrangementDisplay]
    public let devices: [ArrangementDevice]
    public let arrangement: DeviceArrangement
    public let onChange: (DeviceArrangement) -> Void
    public let onDone: () -> Void

    /// Drawn placement. Kept locally so a drop can animate; parent updates replace it.
    @State private var drawn: DeviceArrangement
    @State private var drag: (id: String, offset: CGSize)?
    @FocusState private var focused: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let keyboardStep = 80.0

    public init(
        displays: [ArrangementDisplay], devices: [ArrangementDevice], arrangement: DeviceArrangement,
        onChange: @escaping (DeviceArrangement) -> Void, onDone: @escaping () -> Void
    ) {
        self.displays = displays
        self.devices = devices
        self.arrangement = arrangement
        self.onChange = onChange
        self.onDone = onDone
        _drawn = State(initialValue: arrangement)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Ordenar equipos").font(.title3.bold())
                Text("Arrastra cada equipo al lado de la Mac donde lo tienes. El cursor pasa por el borde azul; ponlo entre dos pantallas para usar las dos.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            canvas
                .frame(height: 340)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
            VStack(spacing: 0) {
                ForEach(devices) { device in
                    if device.id != devices.first?.id { Divider() }
                    row(for: device)
                }
            }
            HStack {
                Spacer()
                Button("Listo", action: onDone).keyboardShortcut(.defaultAction).controlSize(.large)
            }
        }
        .padding(20)
        .frame(width: 720)
        .onChange(of: arrangement) { _, updated in
            drawn = updated
        }
    }

    private var canvas: some View {
        GeometryReader { geometry in
            let map = CanvasMap(arrangement: drawn, size: geometry.size)
            ZStack(alignment: .topLeading) {
                ForEach(displays) { display in
                    place(DisplayTile(display: display, crossingSides: crossingSides(of: display)), at: map.rect(display.frame))
                }
                ForEach(devices) { device in
                    if let frame = drawn.frame(of: device.id) {
                        place(tile(for: device), at: map.rect(frame))
                            .offset(drag?.id == device.id ? drag?.offset ?? .zero : .zero)
                            .zIndex(drag?.id == device.id ? 1 : 0)
                            .gesture(dragGesture(for: device, frame: frame, scale: map.scale))
                    }
                }
            }
        }
    }

    private func place(_ tile: some View, at rect: CGRect) -> some View {
        tile.frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
    }

    private func tile(for device: ArrangementDevice) -> some View {
        DeviceTile(device: device, isActive: drag?.id == device.id || focused == device.id)
            .focusable()
            .focused($focused, equals: device.id)
            .focusEffectDisabled()
            .onMoveCommand { direction in
                switch direction {
                case .left: move(device.id, to: .left)
                case .right: move(device.id, to: .right)
                case .up: nudge(device.id, by: -Self.keyboardStep)
                case .down: nudge(device.id, by: Self.keyboardStep)
                @unknown default: break
                }
            }
            .accessibilityElement()
            .accessibilityLabel(device.name)
            .accessibilityValue(sideText(of: device.id))
            .accessibilityAction(named: "Poner a la izquierda de la Mac") { move(device.id, to: .left) }
            .accessibilityAction(named: "Poner a la derecha de la Mac") { move(device.id, to: .right) }
    }

    private func row(for device: ArrangementDevice) -> some View {
        HStack(spacing: 12) {
            Image(systemName: device.symbol).font(.title2).frame(width: 32)
                .foregroundStyle(device.isConnected ? .primary : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name).lineLimit(1).truncationMode(.middle)
                Text(device.status).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Picker("Lado de \(device.name)", selection: Binding(
                get: { drawn.placement(of: device.id)?.side ?? .standard },
                set: { move(device.id, to: $0) })
            ) {
                Text("Izquierda").tag(TabletSide.left)
                Text("Derecha").tag(TabletSide.right)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        .padding(.vertical, 10)
    }

    private func dragGesture(for device: ArrangementDevice, frame: CGRect, scale: Double) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { drag = (device.id, $0.translation) }
            .onEnded { value in
                drop(device.id, at: CGPoint(
                    x: frame.midX + value.translation.width / scale, y: frame.midY + value.translation.height / scale))
            }
    }

    private func move(_ id: String, to side: TabletSide) {
        guard let placement = drawn.placement(of: id), placement.side != side else { return }
        drop(id, at: CGPoint(
            x: side == .left ? drawn.desktop.minX : drawn.desktop.maxX, y: placement.centerY))
    }

    private func nudge(_ id: String, by step: Double) {
        guard let frame = drawn.frame(of: id) else { return }
        drop(id, at: CGPoint(x: frame.midX, y: frame.midY + step))
    }

    private func drop(_ id: String, at center: CGPoint) {
        let moved = drawn.moving(id, toCenter: center)
        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.32, dampingFraction: 0.82)) {
            drag = nil
            drawn = moved
        }
        onChange(moved)
    }

    private func crossingSides(of display: ArrangementDisplay) -> Set<TabletSide> {
        Set(devices.filter { drawn.displaysBeside($0.id).contains(display.frame) }
            .compactMap { drawn.placement(of: $0.id)?.side })
    }

    private func sideText(of id: String) -> String {
        drawn.placement(of: id)?.side == .left ? "A la izquierda de la Mac" : "A la derecha de la Mac"
    }
}

/// Fits the desktop and room for a device on each side into the canvas, without moving while
/// devices change side.
private struct CanvasMap {
    let scale: Double
    private let origin: CGPoint
    private static let margin = 20.0

    init(arrangement: DeviceArrangement, size: CGSize) {
        let widest = arrangement.devices.map(\.size.width).max() ?? 0
        let area = arrangement.desktop.insetBy(dx: -widest, dy: 0)
        scale = min((size.width - 2 * Self.margin) / area.width, (size.height - 2 * Self.margin) / area.height)
        origin = CGPoint(x: size.width / 2 - area.midX * scale, y: size.height / 2 - area.midY * scale)
    }

    func rect(_ frame: CGRect) -> CGRect {
        CGRect(x: origin.x + frame.minX * scale, y: origin.y + frame.minY * scale,
               width: frame.width * scale, height: frame.height * scale).insetBy(dx: 1, dy: 1)
    }
}

private struct DisplayTile: View {
    let display: ArrangementDisplay
    /// Edges the pointer can leave through, drawn so the person does not have to guess.
    let crossingSides: Set<TabletSide>

    var body: some View {
        ZStack(alignment: .bottom) {
            if let wallpaper = display.wallpaper {
                Color.clear.overlay { Image(nsImage: wallpaper).resizable().scaledToFill() }
            } else {
                Rectangle().fill(Color(nsColor: .systemGray).gradient)
            }
            if display.isMain {
                Rectangle().fill(.white.opacity(0.75)).frame(height: 7).frame(maxHeight: .infinity, alignment: .top)
            }
            Text(display.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.black.opacity(0.62), in: .capsule)
                .padding(6)
        }
        .overlay(alignment: .leading) { crossingEdge(.left) }
        .overlay(alignment: .trailing) { crossingEdge(.right) }
        .clipShape(.rect(cornerRadius: 7))
        .accessibilityElement()
        .accessibilityLabel("Pantalla de la Mac: \(display.name)")
        .accessibilityValue(crossingSides.isEmpty ? "" : "El cursor puede pasar a otro equipo desde aquí")
    }

    @ViewBuilder private func crossingEdge(_ side: TabletSide) -> some View {
        if crossingSides.contains(side) {
            Rectangle().fill(Color.crosspadLink).frame(width: 5)
        }
    }
}

private struct DeviceTile: View {
    let device: ArrangementDevice
    let isActive: Bool

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: device.symbol).font(.title2)
            Text(device.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(device.isConnected ? .white : .primary)
        .background(device.isConnected ? AnyShapeStyle(Color.crosspadLink) : AnyShapeStyle(.background), in: .rect(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(isActive ? Color.primary : Color.secondary.opacity(0.6),
                              style: StrokeStyle(lineWidth: isActive ? 2.5 : 1, dash: device.isConnected || isActive ? [] : [5, 4]))
        }
        .shadow(color: .black.opacity(isActive ? 0.35 : 0), radius: 8, y: 3)
        .contentShape(.rect)
    }
}

private extension Color {
    /// A connected device and the edge that leads to it share one colour; the window text names it.
    static let crosspadLink = Color(red: 0.04, green: 0.36, blue: 0.80)
}
