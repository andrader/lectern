// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Lectern",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Lectern", targets: ["Lectern"]),
        .library(name: "LecternCore", targets: ["LecternCore"]),
    ],
    targets: [
        .target(
            name: "LecternCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "Lectern",
            dependencies: ["LecternCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "LecternCoreTests",
            dependencies: ["LecternCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
