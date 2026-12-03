// swift-tools-version:6.0
import PackageDescription

let cactusLink: [LinkerSetting] = [
    .unsafeFlags(["-L", "vendor/cactus", "-lcactus"]),
    .linkedLibrary("c++"),
    .linkedFramework("Accelerate"),
]

let package = Package(
    name: "silbo",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CCactus"),
        // La app de barra de menú no enlaza el motor: solo habla con el proceso auxiliar.
        .executableTarget(
            name: "Silbo",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Proceso auxiliar con Whistle. Muere cuando se cierra su stdin.
        .executableTarget(
            name: "silbo-engine",
            dependencies: ["CCactus"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: cactusLink
        ),
        .executableTarget(
            name: "silbo-probe",
            dependencies: ["CCactus"],
            linkerSettings: cactusLink
        ),
    ]
)
