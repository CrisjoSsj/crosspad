import CoreGraphics
import Testing
@testable import CrosspadCore

@Suite("Which device a free edge push reaches")
struct MacCrossingTests {
    private let display = CGRect(x: 0, y: 0, width: 1470, height: 956)
    private let tabletSize = CGSize(width: 1000, height: 625)

    private func arrangement(side: TabletSide) -> DeviceArrangement {
        DeviceArrangement(
            displays: [display],
            devices: [ArrangedDevice(
                id: MacCrossing.tabletID, size: tabletSize,
                placement: .init(side: side, centerY: display.midY))])
    }

    private func crossing(on side: TabletSide) -> MacEdgeCrossing {
        MacEdgeCrossing(y: 0.5, display: display, side: side)
    }

    @Test("A push on the side where the tablet sits reaches the tablet")
    func reachesTabletOnItsSide() {
        #expect(MacCrossing.deviceID(
            arrangement: arrangement(side: .right), crossing: crossing(on: .right), buttonHeld: false)
            == MacCrossing.tabletID)
        #expect(MacCrossing.deviceID(
            arrangement: arrangement(side: .left), crossing: crossing(on: .left), buttonHeld: false)
            == MacCrossing.tabletID)
    }

    @Test("A push on a side with no device does nothing")
    func emptySideDoesNothing() {
        #expect(MacCrossing.deviceID(
            arrangement: arrangement(side: .right), crossing: crossing(on: .left), buttonHeld: false) == nil)
    }

    @Test("A held mouse button does not cross, even when a device is on that side")
    func heldButtonDoesNotCross() {
        #expect(MacCrossing.deviceID(
            arrangement: arrangement(side: .right), crossing: crossing(on: .right), buttonHeld: true) == nil)
    }
}

@Suite("Status and name of the tablet in Ordenar equipos")
struct TabletArrangementStatusTests {
    @Test("Each combination of sharing, pause, link and transport has its own text")
    func statusTexts() {
        #expect(TabletArrangementStatus.text(
            sharingOn: false, pause: nil, connected: true, wireless: false) == "Crosspad está desactivado")
        #expect(TabletArrangementStatus.text(
            sharingOn: true, pause: .switchedOff, connected: true, wireless: false) == "Desactivada en la tablet")
        #expect(TabletArrangementStatus.text(
            sharingOn: true, pause: .serviceMissing, connected: true, wireless: false)
            == "Falta activar Accesibilidad en la tablet")
        #expect(TabletArrangementStatus.text(
            sharingOn: true, pause: nil, connected: false, wireless: false) == "Sin conexión")
        #expect(TabletArrangementStatus.text(
            sharingOn: true, pause: nil, connected: true, wireless: false) == "Conectada por cable")
        #expect(TabletArrangementStatus.text(
            sharingOn: true, pause: nil, connected: true, wireless: true) == "Conectada por Wi‑Fi")
        #expect(TabletArrangementStatus.text(
            sharingOn: true, pause: nil, connected: false, wireless: true,
            missing: TabletLinkChooser.missingStatus(for: .wifiOnly))
            == "Activa la Depuración inalámbrica en la tablet, en la misma red Wi‑Fi")
    }

    @Test("Sharing off wins over a paused or missing tablet")
    func sharingOffWins() {
        #expect(TabletArrangementStatus.text(
            sharingOn: false, pause: .serviceMissing, connected: false, wireless: true) == "Crosspad está desactivado")
    }

    @Test("A missing or blank name falls back to Tablet")
    func nameFallback() {
        #expect(TabletArrangementStatus.name(nil) == "Tablet")
        #expect(TabletArrangementStatus.name("  ") == "Tablet")
        #expect(TabletArrangementStatus.name("Redmi Pad 2 Pro") == "Redmi Pad 2 Pro")
    }
}
