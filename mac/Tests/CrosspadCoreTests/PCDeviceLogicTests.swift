import CoreGraphics
import Testing
@testable import CrosspadCore

@Suite("PC as a shared device")
struct PCDeviceLogicTests {
    @Test("A crossing height becomes a fraction of the screen from 0 to 65535")
    func heightIsAFraction() {
        #expect(PCWire.height(0) == 0)
        #expect(PCWire.height(0.5) == 32768)
        #expect(PCWire.height(1) == 65535)
        #expect(abs(PCWire.fraction(32768) - 0.5) < 0.0001)
    }

    @Test("Mouse buttons keep the protocol bits")
    func buttonsMatchTheProtocol() {
        #expect(PCWire.buttons([.left, .right]) == 3)
        #expect(PCWire.buttons([]) == 0)
    }

    @Test("A whole HID report is sent as KEYS, with the reserved byte at 0")
    func keysAreWholeReports() {
        #expect(PCWire.keys([0x02, 0xFF, 0x04, 0, 0, 0, 0, 0]) == [0x02, 0x00, 0x04, 0, 0, 0, 0, 0])
    }

    @Test("Trackpad pixels become 1/120 of a notch and keep the remainder")
    func smoothScrollKeepsRemainder() {
        var scroll = PCScroll()
        let first = scroll.add(verticalPixels: 3, horizontalPixels: 0, momentum: false)
        #expect(first.vertical == 15)
        #expect(first.horizontal == 0)
        let second = scroll.add(verticalPixels: 1, horizontalPixels: 0, momentum: true)
        #expect(second.vertical == 5)
        #expect(scroll.remainder.vertical == 0)
    }

    @Test("Windows does not add its own momentum, so Mac momentum is kept")
    func momentumIsKept() {
        var scroll = PCScroll()
        let moved = scroll.add(verticalPixels: 24, horizontalPixels: -12, momentum: true)
        #expect(moved.vertical == 120)
        #expect(moved.horizontal == -60)
    }

    @Test("Wheel notches become whole 120-unit scrolls")
    func wheelNotches() {
        #expect(PCScroll.notches(vertical: 1, horizontal: -2) == (vertical: 120, horizontal: -240))
    }

    @Test("One wheel notch is 24 points, the same size the trackpad uses")
    func wheelNotchIsTwentyFourPoints() {
        #expect(PCScroll.pixels(forWheelLines: 1) == 24)
        #expect(PCScroll.pixels(forWheelLines: -2) == -48)
    }

    @Test("A continuous trackpad swipe is sent as pixels, not also as wheel notches")
    func continuousScrollUsesPixelsOnly() {
        #expect(!PCScroll.sendsWheelTicks(continuous: true))
        #expect(PCScroll.sendsWheelTicks(continuous: false))
    }

    @Test("Mac scroll keeps the vertical direction and flips CGEvent horizontal, which is positive to the left")
    func macScrollMatchesProtocolSigns() {
        let upRight = PCScroll.fromMac(vertical: 8, horizontal: -4)
        #expect(upRight.vertical == 8)
        #expect(upRight.horizontal == 4)
        let downLeft = PCScroll.fromMac(vertical: -3, horizontal: 6)
        #expect(downLeft.vertical == -3)
        #expect(downLeft.horizontal == -6)
    }

    @Test("Each keyboard report becomes its own KEYS frame, in order")
    func keyboardReportsStayInOrder() {
        let first: [UInt8] = [0x02, 0, 0x04, 0, 0, 0, 0, 0]
        let second: [UInt8] = [0x02, 0, 0, 0, 0, 0, 0, 0]
        #expect(PCKeyboard.frames(from: [first, second]) == [PCWire.keys(first), PCWire.keys(second)])
        #expect(PCKeyboard.frames(from: [first]) == [PCWire.keys(first)])
    }

    @Test("The first PC placement goes on the side the tablet does not use")
    func firstSideIsTheFreeOne() {
        #expect(PCPlacement.firstSide(tabletSide: .right) == .left)
        #expect(PCPlacement.firstSide(tabletSide: .left) == .right)
    }

    @Test("ENTERED width covers the Mac displays plus devices beyond them")
    func desktopWidthIncludesDevicesBeyond() {
        let mac = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let tablet = CGRect(x: -1000, y: 100, width: 1000, height: 625)
        #expect(PCDesktop.width(displays: [mac], devices: [tablet]) == 2440)
        #expect(PCDesktop.width(displays: [mac], devices: []) == 1440)
        let laptop = CGRect(x: 1440, y: 0, width: 1440, height: 900)
        #expect(PCDesktop.width(displays: [mac], devices: [tablet, laptop]) == 3880)
    }

    @Test("Until a PC is paired there is no arrangement row and the link stays off")
    func unpairedCostsNothing() {
        #expect(!PCPresence.showsRow(paired: false))
        #expect(!PCPresence.runsLink(paired: false, pairing: false))
        #expect(PCPresence.runsLink(paired: true, pairing: false))
        #expect(PCPresence.runsLink(paired: false, pairing: true))
        #expect(PCPresence.showsRow(paired: true))
    }

    @Test("Search lasts two minutes so the person can walk to the laptop")
    func searchLastsTwoMinutes() {
        #expect(PCLinkLimits.searchSeconds == 120)
    }

    @Test("The permission question names the laptop and offers both answers")
    func permissionCopy() {
        #expect(PCPermissionCopy.question(name: "Laptop de la sala")
            == "¿Permitir que Laptop de la sala controle esta Mac?")
        #expect(PCPermissionCopy.deny == "No permitir")
        #expect(PCPermissionCopy.allow == "Permitir")
    }

    @Test("The arrangement row uses the laptop name and a plain Spanish status")
    func arrangementStatus() {
        #expect(PCArrangementStatus.name("Laptop de la sala") == "Laptop de la sala")
        #expect(PCArrangementStatus.text(connected: true, main: .mac) == "Conectada")
        #expect(PCArrangementStatus.text(connected: false, main: .mac) == "Sin conexión")
        #expect(PCArrangementStatus.text(connected: true, main: .pc) == "Es el equipo principal")
    }
}
