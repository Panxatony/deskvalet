import ButlerKit
import Observation
import SMBMount
import SwiftUI

struct ShareRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var revision = UUID()
    var name = ""
    var address = "smb://"
    var username = ""
    var enabled = true

    var config: Result<ShareConfig, SMBError> {
        do { return .success(try ShareConfig(address: address, username: username)) }
        catch { return .failure(error as? SMBError ?? .invalidAddress) }
    }

    var title: String {
        if !name.isEmpty { return name }
        if case .success(let c) = config { return tr("\(c.path) auf \(c.host)", "\(c.path) on \(c.host)") }
        return address
    }
}

struct DuplicateShare: LocalizedError {
    var errorDescription: String? { tr("Dieses Share ist bereits eingerichtet.", "This share is already set up.") }
}

@MainActor @Observable
final class SMBModule: ButlerModule {
    let id = "smb"
    var title: String { tr("Netzlaufwerke", "Network Drives") }
    let symbol = "externaldrive.connected.to.line.below"
    @ObservationIgnored var onJobsChanged: () -> Void = {}
    private(set) var shares: [ShareRecord]
    @ObservationIgnored private let installID: String

    private static let sharesKey = "smb.shares"

    init() {
        let d = UserDefaults.standard
        shares = d.data(forKey: Self.sharesKey)
            .flatMap { try? JSONDecoder().decode([ShareRecord].self, from: $0) } ?? []
        if let existing = d.string(forKey: "installID") {
            installID = existing
        } else {
            installID = UUID().uuidString
            d.set(installID, forKey: "installID")
        }
    }

    var jobs: [any ButlerJob] {
        shares.filter(\.enabled).map { share in
            let account = share.id.uuidString
            return SMBMountJob(id: "smb.\(account)", revision: share.revision.uuidString, title: LocalizedText { share.title },
                               config: share.config, installID: "\(installID)-\(account.prefix(8))") {
                guard let p = try Keychain.password(account) else { throw SMBError.missingPassword }
                return p
            }
        }
    }

    /// Neu eingegebenes Passwort, sonst das gespeicherte.
    func password(for share: ShareRecord, typed: String) throws -> String {
        if !typed.isEmpty { return typed }
        guard let p = try Keychain.password(share.id.uuidString) else { throw SMBError.missingPassword }
        return p
    }

    func contains(address: String, except id: UUID) -> Bool {
        guard let config = try? ShareConfig(address: address, username: "x") else { return false }
        return shares.contains {
            guard $0.id != id, case .success(let c) = $0.config else { return false }
            return c.host.caseInsensitiveCompare(config.host) == .orderedSame && c.port == config.port
                && c.path.caseInsensitiveCompare(config.path) == .orderedSame
        }
    }

    /// Diagnose im Terminal: Freigaben aller eingerichteten Server.
    func printServerShares() -> Bool {
        var seen: Set<String> = [], good = true
        for share in shares {
            guard case .success(let c) = share.config,
                  let server = ServerAddress("smb://\(c.host)" + (c.port.map { ":\($0)" } ?? "")),
                  seen.insert("\(c.username)@\(c.host)").inserted else { continue }
            do {
                let names = try ShareList.fetch(server: server, username: c.username,
                                                password: password(for: share, typed: ""))
                print(tr("\(c.host): \(names.count) Freigaben", "\(c.host): \(names.count) shares"))
                names.forEach { print("  \($0)") }
            } catch {
                good = false
                print(tr("FEHLER  \(c.host): \(error.localizedDescription)", "ERROR   \(c.host): \(error.localizedDescription)"))
            }
        }
        return good && !seen.isEmpty
    }

    /// Ein leeres Passwort behält das gespeicherte.
    func save(_ share: ShareRecord, password: String) throws {
        var share = share
        _ = try share.config.get()
        if contains(address: share.address, except: share.id) { throw DuplicateShare() }
        let account = share.id.uuidString
        if !password.isEmpty {
            try Keychain.set(password, account: account, label: share.title)
        } else if try Keychain.password(account) == nil {
            throw SMBError.missingPassword
        }
        share.revision = UUID()
        if let i = shares.firstIndex(where: { $0.id == share.id }) { shares[i] = share } else { shares.append(share) }
        persist()
    }

    func setEnabled(_ on: Bool, id: UUID) {
        guard let i = shares.firstIndex(where: { $0.id == id }) else { return }
        shares[i].enabled = on
        persist()
    }

    /// Entfernt nur die Überwachung. Ein bestehender Mount bleibt, damit offene Dateien sicher sind.
    func remove(_ id: UUID) {
        shares.removeAll { $0.id == id }
        Keychain.delete(id.uuidString)
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(shares), forKey: Self.sharesKey)
        onJobsChanged()
    }

    func settingsView(butler: Butler) -> AnyView { AnyView(SharesView(module: self, butler: butler)) }
}
