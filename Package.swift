// swift-tools-version: 6.3
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "ORM",
    platforms: [.macOS(.v15), .iOS(.v18), .watchOS(.v11), .tvOS(.v18), .visionOS(.v2)],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other packages.
        .library(name: "SwiftStorage", targets: ["SwiftStorage"]),
    ],
    traits: [
        // Stores a field whose type is a `Tagged` id as a reference to the value with that id
        .trait(name: "Tagged", description: "Supports ids from swift-tagged, which can refer to stored values"),
    ],
    dependencies: [
        .package(url: "https://github.com/davedelong/SQLiteSyntax.git", branch: "main"),
        .package(url: "https://github.com/pointfreeco/swift-tagged.git", from: "0.10.0"),
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(name: "SwiftStorage", dependencies: [
            .product(name: "SQLiteSyntax", package: "SQLiteSyntax"),
            .product(name: "Tagged", package: "swift-tagged", condition: .when(traits: ["Tagged"])),
        ]),
        .testTarget(name: "SwiftStorageTests", dependencies: [
            "SwiftStorage",
            .product(name: "Tagged", package: "swift-tagged", condition: .when(traits: ["Tagged"])),
        ]),
    ]
)
