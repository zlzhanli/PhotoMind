// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PhotoDataKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "PhotoDataKit", targets: ["PhotoDataKit"]),
    ],
    dependencies: [
        .package(path: "../PhotoLibraryKit"),
    ],
    targets: [
        .target(name: "PhotoDataKit", dependencies: ["PhotoLibraryKit"]),
        .testTarget(
            name: "PhotoDataKitTests",
            dependencies: ["PhotoDataKit"]
        ),
    ]
)
