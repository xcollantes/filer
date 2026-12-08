// swift-tools-version: 6.2
import PackageDescription

let settings: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "Filer",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "Filer", swiftSettings: settings),
        .testTarget(
            name: "FilerTests", dependencies: ["Filer"],
            swiftSettings: settings
        ),
    ]
)
