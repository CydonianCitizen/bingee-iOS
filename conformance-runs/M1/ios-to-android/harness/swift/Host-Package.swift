// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "BingeeConformance",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "vendor/GRDB.swift")],
    targets: [
        .target(name: "Bingee", dependencies: [.product(name: "GRDB", package: "GRDB.swift")], path: "Bingee"),
        .testTarget(name: "BingeeTests", dependencies: ["Bingee", .product(name: "GRDB", package: "GRDB.swift")], path: "BingeeTests")
    ],
    swiftLanguageModes: [.v6]
)
