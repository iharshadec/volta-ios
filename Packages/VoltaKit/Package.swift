// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "VoltaKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "VoltaISmart", targets: ["VoltaISmart"]),
    ],
    targets: [
        .target(name: "VoltaISmart"),
        .testTarget(
            name: "VoltaISmartTests",
            dependencies: ["VoltaISmart"],
            resources: [.copy("Resources/ismart_vectors.json")]
        ),
    ]
)
