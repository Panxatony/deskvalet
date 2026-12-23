import ButlerKit
import Foundation
import Network
import Observation
import SystemConfiguration
import dnssd

/// Ein Dateiserver, der sich per mDNS (Bonjour) im lokalen Netzwerk meldet.
public struct FoundServer: Identifiable, Hashable, Sendable {
    public let name: String
    let type: String
    let domain: String
    public var id: String { "\(name).\(type).\(domain)" }

    /// Dienste, an denen Dateiserver zu erkennen sind, der aussagekräftigste zuerst. Manche NAS
    /// melden SMB nicht, obwohl sie es anbieten; der Finder zeigt sie dann über die anderen.
    /// Muss zu NSBonjourServices in der Info.plist passen.
    static let types = ["_smb._tcp", "_afpovertcp._tcp", "_adisk._tcp", "_qdiscover._tcp"]

    private var rank: Int { Self.types.firstIndex { type.hasPrefix($0) } ?? Self.types.count }
    public var announcesSMB: Bool { rank == 0 }

    /// QNAP hängt den Dienst an den Namen an, z. B. "NAS(AFP)".
    var deviceName: String {
        name.replacingOccurrences(of: #"\s*\((AFP|SMB|SAMBA|CIFS|Time ?Machine)\)$"#, with: "",
                                  options: [.regularExpression, .caseInsensitive])
    }

    /// Ein Eintrag pro Gerät, auch wenn es mehrere Dienste meldet.
    static func merge(_ found: some Sequence<FoundServer>) -> Set<FoundServer> {
        var best: [String: FoundServer] = [:]
        for s in found.sorted(by: { ($0.rank, $0.id) < ($1.rank, $1.id) }) {
            let key = s.deviceName.lowercased()
            if best[key] == nil { best[key] = s }
        }
        return Set(best.values)
    }

    /// Ermittelt den Rechnernamen, z. B. "smb://nas.local".
    public func address() async throws -> String {
        try await BlockingGate().run(timeout: 10) {
            // Eine einzelne Anfrage kann im Netzwerk verloren gehen.
            do { return try Self.resolve(self) } catch { return try Self.resolve(self) }
        }
    }

    private struct Target {
        var error: DNSServiceErrorType = 0
        var host: String?
        var port = 0
    }

    private static func resolve(_ s: FoundServer) throws -> String {
        var target = Target()
        return try withUnsafeMutablePointer(to: &target) { pointer in
            var ref: DNSServiceRef?
            let rc = DNSServiceResolve(&ref, 0, 0, s.name, s.type, s.domain, { _, _, _, error, _, host, port, _, _, context in
                let t = context!.assumingMemoryBound(to: Target.self)
                t.pointee.error = error
                if error == 0, let host { t.pointee.host = String(cString: host) }
                t.pointee.port = Int(UInt16(bigEndian: port))
            }, pointer)
            guard rc == 0, let ref else { throw SMBError.serverNotFound }
            defer { DNSServiceRefDeallocate(ref) }
            var fd = pollfd(fd: DNSServiceRefSockFD(ref), events: Int16(POLLIN), revents: 0)
            guard poll(&fd, 1, 4000) > 0, DNSServiceProcessResult(ref) == 0,
                  pointer.pointee.error == 0, let host = pointer.pointee.host
            else { throw SMBError.serverNotFound }
            return address(host: host, port: s.announcesSMB ? pointer.pointee.port : 0)
        }
    }

    static func address(host: String, port: Int) -> String {
        let name = host.hasSuffix(".") ? String(host.dropLast()) : host
        return "smb://\(name)" + (port == 445 || port == 0 ? "" : ":\(port)")
    }
}

@MainActor @Observable
public final class ServerBrowser {
    public private(set) var servers: [FoundServer] = []
    /// macOS verweigert den Zugriff auf das lokale Netzwerk.
    public private(set) var denied = false
    @ObservationIgnored private var browsers: [NWBrowser] = []
    @ObservationIgnored private var found: [String: Set<FoundServer>] = [:]
    @ObservationIgnored private var own: Set<FoundServer> = []
    @ObservationIgnored private var generation = 0

    public init() {}

    public func start() {
        guard browsers.isEmpty else { return }
        browsers = FoundServer.types.map(browse)
    }

    private func browse(_ type: String) -> NWBrowser {
        let b = NWBrowser(for: .bonjour(type: type, domain: nil), using: .tcp)
        b.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .waiting(.dns(let code)), .failed(.dns(let code)):
                    self?.denied = code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied)
                case .ready: self?.denied = false
                default: break
                }
            }
        }
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap { r -> FoundServer? in
                guard case .service(let name, _, let domain, _) = r.endpoint else { return nil }
                return FoundServer(name: name, type: type, domain: domain)
            }
            MainActor.assumeIsolated {
                guard let self else { return }
                self.found[type] = Set(found) // Set: mehrere Schnittstellen, ein Eintrag
                self.update(FoundServer.merge(self.found.values.joined()))
            }
        }
        b.start(queue: .main)
        return b
    }

    /// Der eigene Mac kann sich nicht selbst mounten und wird ausgeblendet. Sein Name kann im
    /// Netzwerk einen Zusatz wie „(2)“ haben, deshalb entscheidet der aufgelöste Rechnername.
    private func update(_ found: Set<FoundServer>) {
        let computer = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? ""
        let candidates = found.filter { !own.contains($0) && Self.baseName($0.name) == Self.baseName(computer) }
        servers = found.subtracting(own).subtracting(candidates)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        generation += 1
        let current = generation
        guard !candidates.isEmpty else { return }
        Task {
            var others: Set<FoundServer> = []
            for c in candidates {
                if let a = try? await c.address(), Self.isOwn(address: a) { own.insert(c) } else { others.insert(c) }
            }
            guard current == generation else { return }
            servers = (servers + others)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    nonisolated static func baseName(_ name: String) -> String {
        name.replacingOccurrences(of: #" \(\d+\)$"#, with: "", options: .regularExpression)
    }

    private static func isOwn(address: String) -> Bool {
        guard let local = SCDynamicStoreCopyLocalHostName(nil) as String? else { return false }
        return ServerAddress(address)?.host.caseInsensitiveCompare("\(local).local") == .orderedSame
    }

    /// Nach einer Freigabe in den Systemeinstellungen neu suchen.
    public func restartIfEmpty() {
        guard servers.isEmpty, !browsers.isEmpty else { return }
        stop()
        denied = false
        start()
    }

    public func stop() {
        generation += 1
        browsers.forEach { $0.cancel() }
        browsers = []
        found = [:]
    }
}
