// swift-tools-version: 6.2
import PackageDescription

// What the front ends draw and play with Apple's frameworks, so it can't be
// in ALifeKit, which is built and tested on Linux too. Each module imports
// only what its job needs; CI builds it with
// `--explicit-target-dependency-import-check error`, so a module importing
// one it hasn't declared fails, and scripts/check-module-boundaries.sh
// checks what the package graph can't see.
let package = Package(
    name: "ALifeAppleKit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        // What both of the app's interfaces draw: the conversation, the call
        // bars, the log, the usage ring, the shirts and the text size.
        .library(name: "ALifeSharedUI", targets: ["ALifeSharedUI"]),
        // The Minimal interface: the characters in a plain list, and nothing
        // of the lot.
        .library(name: "ALifeMinimal", targets: ["ALifeMinimal"]),
    ],
    dependencies: [
        .package(path: "../ALifeKit"),
    ],
    targets: [
        .target(
            name: "ALifeSharedUI",
            dependencies: [
                .product(name: "ALifeClient", package: "ALifeKit"),
                // For the previews only (the *Previews.swift files).
                .product(name: "ALifeFakes", package: "ALifeKit"),
            ]
        ),
        .target(
            name: "ALifeMinimal",
            dependencies: [
                "ALifeSharedUI",
                .product(name: "ALifeClient", package: "ALifeKit"),
                // For the previews only (the *Previews.swift files).
                .product(name: "ALifeFakes", package: "ALifeKit"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
