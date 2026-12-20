// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ALifeKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        // The wire format shared by the server and its clients.
        .library(name: "ALifeAPI", targets: ["ALifeAPI"]),
        // What a front end uses to talk to an a-life-server.
        .library(name: "ALifeClient", targets: ["ALifeClient"]),
        // Sample characters and stand-ins, for tests and previews only.
        .library(name: "ALifeFakes", targets: ["ALifeFakes"]),
    ],
    targets: [
        .target(name: "ALifeAPI"),
        .target(name: "ALifeClient", dependencies: ["ALifeAPI"]),
        .target(name: "ALifeFakes", dependencies: ["ALifeAPI", "ALifeClient"]),
        .testTarget(name: "ALifeKitTests", dependencies: ["ALifeAPI", "ALifeClient", "ALifeFakes"]),
    ]
)
