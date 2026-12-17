// swift-tools-version: 5.9

// Диагностический контроль для сравнения возврата из фона.
// Манифест приложения Swift Playgrounds с локальной целью Core.

import PackageDescription
import AppleProductTypes

let package = Package(
    name: "JAMbo",
    platforms: [
        .iOS("18.0")
    ],
    products: [
        .iOSApplication(
            name: "JAMbo",
            targets: ["AppModule"],
            bundleIdentifier: "app.jambo.groovebox",
            teamIdentifier: "",
            displayVersion: "0.1",
            bundleVersion: "1",
            appIcon: .placeholder(icon: .sparkle),
            accentColor: .presetColor(.yellow),
            supportedDeviceFamilies: [
                .pad
            ],
            supportedInterfaceOrientations: [
                .landscapeRight,
                .landscapeLeft
            ],
            capabilities: [
                .microphone(purposeString: "This app uses the microphone to record sounds and turn them into samples for your music. Recordings are stored only on your device"),
                .bluetoothAlways(purposeString: "This app uses Bluetooth to connect wireless MIDI controllers and keyboards, and to make your iPad visible to other devices as a Bluetooth MIDI device")
            ],
            appCategory: .music,
            additionalInfoPlistContentFilePath: "Info.plist"
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            dependencies: ["Core"],
            path: ".",
            sources: ["Audio", "UI"],
            resources: [
                .process("Resources")
            ]
        ),
        .target(name: "Core", path: "Core")
    ],
    swiftLanguageVersions: [.version("5")]
)
