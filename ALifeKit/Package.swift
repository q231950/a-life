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
        // Talking to the characters out loud, as logic only: the platform
        // hands in the microphone and the voices.
        .library(name: "ALifeVoice", targets: ["ALifeVoice"]),
        // Sample characters and stand-ins, for tests and previews only.
        .library(name: "ALifeFakes", targets: ["ALifeFakes"]),
    ],
    targets: [
        .target(name: "ALifeAPI"),
        .target(name: "ALifeClient", dependencies: ["ALifeAPI"]),
        .target(name: "ALifeVoice", dependencies: ["ALifeAPI", "ALifeClient"]),
        .target(name: "ALifeFakes", dependencies: ["ALifeAPI", "ALifeClient", "ALifeVoice"]),
        .testTarget(name: "ALifeKitTests", dependencies: ["ALifeAPI", "ALifeClient", "ALifeVoice", "ALifeFakes"]),
    ]
)
