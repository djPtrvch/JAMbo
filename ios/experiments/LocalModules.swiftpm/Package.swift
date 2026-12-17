// swift-tools-version: 5.9
import AppleProductTypes
import PackageDescription

let package = Package(
    name: "LocalModules",
    platforms: [.iOS("18.0")],
    products: [
        .iOSApplication(
            name: "LocalModules",
            targets: ["AppModule"],
            bundleIdentifier: "app.jambo.localmodules",
            teamIdentifier: "",
            displayVersion: "1.0",
            bundleVersion: "1",
            appIcon: .placeholder(icon: .sparkle),
            accentColor: .presetColor(.yellow),
            supportedDeviceFamilies: [.pad],
            supportedInterfaceOrientations: [.landscapeLeft, .landscapeRight]
        )
    ],
    targets: [
        .executableTarget(name: "AppModule", dependencies: ["Support"], path: "App"),
        .target(name: "Support", path: "Support")
    ],
    swiftLanguageVersions: [.v5]
)
