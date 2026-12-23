import Foundation

/// Adresse eines SMB-Shares samt Benutzername. Das Passwort gehört in den Schlüsselbund.
public struct ShareConfig: Equatable, Sendable {
    public let host: String
    public let port: Int?
    /// Freigabename, optional mit Unterordner ("Daten/Projekte").
    public let path: String
    public let username: String

    public var shareName: String { String(path.split(separator: "/")[0]) }

    public var url: URL {
        var c = URLComponents()
        c.scheme = "smb"
        c.host = host
        c.port = port
        c.path = "/" + path
        return c.url!
    }

    public init(address: String, username: String) throws {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = URLComponents(string: trimmed), c.scheme?.lowercased() == "smb",
              let host = c.host, !host.isEmpty
        else { throw SMBError.invalidAddress }
        guard c.password == nil else { throw SMBError.passwordInAddress }
        let parts = c.path.split(separator: "/")
        guard !parts.isEmpty else { throw SMBError.invalidAddress }
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty else { throw SMBError.missingUsername }
        self.host = host
        self.port = c.port
        self.path = parts.joined(separator: "/")
        self.username = user
    }
}
