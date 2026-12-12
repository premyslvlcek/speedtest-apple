// swift-tools-version: 6.3

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances")
]

let composableArchitecture = Target.Dependency.product(
    name: "ComposableArchitecture",
    package: "swift-composable-architecture"
)
let dependencies = Target.Dependency.product(name: "Dependencies", package: "swift-dependencies")
let dependenciesMacros = Target.Dependency.product(name: "DependenciesMacros", package: "swift-dependencies")
let dependenciesTestSupport = Target.Dependency.product(
    name: "DependenciesTestSupport",
    package: "swift-dependencies"
)
let clocks = Target.Dependency.product(name: "Clocks", package: "swift-clocks")
let concurrencyExtras = Target.Dependency.product(name: "ConcurrencyExtras", package: "swift-concurrency-extras")
let sqliteData = Target.Dependency.product(name: "SQLiteData", package: "sqlite-data")

let package = Package(
    name: "LopecastPackage",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ICMP", targets: ["ICMP"]),
        .library(name: "IPerf3", targets: ["IPerf3"]),
        .library(name: "LopecastKit", targets: ["LopecastKit"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"]),
        .library(name: "HistoryFeature", targets: ["HistoryFeature"]),
        .library(name: "Persistence", targets: ["Persistence"]),
        .library(name: "ProFeature", targets: ["ProFeature"]),
        .library(name: "ServeFeature", targets: ["ServeFeature"]),
        .library(name: "ServersFeature", targets: ["ServersFeature"]),
        .library(name: "LopecastFeature", targets: ["LopecastFeature"])
    ],
    dependencies: [
        .package(
            url: "https://github.com/pointfreeco/swift-composable-architecture",
            from: "1.26.2",
            traits: ["ComposableArchitecture2Deprecations"]
        ),
        .package(url: "https://github.com/pointfreeco/swift-dependencies", from: "1.17.1"),
        .package(url: "https://github.com/pointfreeco/swift-clocks", from: "1.1.1"),
        .package(url: "https://github.com/pointfreeco/swift-concurrency-extras", from: "1.4.1"),
        .package(url: "https://github.com/pointfreeco/sqlite-data", from: "1.13.0")
    ],
    targets: [
        .target(
            name: "ICMP",
            swiftSettings: swiftSettings
        ),
        .target(
            name: "IPerf3",
            swiftSettings: swiftSettings
        ),
        .target(
            name: "LopecastKit",
            dependencies: ["ICMP", "IPerf3", dependencies, dependenciesMacros],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "DesignSystem",
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "HistoryFeature",
            dependencies: [
                "DesignSystem",
                "Persistence",
                "ProFeature",
                "LopecastKit",
                composableArchitecture,
                dependencies,
                dependenciesMacros,
                sqliteData
            ],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "Persistence",
            dependencies: ["LopecastKit", sqliteData, dependencies, dependenciesMacros, concurrencyExtras],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "ProFeature",
            dependencies: ["DesignSystem", composableArchitecture, dependencies, dependenciesMacros],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "ServersFeature",
            dependencies: [
                "Persistence",
                "DesignSystem",
                "ProFeature",
                "LopecastKit",
                composableArchitecture,
                sqliteData
            ],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "ServeFeature",
            dependencies: [
                "DesignSystem",
                "HistoryFeature",
                "Persistence",
                "ProFeature",
                "LopecastKit",
                composableArchitecture
            ],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "LopecastFeature",
            dependencies: [
                "HistoryFeature",
                "ServeFeature",
                "Persistence",
                "ProFeature",
                "ServersFeature",
                "DesignSystem",
                "LopecastKit",
                "ICMP",
                composableArchitecture
            ],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "TestSupport",
            dependencies: [concurrencyExtras],
            path: "Tests/TestSupport",
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "ICMPTests",
            dependencies: ["ICMP", "TestSupport", clocks],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "IPerf3Tests",
            dependencies: ["IPerf3", "TestSupport", clocks],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "LopecastKitTests",
            dependencies: [
                "LopecastKit",
                "ICMP",
                "IPerf3",
                "TestSupport",
                clocks,
                concurrencyExtras,
                dependenciesTestSupport
            ],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "DesignSystemTests",
            dependencies: ["DesignSystem"],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "HistoryFeatureTests",
            dependencies: [
                "HistoryFeature",
                "Persistence",
                "ProFeature",
                "LopecastKit",
                "TestSupport",
                composableArchitecture,
                dependenciesTestSupport,
                sqliteData
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "PersistenceTests",
            dependencies: ["Persistence", dependenciesTestSupport, sqliteData],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "ProFeatureTests",
            dependencies: ["ProFeature", "TestSupport", composableArchitecture, dependenciesTestSupport],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "ServersFeatureTests",
            dependencies: [
                "ServersFeature",
                "Persistence",
                "ProFeature",
                "LopecastKit",
                "TestSupport",
                composableArchitecture,
                dependenciesTestSupport,
                sqliteData
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "ServeFeatureTests",
            dependencies: [
                "ServeFeature",
                "HistoryFeature",
                "Persistence",
                "ProFeature",
                "LopecastKit",
                "TestSupport",
                composableArchitecture,
                dependenciesTestSupport
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "LopecastFeatureTests",
            dependencies: [
                "LopecastFeature",
                "HistoryFeature",
                "Persistence",
                "ProFeature",
                "ServersFeature",
                "LopecastKit",
                "ICMP",
                "TestSupport",
                composableArchitecture,
                dependenciesTestSupport,
                clocks,
                sqliteData
            ],
            swiftSettings: swiftSettings
        )
    ],
    swiftLanguageModes: [.v6]
)
