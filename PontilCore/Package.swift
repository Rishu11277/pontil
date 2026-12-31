// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PontilCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "PontilCore", targets: ["PontilCore"]),
        .library(name: "PontilFilters", targets: ["PontilFilters"]),
        .executable(name: "filter-tool", targets: ["filter-tool"]),
    ],
    targets: [
        // Only needs Foundation, so it also builds and runs on Linux. Reading lists takes many small steps on text,
        // which are twenty times slower without optimization.
        .target(name: "PontilFilters", swiftSettings: [.unsafeFlags(["-O"])]),
        .executableTarget(name: "filter-tool", dependencies: ["PontilFilters"]),
        .testTarget(name: "PontilFiltersTests", dependencies: ["PontilFilters"]),
        .target(name: "PontilCore", dependencies: ["PontilFilters"], resources: [.process("Resources")]),
        .testTarget(name: "PontilCoreTests", dependencies: ["PontilCore"]),
    ],
    swiftLanguageModes: [.v6]
)
