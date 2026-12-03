// swift-tools-version: 5.9
// PixelEngine (MIT, https://github.com/muukii/Pixel), from the PixelEnginePackage fork
// (https://github.com/j1mmyto9/PixelEnginePackage), vendored as a local Swift package so SnapTune
// can add filters (tone curve, subject masking) to the editing stack.
import PackageDescription

let package = Package(
    name: "PixelEnginePackage",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "PixelEnginePackage", targets: ["PixelEnginePackage"]),
    ],
    targets: [
        .target(name: "PixelEnginePackage"),
        .testTarget(name: "PixelEnginePackageTests", dependencies: ["PixelEnginePackage"]),
    ],
    swiftLanguageVersions: [.v5]
)
