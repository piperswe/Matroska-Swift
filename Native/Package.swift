// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "MatroskaNative",
    platforms: [.macOS(.v12), .iOS(.v15), .tvOS(.v15), .watchOS(.v8), .visionOS(.v1)],
    products: [.library(name: "MatroskaNative", type: .dynamic, targets: ["FoundationABI", "FoundationExports"])],
    dependencies: [.package(name: "Matroska", path: "..")],
    targets: [
        .target(name: "FoundationABI"),
        .target(name: "FoundationExports", dependencies: ["FoundationABI",
            .product(name: "CoreC", package: "Matroska"), .product(name: "Matroska2", package: "Matroska")])
    ])
