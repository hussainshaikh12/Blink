// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Blink",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Blink", targets: ["Blink"]),
    ],
    targets: [
        // Pure, UI-free scheduling logic. Unit tested.
        .target(name: "BlinkCore"),
        // The macOS menu bar app.
        .executableTarget(name: "Blink", dependencies: ["BlinkCore"]),
        .testTarget(name: "BlinkCoreTests", dependencies: ["BlinkCore"]),
    ]
)
