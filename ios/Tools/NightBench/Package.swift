// swift-tools-version:5.9
// Night calibration bench: runs Silver's real look code (CatureCore) over still photographs.
// Not part of the app. Run with Tools/NightBench/run.sh (see README.md).
import PackageDescription

let package = Package(
    name: "NightBench",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../Packages/CatureCore")],
    targets: [
        .executableTarget(name: "NightBench", dependencies: ["CatureCore"],
                          swiftSettings: [.unsafeFlags(["-Ounchecked"])]),
    ]
)
