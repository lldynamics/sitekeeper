// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SitekeeperCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SitekeeperCalc", targets: ["SitekeeperCalc"]),
        .library(name: "SitekeeperModel", targets: ["SitekeeperModel"])
    ],
    targets: [
        .target(name: "SitekeeperCalc"),
        .target(name: "SitekeeperModel")
    ],
    swiftLanguageModes: [.v6]
)
