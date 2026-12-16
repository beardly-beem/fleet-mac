// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FleetMac",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "FleetApp", targets: ["FleetApp"]),
        .executable(name: "fleet-bench", targets: ["FleetBench"]),
    ],
    targets: [
        // Card types and pure rules. No dependencies, no I/O.
        .target(name: "FleetModel"),
        // Talking to the board server.
        .target(name: "FleetAPI", dependencies: ["FleetModel"]),
        // Views. They call a store, never the server.
        .target(name: "FleetUI", dependencies: ["FleetModel"]),
        // App lifecycle, windows and system features. Sandbox serves its headless checks only.
        .executableTarget(name: "FleetApp", dependencies: ["FleetModel", "FleetAPI", "FleetUI", "Sandbox"]),
        // A throwaway copy of the board server for benchmarks, tests and checks.
        .target(name: "Sandbox", path: "bench/Sandbox"),
        // Speed benchmark: drives the web board against a sandbox copy of the server.
        .executableTarget(name: "FleetBench", dependencies: ["Sandbox"], path: "bench/Runner"),
        .testTarget(name: "FleetModelTests", dependencies: ["FleetModel"]),
        .testTarget(name: "FleetAPITests", dependencies: ["FleetAPI", "Sandbox"]),
        .testTarget(name: "FleetUITests", dependencies: ["FleetUI"]),
    ],
    swiftLanguageModes: [.v6]
)
