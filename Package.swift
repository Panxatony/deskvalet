// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Deskvalet",
    platforms: [.macOS(.v15)],
    targets: [
        // Neutraler Kern: Zeitplanung, Status, Wiederholungen. Kennt kein SMB.
        .target(name: "ButlerKit"),
        // Wo ist der Mac? Heim-WLAN und VPN.
        .target(name: "HomeNetwork", linkerSettings: [.linkedFramework("SystemConfiguration")]),
        // Aufgabe 1: SMB-Shares mounten und auf Schreibbarkeit prüfen.
        .target(name: "SMBMount", dependencies: ["ButlerKit", "HomeNetwork"], linkerSettings: [.linkedFramework("NetFS")]),
        // Aufgabe 2: Apps nur am Arbeitsplatz starten, erkannt an Dock oder Display.
        .target(name: "Workplace", dependencies: ["ButlerKit"], linkerSettings: [.linkedFramework("IOKit")]),
        .executableTarget(name: "Deskvalet", dependencies: ["ButlerKit", "HomeNetwork", "SMBMount", "Workplace"]),
        .testTarget(name: "DeskvaletTests", dependencies: ["ButlerKit", "HomeNetwork", "SMBMount", "Workplace"]),
    ]
)
