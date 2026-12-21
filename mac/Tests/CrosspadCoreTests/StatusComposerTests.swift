import Testing
@testable import CrosspadCore

@Suite("Menu status composed from every device")
struct StatusComposerTests {
    private let tabletReady = DeviceMenuStatus(
        id: "tablet", hasCursor: false, usingText: "Usando la tablet · Control+Opción+Esc para volver",
        problemText: nil, waitingText: nil, readyEdge: "derecho")

    @Test("Sharing off is Desactivado, even if a device is ready")
    func sharingOff() {
        #expect(StatusComposer.line(sharingOn: false, devices: [tabletReady]) == "Desactivado")
    }

    @Test("With only the tablet, Listo keeps today's edge text", arguments: [
        ("derecho", "Listo: lleva el cursor al borde derecho"),
        ("izquierdo", "Listo: lleva el cursor al borde izquierdo"),
    ])
    func tabletOnlyReady(edge: String, expected: String) {
        let tablet = DeviceMenuStatus(
            id: "tablet", hasCursor: false, usingText: "Usando la tablet · Control+Opción+Esc para volver",
            problemText: nil, waitingText: nil, readyEdge: edge)
        #expect(StatusComposer.line(sharingOn: true, devices: [tablet]) == expected)
    }

    @Test("With only the tablet, using, pause, search and reconnect texts stay as today", arguments: [
        DeviceMenuStatus(
            id: "tablet", hasCursor: true, usingText: "Usando la tablet · Control+Opción+Esc para volver",
            problemText: nil, waitingText: nil, readyEdge: nil),
        DeviceMenuStatus(
            id: "tablet", hasCursor: false, usingText: "Usando la tablet · Control+Opción+Esc para volver",
            problemText: "Activa Crosspad en Accesibilidad en la tablet", waitingText: nil, readyEdge: nil),
        DeviceMenuStatus(
            id: "tablet", hasCursor: false, usingText: "Usando la tablet · Control+Opción+Esc para volver",
            problemText: nil, waitingText: "Buscando la tablet…", readyEdge: nil),
        DeviceMenuStatus(
            id: "tablet", hasCursor: false, usingText: "Usando la tablet · Control+Opción+Esc para volver",
            problemText: nil, waitingText: "Sin conexión con la tablet. Reintentando…", readyEdge: nil),
        DeviceMenuStatus(
            id: "tablet", hasCursor: false, usingText: "Usando la tablet · Control+Opción+Esc para volver",
            problemText: "Conecta la tablet por cable una vez para poder usar el Wi‑Fi",
            waitingText: nil, readyEdge: nil),
    ])
    func tabletOnlyOtherTexts(status: DeviceMenuStatus) {
        let expected = status.hasCursor ? status.usingText!
            : status.problemText ?? status.waitingText!
        #expect(StatusComposer.line(sharingOn: true, devices: [status]) == expected)
    }

    @Test("The device that has the cursor is named first, ahead of another device's problem")
    func cursorHolderFirst() {
        let usingPC = DeviceMenuStatus(
            id: "pc", hasCursor: true, usingText: "Usando el PC · Control+Opción+Esc para volver",
            problemText: nil, waitingText: nil, readyEdge: nil)
        let tabletProblem = DeviceMenuStatus(
            id: "tablet", hasCursor: false, usingText: "Usando la tablet · Control+Opción+Esc para volver",
            problemText: "Activa Crosspad en Accesibilidad en la tablet", waitingText: nil, readyEdge: nil)
        #expect(StatusComposer.line(sharingOn: true, devices: [tabletProblem, usingPC])
            == "Usando el PC · Control+Opción+Esc para volver")
    }

    @Test("A problem the person can fix comes before Listo")
    func problemBeforeReady() {
        let pcReady = DeviceMenuStatus(
            id: "pc", hasCursor: false, usingText: "Usando el PC · Control+Opción+Esc para volver",
            problemText: nil, waitingText: nil, readyEdge: "izquierdo")
        let tabletProblem = DeviceMenuStatus(
            id: "tablet", hasCursor: false, usingText: "Usando la tablet · Control+Opción+Esc para volver",
            problemText: "Activa Crosspad en Accesibilidad en la tablet", waitingText: nil, readyEdge: nil)
        #expect(StatusComposer.line(sharingOn: true, devices: [pcReady, tabletProblem])
            == "Activa Crosspad en Accesibilidad en la tablet")
    }

    @Test("Listo names every edge that leads somewhere")
    func readyEdgesTogether() {
        let pc = DeviceMenuStatus(
            id: "pc", hasCursor: false, usingText: "Usando el PC · Control+Opción+Esc para volver",
            problemText: nil, waitingText: nil, readyEdge: "izquierdo")
        #expect(StatusComposer.line(sharingOn: true, devices: [tabletReady, pc])
            == "Listo: lleva el cursor al borde derecho o izquierdo")
    }

    @Test("Waiting is shown only when no device is ready and none has a problem")
    func waitingWhenNothingReady() {
        let searching = DeviceMenuStatus(
            id: "tablet", hasCursor: false, usingText: "Usando la tablet · Control+Opción+Esc para volver",
            problemText: nil, waitingText: "Buscando la tablet…", readyEdge: nil)
        let pcReady = DeviceMenuStatus(
            id: "pc", hasCursor: false, usingText: "Usando el PC · Control+Opción+Esc para volver",
            problemText: nil, waitingText: nil, readyEdge: "izquierdo")
        #expect(StatusComposer.line(sharingOn: true, devices: [searching]) == "Buscando la tablet…")
        #expect(StatusComposer.line(sharingOn: true, devices: [searching, pcReady])
            == "Listo: lleva el cursor al borde izquierdo")
    }
}
