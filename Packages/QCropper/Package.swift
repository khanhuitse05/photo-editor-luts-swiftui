// swift-tools-version: 5.9
// QCropper (MIT, https://github.com/qchenqizhi/QCropper), vendored as a local Swift package.
import PackageDescription

let package = Package(
    name: "QCropper",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "QCropper", targets: ["QCropper"]),
    ],
    targets: [
        .target(
            name: "QCropper",
            resources: [.process("Resources")]
        ),
    ],
    swiftLanguageVersions: [.v5]
)
