// swift-tools-version: 6.4
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "kirtle-sdr",
    defaultLocalization: "en",
    platforms: [.macOS(.v27)],
    products: [
        .library(name: "KirtleUI", targets: ["KirtleUI"])
    ],
    targets: [
        // The only target that may import AccessoryAccess, IOKit or IOUSBHost.
        .target(name: "KirtleUSB", resources: [.process("Localizable.xcstrings")], swiftSettings: strict),
        .target(
            name: "KirtleUI",
            dependencies: ["KirtleUSB", "KirtleReceiver"],
            resources: [.process("Localizable.xcstrings"), .copy("Acknowledgements.txt")],
            swiftSettings: strict
        ),
        .target(name: "KirtleReceiver", dependencies: ["KirtleUSB", "KirtleDSP"], swiftSettings: strict),
        // Every CI check. Run it with `swift run ci`.
        .executableTarget(name: "ci", swiftSettings: strict),
        .target(name: "KirtleDSP", swiftSettings: strict),
        .target(name: "KirtleTestSignals", swiftSettings: strict),
        .target(
            name: "KirtleDecode",
            dependencies: ["KirtleDSP", "KirtleTestSignals"],
            resources: [.process("Localizable.xcstrings")],
            swiftSettings: strict
        ),
        .executableTarget(name: "kirtle-decode", dependencies: ["KirtleDecode"], swiftSettings: strict),
        .testTarget(name: "KirtleDecodeTests", dependencies: ["kirtle-decode", "KirtleDecode", "KirtleDSP", "KirtleTestSignals"], swiftSettings: strict),
        .testTarget(name: "KirtleDSPTests", dependencies: ["KirtleDSP", "KirtleTestSignals"], swiftSettings: strict),
        .testTarget(name: "ciTests", dependencies: ["ci"], swiftSettings: strict),
        .testTarget(name: "KirtleUSBTests", dependencies: ["KirtleUSB", "KirtleReceiver", "KirtleTestSignals"], swiftSettings: strict),
        .testTarget(name: "KirtleUITests", dependencies: ["KirtleUI", "KirtleUSB", "KirtleReceiver", "KirtleDSP"], swiftSettings: strict),
    ]
)
