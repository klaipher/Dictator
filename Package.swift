// swift-tools-version:6.2
import Foundation
import PackageDescription

let packagesDir = ProcessInfo.processInfo.environment["DICTATOR_PACKAGES_DIR"] ?? "../../packages"

let package = Package(
    name: "AgentHarness",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "HarnessCore", targets: ["HarnessCore"]),
        .executable(name: "agent-harness", targets: ["AgentHarness"]),
        .executable(name: "AgentHarnessApp", targets: ["AgentHarnessApp"]),
        .executable(name: "dictator", targets: ["DictatorTool"])
    ],
    dependencies: [
        .package(name: "ColorPalette", path: "\(packagesDir)/ColorPalette"),
        .package(name: "NeuralActivityViews", path: "\(packagesDir)/NeuralActivityViews"),
        .package(name: "Loom", path: "\(packagesDir)/Loom"),
        .package(name: "LoomWidgets", path: "\(packagesDir)/LoomWidgets"),
        .package(name: "LoomCompilerXPC", path: "\(packagesDir)/LoomCompilerXPC"),
    ],
    targets: [
        .executableTarget(name: "LoomCompileService", dependencies: [.product(name: "LoomCompilerServer", package: "LoomCompilerXPC")], swiftSettings: [.unsafeFlags(["-Onone"])]),
        .target(
            name: "HarnessObjC"
        ),
        .target(
            name: "LoomWidgetKit",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomWidgets", package: "LoomWidgets"),
                .product(name: "Loom3D", package: "Loom"),
                .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
            ],
            resources: [.copy("Resources/Examples"), .copy("Resources/loom-widgets.md")]
        ),
        .target(
            name: "HarnessCore",
            dependencies: ["HarnessObjC", "LoomWidgetKit"],
            resources: [.process("Resources")],
            linkerSettings: [
                .linkedFramework("Virtualization"),
                .linkedFramework("Security")
            ]
        ),
        .executableTarget(
            name: "AgentHarness",
            dependencies: ["HarnessCore"]
        ),
        .target(
            name: "DictatorSetup"
        ),
        .executableTarget(
            name: "DictatorTool",
            dependencies: ["DictatorSetup"]
        ),
        .executableTarget(
            name: "AgentHarnessApp",
            dependencies: [
                "HarnessCore",
                "DictatorSetup",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "NeuralActivityViews", package: "NeuralActivityViews"),
                .product(name: "ColorPalette", package: "ColorPalette")
            ],
            resources: [.process("Resources"), .copy("LoomScreens")]
        ),
        .testTarget(
            name: "HarnessCoreTests",
            dependencies: ["HarnessCore", "DictatorSetup", "LoomWidgetKit", .product(name: "LoomCompilerServer", package: "LoomCompilerXPC")]
        ),
        .testTarget(
            name: "AgentHarnessAppTests",
            dependencies: [
                "AgentHarnessApp",
                "HarnessCore",
                "DictatorSetup",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomUI", package: "Loom")
            ]
        )
    ]
)

// The targets of this package stay in the Swift 5 mode (tools 6.2 would make Swift 6 the default).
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

for target in package.targets where target.name == "HarnessObjC" {
    target.cSettings = (target.cSettings ?? []) + [.unsafeFlags(["-Werror=deprecated-declarations"])]
}
