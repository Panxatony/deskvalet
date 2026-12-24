import Foundation

/// In welchen Netzen ein Share verbunden wird.
public enum ConnectRule: String, Codable, CaseIterable, Sendable {
    case anywhere, home, homeOrVPN
}

/// Gemerktes WLAN. Erkannt an der Signatur, die macOS aus Router-Adresse und Hardware-Adresse bildet.
/// Der WLAN-Name wäre nur mit Ortungsfreigabe lesbar, deshalb benennt der Nutzer das Netz selbst.
public struct HomeWiFi: Codable, Hashable, Identifiable, Sendable {
    public let signature: String
    public var name: String
    public var id: String { signature }

    public init(signature: String, name: String) {
        self.signature = signature
        self.name = name
    }
}

/// Ausgewähltes VPN. Kennung und Name müssen passen: Eine VPN-App kann mehrere Tunnel anbieten,
/// zum Beispiel für zu Hause und für die Firma, und alle tragen dieselbe Kennung.
public struct VPNChoice: Codable, Hashable, Identifiable, Sendable {
    /// Kennung der VPN-App, sonst des Dienstes.
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Gilt für alle Shares gemeinsam.
public struct NetworkPlaces: Codable, Equatable, Sendable {
    public var homes: [HomeWiFi] = []
    public var vpns: [VPNChoice] = []

    public init() {}

    /// Ändert sich, wenn sich die Auswahl ändert, aber nicht beim Umbenennen.
    public var revision: String { (homes.map(\.id).sorted() + vpns.map { "\($0.id)/\($0.name)" }.sorted()).joined(separator: "|") }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        homes = try c.decodeIfPresent([HomeWiFi].self, forKey: .homes) ?? []
        vpns = try c.decodeIfPresent([VPNChoice].self, forKey: .vpns) ?? []
    }
}

public struct VPNService: Equatable, Sendable {
    public let id: String
    public let name: String
    public let isConnected: Bool
    /// Eigene Adressen im Tunnel.
    public let addresses: Set<String>

    public var choice: VPNChoice { VPNChoice(id: id, name: name) }

    public init(id: String, name: String, isConnected: Bool, addresses: Set<String>) {
        self.id = id
        self.name = name
        self.isConnected = isConnected
        self.addresses = addresses
    }
}

public struct NetworkState: Equatable, Sendable {
    /// Signatur des verbundenen WLAN; nil ohne WLAN oder solange macOS den Router noch nicht kennt.
    public var wifi: String?
    public var vpns: [VPNService] = []

    public init(wifi: String? = nil, vpns: [VPNService] = []) {
        self.wifi = wifi
        self.vpns = vpns
    }
}

public enum Access: Equatable, Sendable {
    case home, vpn, denied
    /// Regel „In jedem Netz“.
    case unrestricted
}

extension ConnectRule {
    /// - Parameter localAddresses: Eigene Adressen, über die der Server angesprochen würde. Wird nur bei
    ///   verbundenem, ausgewähltem VPN abgefragt.
    public func access(_ state: NetworkState, places: NetworkPlaces, localAddresses: () -> Set<String>) -> Access {
        if self == .anywhere { return .unrestricted }
        if let wifi = state.wifi, places.homes.contains(where: { $0.signature == wifi }) { return .home }
        guard self == .homeOrVPN else { return .denied }
        let chosen = Set(places.vpns)
        let tunnel = state.vpns.filter { $0.isConnected && chosen.contains($0.choice) }.reduce(into: Set<String>()) { $0.formUnion($1.addresses) }
        guard !tunnel.isEmpty else { return .denied }
        // Jeder Weg zum Server muss durch den Tunnel führen, sonst ginge das Passwort womöglich ins fremde Netz.
        let used = localAddresses()
        return !used.isEmpty && used.isSubset(of: tunnel) ? .vpn : .denied
    }
}
