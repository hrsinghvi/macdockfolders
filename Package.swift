// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Nest",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "NestCore"),
        .executableTarget(
            name: "Nest",
            dependencies: ["NestCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .executableTarget(name: "NestStub", dependencies: ["NestCore"]),
        .testTarget(name: "NestCoreTests", dependencies: ["NestCore", "Nest"]),
    ]
)
