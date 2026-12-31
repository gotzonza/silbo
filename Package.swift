// swift-tools-version:6.0
import PackageDescription

// libcactus.a is not in git: scripts/fetch-cactus.sh downloads it (checksum verified) into vendor/cactus.
let cactusLink: [LinkerSetting] = [
    .unsafeFlags(["-L", "vendor/cactus", "-lcactus"]),
    .linkedLibrary("c++"),
    .linkedFramework("Accelerate"),
]

// libtinyasr.a is in git, since upstream publishes no binaries: scripts/build-tinyasr.sh rebuilds it from source.
let tinyasrLink: [LinkerSetting] = [.unsafeFlags(["-L", "vendor/tinyasr", "-ltinyasr"])]

let package = Package(
    name: "silbo",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"),
    ],
    targets: [
        .target(name: "CCactus"),
        .target(name: "CTinyASR"),
        // Pure logic shared by the app and its tests (text cleanup, segmentation, replacements, history).
        // The AppKit targets still compile in Swift 5 mode: Swift 6's runtime isolation checks would need
        // a careful audit of every GCD callback first.
        .target(name: "SilboCore"),   // Swift 6 language mode (strict concurrency)
        // The menu bar app does not link the speech engine: it only talks to the helper process.
        .executableTarget(
            name: "Silbo",
            dependencies: ["SilboCore", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        // Helper process for Whistle, TinyASR and Apple's model. It exits when its stdin closes.
        .executableTarget(
            name: "silbo-engine",
            dependencies: ["CCactus", "CTinyASR", "SilboCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: cactusLink + tinyasrLink
        ),
        .executableTarget(
            name: "silbo-probe",
            dependencies: ["CCactus"],
            linkerSettings: cactusLink
        ),
        .testTarget(
            name: "SilboCoreTests",
            dependencies: ["SilboCore"]
        ),
    ]
)
