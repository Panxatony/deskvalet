import Foundation

/// Gerät, an dem ein Arbeitsplatz zu erkennen ist.
public struct Device: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case thunderbolt, display, usb }

    public let kind: Kind
    /// Bleibt an jedem Anschluss und nach einem Neustart gleich.
    public let key: String
    public let name: String
    /// `false`: Das Gerät liefert keine eigene Kennung, ein baugleiches ist nicht zu unterscheiden.
    public let isUnique: Bool

    public var id: String { "\(kind.rawValue):\(key)" }

    public init(kind: Kind, key: String, name: String, isUnique: Bool) {
        self.kind = kind
        self.key = key
        self.name = name
        self.isUnique = isUnique
    }
}

public struct WorkplaceApp: Codable, Hashable, Identifiable, Sendable {
    public let bundleID: String
    public let name: String
    public let path: String
    public var id: String { bundleID }

    public init(bundleID: String, name: String, path: String) {
        self.bundleID = bundleID
        self.name = name
        self.path = path
    }
}

public struct Workplace: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name = ""
    public var enabled = true
    /// Es genügt, wenn eines davon verbunden ist.
    public var devices: [Device] = []
    public var apps: [WorkplaceApp] = []
    /// Apps auch starten, wenn das Gerät erst nach der Anmeldung angeschlossen wird.
    public var launchesOnConnect = false

    public init() {}

    public func isConnected(_ present: Set<String>) -> Bool { devices.contains { present.contains($0.id) } }
}
