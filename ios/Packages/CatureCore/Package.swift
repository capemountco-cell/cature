// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CatureCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "CatureCore", targets: ["CatureCore"])],
    targets: [
        .target(name: "CatureCore"),
        .testTarget(name: "CatureCoreTests", dependencies: ["CatureCore"]),
    ]
)
