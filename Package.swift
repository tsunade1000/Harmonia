// swift-tools-version: 5.9
import PackageDescription

// Harmonia — lecteur musical macOS.
//
// Ce manifeste permet `swift build` et `swift test` en ligne de commande, en
// complément du projet Xcode qui référence exactement les mêmes fichiers.
//
// Attention : il requiert **Xcode complet**, et non les seuls Command Line
// Tools. Dans les SDK macOS récents, `@State` est adossé à une macro fournie
// par le greffon `SwiftUIMacros`, et `XCTest.framework` n'est livré qu'avec
// Xcode. Sans Xcode, utilisez `make check` : les scripts du dossier Scripts/
// contournent ces deux limites (voir README.md).
let package = Package(
    name: "Harmonia",
    defaultLocalization: "fr",
    platforms: [.macOS(.v12)],
    products: [
        .executable(name: "Harmonia", targets: ["Harmonia"])
    ],
    dependencies: [
        // Les analyseurs FLAC et ID3 vivent désormais dans leur propre paquet.
        .package(url: "https://github.com/tsunade1000/swift-audio-tags", from: "1.0.0")
    ],
    targets: [
        .executableTarget(
            name: "Harmonia",
            dependencies: [
                .product(name: "AudioTags", package: "swift-audio-tags")
            ],
            path: "Sources/Harmonia",
            resources: [.process("Resources")],
            swiftSettings: [.unsafeFlags(["-parse-as-library"])]
        ),
        .testTarget(
            name: "HarmoniaTests",
            dependencies: ["Harmonia"],
            path: "Tests/HarmoniaTests"
        )
    ]
)
