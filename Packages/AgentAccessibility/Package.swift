// swift-tools-version:6.2

import PackageDescription

let package = Package(
    name: "AgentAccessibility",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "AgentAccessibility", targets: ["AgentAccessibility"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../../../../packages/SharedCore"),
    ],
    targets: [
        .target(
            name: "AgentAccessibility",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/AgentAccessibility"),
        .testTarget(
            name: "AgentAccessibilityTests",
            dependencies: ["AgentAccessibility"],
            path: "Tests/AgentAccessibilityTests"),
    ]
)

// Swift 6 with strict memory safety. Without the dynamic isolation checks: a main actor closure handed to a Swift 5
// or C API that calls it on another queue would trap at run time. Test targets keep the Swift 5 mode.
for target in package.targets where [.regular, .executable].contains(target.type) {
    target.swiftSettings = (target.swiftSettings ?? []) + [
        .swiftLanguageMode(.v6),
        .strictMemorySafety(),
        .treatWarning("StrictMemorySafety", as: .error),
        .unsafeFlags(["-Xfrontend", "-disable-dynamic-actor-isolation"]),
    ]
}
package.swiftLanguageModes = [.v5]
