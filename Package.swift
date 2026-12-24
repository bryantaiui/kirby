// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Kirby",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "KirbyCore", path: "Sources/KirbyCore"),
        .executableTarget(name: "Kirby", dependencies: ["KirbyCore"], path: "Sources/Kirby"),
    ]
)
