// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Forel",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ForelCore", targets: ["ForelCore"]),
        .executable(name: "ForelApp", targets: ["ForelApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", from: "0.9.18"),
        .package(url: "https://github.com/lab421/licensing.git", revision: "b314fb86af4c9751d859213b4cc6a429c8e91869"),
    ],
    targets: [
        .target(
            name: "ForelCore",
            dependencies: [
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
                .product(name: "Lab421Licensing", package: "licensing"),
            ]
        ),
        .executableTarget(
            name: "ForelApp",
            dependencies: [
                "ForelCore",
                .product(name: "Lab421Licensing", package: "licensing"),
            ],
            resources: [.copy("Resources")]
        ),
        .testTarget(
            name: "ForelCoreTests",
            dependencies: ["ForelCore"]
        ),
    ]
)
