// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Caby",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CabyCore", targets: ["CabyCore"]),
        .executable(name: "Caby", targets: ["CabyApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/tisfeng/SelectedTextKit.git", exact: "2.6.7"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts.git", exact: "1.15.0"),
        .package(url: "https://github.com/gonzalezreal/swift-markdown-ui.git", exact: "2.4.1"),
        .package(url: "https://github.com/raspu/Highlightr.git", exact: "2.3.0"),
    ],
    targets: [
        .target(name: "CabyCore", resources: [.process("Resources")]),
        .executableTarget(
            name: "CabyApp",
            dependencies: [
                "CabyCore",
                .product(name: "SelectedTextKit", package: "SelectedTextKit"),
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
                .product(name: "MarkdownUI", package: "swift-markdown-ui"),
                .product(name: "Highlightr", package: "Highlightr"),
            ]
        ),
        .testTarget(name: "CabyCoreTests", dependencies: ["CabyCore"]),
    ]
)
