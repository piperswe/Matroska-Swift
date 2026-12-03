// swift-tools-version: 6.1
import PackageDescription

let core = ["CoreCBare", "CoreCArray", "CoreCNode", "CoreCString", "CoreCCharConvert",
            "CoreCFile", "CoreCDate", "CoreCParser"]
let commands = ["mkclean", "mkvalidator", "mkparts", "ebmltree", "mkvtree"]
let package = Package(
    name: "Matroska",
    platforms: [.macOS(.v12), .iOS(.v15), .tvOS(.v15), .watchOS(.v8), .visionOS(.v1)],
    products: ["CoreC", "EBML2", "Matroska2"].map { .library(name: $0, targets: [$0]) }
        + (commands + ["spectool", "mkcleanreg"]).map { .executable(name: $0, targets: [$0]) },
    targets: [
        .target(name: "CoreCBare"),
        .target(name: "CoreC", dependencies: core.map { .target(name: $0) }),
        .target(name: "EBML2", dependencies: ["CoreCFile", "CoreCBare"]),
        .target(name: "LZOkay"), .target(name: "VorbisTiming"),
        .target(name: "Matroska2", dependencies: ["EBML2", "CoreCString", "LZOkay", "VorbisTiming"]),
        .target(name: "ToolSupport", dependencies: ["Matroska2", "CoreC"]),
        .executableTarget(name: "spectool"),
        .executableTarget(name: "mkcleanreg", resources: [.copy("Resources")]),
        .testTarget(name: "CoreCTests", dependencies: ["CoreC"]),
        .testTarget(name: "EBML2Tests", dependencies: ["EBML2", "CoreC"]),
        .testTarget(name: "Matroska2Tests", dependencies: ["Matroska2", "ToolSupport", "VorbisTiming"], resources: [.copy("Fixtures")]),
    ] + core.dropFirst().map { .target(name: $0, dependencies: ["CoreCBare"]) }
      + commands.map { .executableTarget(name: $0, dependencies: ["ToolSupport"]) }
)
