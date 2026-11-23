// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MouseCraft",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "MouseCraft", targets: ["MouseCraft"]),
    ],
    targets: [
        // Logique pure (sans event tap) : testable avec `swift test`.
        .target(name: "MouseCraftCore"),
        // L'application menu bar : event tap, actions système, interface SwiftUI.
        .executableTarget(
            name: "MouseCraft",
            dependencies: ["MouseCraftCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(name: "MouseCraftCoreTests", dependencies: ["MouseCraftCore"]),
    ]
)
