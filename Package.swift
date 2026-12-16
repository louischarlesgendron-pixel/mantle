// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Mantle",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Mantle", targets: ["Mantle"]),
        .executable(name: "MantleFanHelper", targets: ["MantleFanHelper"]),
        .library(name: "MantleCore", targets: ["MantleCore"]),
    ],
    targets: [
        // Pure feature logic. No AppKit, no IOKit. Everything here is unit tested.
        .target(name: "MantleCore"),
        // Tiny C bridge to the AppleSMC user client (temperatures and fans).
        .target(name: "CSMC", linkerSettings: [.linkedFramework("IOKit")]),
        // Thin macOS adapters (Mach, IOKit, AppKit, Accessibility, Carbon hot keys, SMC).
        .target(name: "MantleSystem", dependencies: ["MantleCore", "CSMC"]),
        // The SwiftUI menu bar app.
        .executableTarget(name: "Mantle", dependencies: ["MantleCore", "MantleSystem"]),
        // Root LaunchDaemon that writes fan speeds. Optional, installed separately.
        .executableTarget(name: "MantleFanHelper", dependencies: ["MantleCore", "MantleSystem"]),
        // Read-only hardware report: `swift run MantleDiag`.
        .executableTarget(name: "MantleDiag", dependencies: ["MantleCore", "MantleSystem"]),
        .testTarget(name: "MantleCoreTests", dependencies: ["MantleCore"]),
        .testTarget(name: "MantleSystemTests", dependencies: ["MantleSystem", "MantleCore"]),
    ]
)
