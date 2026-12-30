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

// The language features Swift 7 turns on by default, and the warnings that are errors, tests included.
for target in package.targets where [.regular, .executable, .test].contains(target.type) {
    var settings = target.swiftSettings ?? []
    settings += [
        "ExistentialAny", "InternalImportsByDefault", "MemberImportVisibility", "NonisolatedNonsendingByDefault",
        "InferIsolatedConformances", "ImmutableWeakCaptures",
    ].map { .enableUpcomingFeature($0) }
    // A new use of one of these is an error. A deprecated call that stays says why at its declaration (@diagnose).
    settings += [
        "DeprecatedDeclaration", "ExistentialAny", "ImplicitStrongCapture", "NoUsage", "SendableClosureCaptures",
        "UnnecessaryEffectMarker", "VariableNeverMutated",
    ].map { .treatWarning($0, as: .error) }
    target.swiftSettings = settings
}
