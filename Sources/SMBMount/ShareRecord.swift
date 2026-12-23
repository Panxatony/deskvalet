import ButlerKit
import Foundation
import HomeNetwork

/// Eingerichtetes Share, so wie es gespeichert wird. Das Passwort liegt im Schlüsselbund.
public struct ShareRecord: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var revision = UUID()
    public var name = ""
    public var address = "smb://"
    public var username = ""
    public var enabled = true
    public var rule = ConnectRule.anywhere

    public init() {}

    /// Einträge aus Versionen vor 1.4 haben noch keine Regel.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        revision = try c.decode(UUID.self, forKey: .revision)
        name = try c.decode(String.self, forKey: .name)
        address = try c.decode(String.self, forKey: .address)
        username = try c.decode(String.self, forKey: .username)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        // Eine unbekannte Regel aus einer neueren Version darf nicht mehr erlauben als gewollt.
        let raw = try c.decodeIfPresent(String.self, forKey: .rule)
        rule = raw.map { ConnectRule(rawValue: $0) ?? .home } ?? .anywhere
    }

    public var config: Result<ShareConfig, SMBError> {
        do { return .success(try ShareConfig(address: address, username: username)) }
        catch { return .failure(error as? SMBError ?? .invalidAddress) }
    }

    public var title: String {
        if !name.isEmpty { return name }
        if case .success(let c) = config { return tr("\(c.path) auf \(c.host)", "\(c.path) on \(c.host)") }
        return address
    }
}
