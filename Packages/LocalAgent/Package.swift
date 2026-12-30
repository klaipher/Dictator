// swift-tools-version:6.2

import PackageDescription

let deps: [(String, String)] = [
    ("DocumentXPC", "../../../../packages/DocumentXPC"),
    ("TelegramContext", "../../../../packages/TelegramContext"),
    ("AgentAccessibility", "../AgentAccessibility"),
    ("LockdownMode", "../../../../packages/LockdownMode"),
    ("TelegramLinks", "../../../../packages/TelegramLinks"),
]

let package = Package(
    name: "LocalAgent",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "LocalAgent", targets: ["LocalAgent"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../../../../packages/SharedCore"),
        .package(name: "HiddenChats", path: "../../../../packages/HiddenChats"),
        .package(name: "ImageDecodeXPC", path: "../../../../packages/ImageDecodeXPC"),
        .package(name: "Loom", path: "../../../../packages/Loom"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "LocalAgent",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "HiddenChats", package: "HiddenChats"),
                .product(name: "LoomAssetWire", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/LocalAgent",
            exclude: ["Resources/telegram-tools.json"],
            resources: [.copy("Resources/harness-marker.txt")]),
        .testTarget(
            name: "LocalAgentTests",
            dependencies: [
                "LocalAgent",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramLinks", package: "TelegramLinks"),
                .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
            ],
            path: "Tests/LocalAgentTests"),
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
