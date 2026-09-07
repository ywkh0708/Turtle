// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FocusCore",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
        .watchOS(.v10),
    ],
    products: [
        .library(name: "FocusCore", targets: ["FocusCore"]),
    ],
    targets: [
        .target(name: "FocusCore"),
        // Stopgap verification runnable with CLT only (XCTest needs full Xcode).
        // Remove once the XCTest suite can run under Xcode.
        .executableTarget(name: "FocusCoreSmoke", dependencies: ["FocusCore"]),
        .testTarget(name: "FocusCoreTests", dependencies: ["FocusCore"]),
    ]
)
