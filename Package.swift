// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "discpaint",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "discpaint", targets: ["discpaint"]),
        .executable(name: "discchart", targets: ["discchart"]),
        .executable(name: "discreadback", targets: ["discreadback"]),
        .library(name: "DiscKit", targets: ["DiscKit"]),
    ],
    targets: [
        .target(name: "DiscKit"),
        .executableTarget(name: "discpaint", dependencies: ["DiscKit"]),
        .executableTarget(name: "discchart", dependencies: ["DiscKit"]),
        .executableTarget(name: "discreadback", dependencies: ["DiscKit"]),
    ]
)
