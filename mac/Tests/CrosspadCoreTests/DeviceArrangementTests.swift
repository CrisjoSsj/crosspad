import CoreGraphics
import Testing
@testable import CrosspadCore

@Suite("Where each device sits around the Mac's displays")
struct DeviceArrangementTests {
    // External display above, built-in display below and narrower.
    private let external = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let builtIn = CGRect(x: 298, y: 1080, width: 1470, height: 956)
    private let tabletSize = CGSize(width: 1000, height: 625)
    private let laptopSize = CGSize(width: 1300, height: 812)

    private func arrangement(
        tablet: DevicePlacement = .init(side: .right, centerY: 1600), laptop: DevicePlacement? = nil
    ) -> DeviceArrangement {
        var devices = [ArrangedDevice(id: "tablet", size: tabletSize, placement: tablet)]
        if let laptop { devices.append(ArrangedDevice(id: "laptop", size: laptopSize, placement: laptop)) }
        return DeviceArrangement(displays: [external, builtIn], devices: devices)
    }

    @Test("A device touches the display it sits beside, not the widest one")
    func touchesNeighbour() {
        #expect(arrangement().frame(of: "tablet") == CGRect(x: 1768, y: 1287.5, width: 1000, height: 625))
        let left = arrangement(tablet: .init(side: .left, centerY: 1600))
        #expect(left.frame(of: "tablet")?.maxX == 298)
    }

    @Test("Beside both displays it touches the one that sticks out more")
    func touchesOutermostWhenSpanningBoth() {
        #expect(arrangement(tablet: .init(side: .right, centerY: 1080)).frame(of: "tablet")?.minX == 1920)
    }

    @Test("A device is reached only from the display it sits beside, along its whole edge")
    func onlyFromTheDisplayBeside() {
        let besideBuiltIn = arrangement()
        #expect(besideBuiltIn.device(on: .right, of: builtIn, atHeight: 1090) == "tablet")
        #expect(besideBuiltIn.device(on: .right, of: builtIn, atHeight: 2030) == "tablet")
        #expect(besideBuiltIn.device(on: .right, of: external, atHeight: 1000) == nil)
        #expect(besideBuiltIn.device(on: .left, of: builtIn, atHeight: 1600) == nil)
        let besideExternal = arrangement(tablet: .init(side: .right, centerY: 540))
        #expect(besideExternal.device(on: .right, of: external, atHeight: 540) == "tablet")
        #expect(besideExternal.device(on: .right, of: builtIn, atHeight: 1600) == nil)
    }

    @Test("Placed between two displays it is reached from both")
    func betweenDisplays() {
        let between = arrangement(tablet: .init(side: .right, centerY: 1080))
        #expect(between.device(on: .right, of: external, atHeight: 540) == "tablet")
        #expect(between.device(on: .right, of: builtIn, atHeight: 1600) == "tablet")
        #expect(between.displaysBeside("tablet") == [external, builtIn])
    }

    @Test("Overlapping a display by less than a quarter does not count as beside it")
    func slightOverlap() {
        // 625 tall: a quarter is 156.25. Centred at 900 it covers 132.5 of the built-in display.
        #expect(arrangement(tablet: .init(side: .right, centerY: 900)).displaysBeside("tablet") == [external])
        #expect(arrangement(tablet: .init(side: .right, centerY: 930)).displaysBeside("tablet") == [external, builtIn])
    }

    @Test("Tablet and laptop on opposite sides are reached from their own side")
    func oppositeSides() {
        let both = arrangement(
            tablet: .init(side: .left, centerY: 1600), laptop: .init(side: .right, centerY: 1600))
        #expect(both.device(on: .left, of: builtIn, atHeight: 1600) == "tablet")
        #expect(both.device(on: .right, of: builtIn, atHeight: 1600) == "laptop")
    }

    @Test("Two devices beside one display: the one at that height, or else the nearest")
    func sameDisplayByHeight() {
        let tall = CGRect(x: 0, y: 0, width: 1920, height: 2000)
        let both = DeviceArrangement(displays: [tall], devices: [
            ArrangedDevice(id: "tablet", size: tabletSize, placement: .init(side: .right, centerY: 1600)),
            ArrangedDevice(id: "laptop", size: laptopSize, placement: .init(side: .right, centerY: 500)),
        ])
        #expect(both.device(on: .right, of: tall, atHeight: 500) == "laptop")
        #expect(both.device(on: .right, of: tall, atHeight: 1600) == "tablet")
        // The laptop ends at 906 and the tablet starts at 1287.5; the middle is 1096.75.
        #expect(both.device(on: .right, of: tall, atHeight: 1090) == "laptop")
        #expect(both.device(on: .right, of: tall, atHeight: 1100) == "tablet")
    }

