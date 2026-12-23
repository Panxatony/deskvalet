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

/// Was mit den Apps geschieht, wenn alle Geräte getrennt sind.
public enum DisconnectAction: String, Codable, CaseIterable, Sendable {
    case ask, countdown, keep
}

public struct Workplace: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name = ""
    public var enabled = true
    /// Es genügt, wenn eines davon verbunden ist.
    public var devices: [Device] = []
    public var apps: [WorkplaceApp] = []
    /// Apps auch starten, wenn das Gerät erst nach der Anmeldung angeschlossen wird.
    public var launchesOnConnect = true
    public var onDisconnect = DisconnectAction.ask
    /// Gilt nur für `.countdown`.
    public var countdownSeconds = Countdown.standard

    public init() {}

    /// Einträge aus älteren Versionen haben noch nicht alle Felder.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        devices = try c.decode([Device].self, forKey: .devices)
        apps = try c.decode([WorkplaceApp].self, forKey: .apps)
        launchesOnConnect = try c.decode(Bool.self, forKey: .launchesOnConnect)
        onDisconnect = (try? c.decode(DisconnectAction.self, forKey: .onDisconnect)) ?? .ask
        let seconds = try? c.decode(Int.self, forKey: .countdownSeconds)
        countdownSeconds = seconds.flatMap { Countdown.choices.contains($0) ? $0 : nil } ?? Countdown.standard
    }

    public func isConnected(_ present: Set<String>) -> Bool { devices.contains { present.contains($0.id) } }
}
