// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MrButler",
    platforms: [.macOS(.v15)],
    targets: [
        // Neutraler Kern: Zeitplanung, Status, Wiederholungen. Kennt kein SMB.
        .target(name: "ButlerKit"),
        // Aufgabe 1: SMB-Shares mounten und auf Schreibbarkeit prüfen.
        .target(name: "SMBMount", dependencies: ["ButlerKit"], linkerSettings: [.linkedFramework("NetFS")]),
        .executableTarget(name: "MrButler", dependencies: ["ButlerKit", "SMBMount"]),
        .testTarget(name: "MrButlerTests", dependencies: ["ButlerKit", "SMBMount"]),
    ]
)