    @Test("Dropping past the middle of the desktop changes the side")
    func dropChoosesSide() {
        #expect(arrangement().moving("tablet", toCenter: CGPoint(x: 100, y: 1500)).placement(of: "tablet")
            == DevicePlacement(side: .left, centerY: 1500))
        #expect(arrangement().moving("tablet", toCenter: CGPoint(x: 1900, y: 1500)).placement(of: "tablet")
            == DevicePlacement(side: .right, centerY: 1500))
    }

    @Test("A device dropped above or below the desktop stays beside it")
    func dropStaysBesideTheDesktop() {
        #expect(arrangement().moving("tablet", toCenter: CGPoint(x: 1900, y: -900)).placement(of: "tablet")?.centerY == 312.5)
        #expect(arrangement().moving("tablet", toCenter: CGPoint(x: 1900, y: 5000)).placement(of: "tablet")?.centerY == 1723.5)
    }

    @Test("Dropping on another device puts it right above or below")
    func dropDoesNotOverlap() throws {
        let both = arrangement(laptop: .init(side: .right, centerY: 500))
        for y in [450.0, 700.0] {
            let moved = both.moving("tablet", toCenter: CGPoint(x: 1900, y: y))
            let tablet = try #require(moved.frame(of: "tablet"))
            let laptop = try #require(moved.frame(of: "laptop"))
            #expect(tablet.maxY <= laptop.minY || tablet.minY >= laptop.maxY)
            #expect(moved.placement(of: "laptop") == both.placement(of: "laptop"))
        }
    }

    @Test("Unplugging a display keeps the device beside what is left")
    func displayUnplugged() {
        let alone = DeviceArrangement(
            displays: [CGRect(x: 0, y: 0, width: 1470, height: 956)],
            devices: [ArrangedDevice(id: "tablet", size: tabletSize, placement: .init(side: .right, centerY: 1600))])
        #expect(alone.frame(of: "tablet") == CGRect(x: 1470, y: 331, width: 1000, height: 625))
    }

    @Test("Unplugging a display does not change the stored placement")
    func storedPlacementSurvivesUnplug() {
        let stored = DevicePlacement(side: .right, centerY: 1600)
        let alone = DeviceArrangement(
            displays: [CGRect(x: 0, y: 0, width: 1470, height: 956)],
            devices: [ArrangedDevice(id: "tablet", size: tabletSize, placement: stored)])
        #expect(alone.devices[0].placement == stored)
        #expect(alone.placement(of: "tablet")?.centerY == 643.5)
    }

    @Test("A device taller than the desktop is centred on it")
    func tallerThanDesktop() {
        let small = DeviceArrangement(
            displays: [CGRect(x: 0, y: 0, width: 800, height: 600)],
            devices: [ArrangedDevice(id: "tablet", size: tabletSize, placement: .init(side: .right, centerY: 0))])
        #expect(small.placement(of: "tablet")?.centerY == 300)
    }

    @Test("A cursor coming from a device lands on the display it shares most height with")
    func displayFacingTheDevice() {
        let external = CGRect(x: 0, y: -1080, width: 1920, height: 1080)
        let laptop = CGRect(x: 200, y: 0, width: 1470, height: 956)
        func facing(_ centerY: Double) -> CGRect? {
            DeviceArrangement(displays: [external, laptop], devices: [
                ArrangedDevice(id: "pc", size: CGSize(width: 1440, height: 900), placement: .init(side: .right, centerY: centerY)),
            ]).displayFacing("pc")
        }
        #expect(facing(478) == laptop)
        #expect(facing(-540) == external)
        #expect(facing(-100) == external)
        #expect(facing(100) == laptop)
    }

    @Test("The default placement is the right of the main display, centred")
    func defaultPlacement() {
        #expect(DevicePlacement.standard(on: builtIn) == DevicePlacement(side: .right, centerY: 1558))
    }
}

@Suite("Two devices when there is room for one per side")
struct CrowdedArrangementTests {
    @Test("A device that does not fit beside the other goes to the free side")
    func goesToFreeSide() {
        let single = DeviceArrangement(displays: [CGRect(x: 0, y: 0, width: 1470, height: 956)], devices: [
            ArrangedDevice(id: "laptop", size: CGSize(width: 1300, height: 812), placement: .init(side: .right, centerY: 478)),
            ArrangedDevice(id: "tablet", size: CGSize(width: 1000, height: 625), placement: .init(side: .left, centerY: 478)),
        ])
        #expect(single.moving("tablet", toCenter: CGPoint(x: 1500, y: 478)).placement(of: "tablet")?.side == .left)
    }
}
