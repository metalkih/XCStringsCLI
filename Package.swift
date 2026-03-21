// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "XCStringsCLI",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "XCStringsKit",
            targets: ["XCStringsKit"]
        ),
        .executable(
            name: "xcstrings",
            targets: ["xcstrings"]
        )
    ],
    targets: [
        .target(
            name: "XCStringsKit"
        ),
        .executableTarget(
            name: "xcstrings",
            dependencies: ["XCStringsKit"]
        ),
        .testTarget(
            name: "XCStringsKitTests",
            dependencies: ["XCStringsKit"]
        )
    ]
)
