// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacLabVM",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MacLabVM", targets: ["MacLabVM"])],
    targets: [
        .target(name: "VMCore"),
        .executableTarget(name: "MacLabVM", dependencies: ["VMCore"]),
        .testTarget(name: "VMCoreTests", dependencies: ["VMCore"])
    ]
)
