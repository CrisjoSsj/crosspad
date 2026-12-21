// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Crosspad",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Crosspad", targets: ["Crosspad"]),
    ],
    targets: [
        // Pure logic: wire formats, HID reports, edge geometry and the bridge state machine.
        .target(name: "CrosspadCore"),
        // The Ordenar equipos window.
        .target(name: "CrosspadArrange", dependencies: ["CrosspadCore"]),
        // macOS and adb wiring: event tap, cursor control, scrcpy-server and helper sockets.
        .executableTarget(name: "Crosspad", dependencies: ["CrosspadCore", "CrosspadArrange"]),
        .testTarget(name: "CrosspadCoreTests", dependencies: ["CrosspadCore"]),
        .testTarget(name: "CrosspadTests", dependencies: ["Crosspad", "CrosspadCore"]),
    ]
)
