// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CraftSigmaTab",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "CraftSigmaTab", targets: ["CraftSigmaTab"])],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21")
    ],
    targets: [
        .target(name: "SigmaCore", dependencies: ["ZIPFoundation"],
                swiftSettings: [.unsafeFlags(["-Xcc", "-DACCELERATE_NEW_LAPACK=1"])]),
        .executableTarget(name: "CraftSigmaTab", dependencies: ["SigmaCore"]),
        .testTarget(name: "SigmaCoreTests", dependencies: ["SigmaCore", "ZIPFoundation"])
    ]
)
