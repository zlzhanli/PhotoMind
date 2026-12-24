// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PhotoLibraryKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "PhotoLibraryKit", targets: ["PhotoLibraryKit"]),
    ],
    targets: [
        .target(name: "PhotoLibraryKit"),
        .testTarget(
            name: "PhotoLibraryKitTests",
            dependencies: ["PhotoLibraryKit"]
        ),
    ]
)
