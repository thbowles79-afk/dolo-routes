// swift-tools-version: 6.0
// SkiCore: platform-independent model, routing and guidance for Dolo Routes.
// No UIKit/MapKit/CoreLocation here, so it builds and tests with plain `swift test`
// on macOS (and Linux), which keeps the most important logic fast to verify.
import PackageDescription

let package = Package(
    name: "SkiCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "SkiCore", targets: ["SkiCore"]),
    ],
    targets: [
        .target(name: "SkiCore"),
        .testTarget(
            name: "SkiCoreTests",
            dependencies: ["SkiCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
