// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PontilCore",
    platforms: [.macOS(.v26)],
    products: [.library(name: "PontilCore", targets: ["PontilCore"])],
    targets: [
        .target(name: "PontilCore", resources: [.process("Resources")]),
        .testTarget(name: "PontilCoreTests", dependencies: ["PontilCore"]),
    ],
    swiftLanguageModes: [.v6]
)
