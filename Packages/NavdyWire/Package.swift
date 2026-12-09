// swift-tools-version:5.9
import PackageDescription

// Foundation-only layers for the Navdy app. Builds and tests on macOS and Linux, so the byte-level
// HUD protocol, the Google Maps parsing and the speed-camera logic can be verified without an iPhone.
let package = Package(
    name: "NavdyWire",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "NavdyWire", targets: ["NavdyWire"]),
        .library(name: "NavdyPlaces", targets: ["NavdyPlaces"]),
        .library(name: "NavdySpeedCams", targets: ["NavdySpeedCams"]),
    ],
    targets: [
        .target(name: "NavdyWire"),
        .target(name: "NavdyPlaces"),
        .target(name: "NavdySpeedCams"),
        .testTarget(name: "NavdyWireTests", dependencies: ["NavdyWire"]),
        .testTarget(name: "NavdyPlacesTests", dependencies: ["NavdyPlaces"]),
        .testTarget(name: "NavdySpeedCamsTests", dependencies: ["NavdySpeedCams"]),
    ]
)
