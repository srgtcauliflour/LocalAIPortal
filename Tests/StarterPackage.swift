// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "StudioVerification",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../../Packages/StableDiffusion"),
        .package(url: "https://github.com/weichsel/ZIPFoundation", from: "0.9.19")
    ],
    targets: [
        .testTarget(name: "StudioVerificationTests", dependencies: ["StableDiffusion", "ZIPFoundation"],
                    path: "Checks")
    ])
