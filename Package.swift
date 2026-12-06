// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "HouseCall",
    platforms: [.macOS(.v14), .tvOS(.v17)],
    targets: [
        .target(name: "HouseCallCore", path: "Shared", linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "HouseCallCoreTests", dependencies: ["HouseCallCore"], path: "Tests")
    ]
)
