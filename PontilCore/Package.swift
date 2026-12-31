// swift-tools-version: 6.2
import PackageDescription

// Pontil itself needs a Mac. The filter engine does not, so its tests can also run on Linux.
#if os(macOS)
let macTargets: [Target] = [
    .target(name: "PontilCore", dependencies: ["PontilFilters"], resources: [.process("Resources")]),
    .testTarget(name: "PontilCoreTests", dependencies: ["PontilCore"]),
]
let macProducts: [Product] = [.library(name: "PontilCore", targets: ["PontilCore"])]
#else
let macTargets: [Target] = []
let macProducts: [Product] = []
#endif

let package = Package(
    name: "PontilCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "PontilFilters", targets: ["PontilFilters"]),
        .executable(name: "filter-tool", targets: ["filter-tool"]),
    ] + macProducts,
    targets: [
        // Only needs Foundation, so it also builds and runs on Linux. Reading lists takes many small steps on text,
        // which are twenty times slower without optimization.
        .target(name: "PontilFilters", swiftSettings: [.unsafeFlags(["-O"])]),
        .executableTarget(name: "filter-tool", dependencies: ["PontilFilters"]),
        .testTarget(name: "PontilFiltersTests", dependencies: ["PontilFilters"]),
    ] + macTargets,
    swiftLanguageModes: [.v6]
)
