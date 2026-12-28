import AppKit
import ButlerKit
import HomeNetwork
import Observation
import SMBMount
import SwiftUI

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
    private(set) var places: NetworkPlaces
    private(set) var network = NetworkState()
    /// Netz gewechselt: Diese Aufgabe neu prüfen. `true`, wenn das Share jetzt verbunden werden darf.
    @ObservationIgnored var onAccessChanged: (String, Bool) -> Void = { _, _ in }

    @ObservationIgnored private let watcher = NetworkWatcher()
    @ObservationIgnored private var access: [UUID: Access] = [:]
    @ObservationIgnored private var evaluating: Task<Void, Never>?
    @ObservationIgnored private var tracker = AwayTracker()
    @ObservationIgnored private var timer: Task<Void, Never>?
    /// Shares, die gerade ausgeworfen werden.
    private(set) var disconnecting: Set<UUID> = []
    @ObservationIgnored private var question: (display: LeaveDisplay, window: NSWindow)?
    @ObservationIgnored private let installID: String
    /// Je Freigabe eines, unabhängig von Name, Benutzer und Netzregel des Eintrags.
    @ObservationIgnored private var gates: [String: BlockingGate] = [:]

    private static let sharesKey = "smb.shares"
    private static let placesKey = "network.places"

    init() {
        let d = UserDefaults.standard
        shares = StoredList.load(Self.sharesKey)
        places = d.data(forKey: Self.placesKey)
            .flatMap { try? JSONDecoder().decode(NetworkPlaces.self, from: $0) } ?? NetworkPlaces()
        if let existing = d.string(forKey: "installID") {
            installID = existing
        } else {
            installID = UUID().uuidString
            d.set(installID, forKey: "installID")
        }
    }

    private func gate(for share: ShareRecord) -> BlockingGate {
        guard case .success(let c) = share.config else { return BlockingGate() }
        let key = "\(c.host):\(c.port ?? 445)/\(c.path)".lowercased()
        let gate = gates[key] ?? BlockingGate()
        gates[key] = gate
        return gate
    }

    var jobs: [any ButlerJob] {
        shares.filter(\.enabled).map { share in
            let account = share.id.uuidString
            let check = NetworkCheck(share, places)
            // Geänderte Netze starten nur die Shares neu, die davon abhängen.
            let revision = share.revision.uuidString + (share.rule == .anywhere ? "" : "-\(places.revision)")
            return SMBMountJob(id: "smb.\(account)", revision: revision, title: LocalizedText { share.title },
                               config: share.config, installID: "\(installID)-\(account.prefix(8))", gate: gate(for: share), condition: check.require) {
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

    /// Diagnose im Terminal. Ohne Hardware-Adresse, damit sich die Ausgabe weitergeben lässt.
    func printNetwork() async {
        refreshNetwork()
        let wifi = network.wifi == nil ? tr("nicht erkannt", "not detected") : isHome ? tr("Heim-WLAN", "home Wi-Fi") : tr("nicht gemerkt", "not remembered")
        print(tr("WLAN: \(wifi)", "Wi-Fi: \(wifi)"))
        for v in network.vpns {
            print("VPN: \(v.name) [\(v.id)] \(v.isConnected ? tr("verbunden", "connected") : tr("getrennt", "disconnected")) \(v.addresses.sorted())")
        }
        for share in shares {
            let check = NetworkCheck(share, places)
            print("\(share.title): \(share.rule.rawValue) → \(await check.access())")
        }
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
        networkChanged()
    }

    // MARK: Netze

    var isHome: Bool { places.homes.contains { $0.signature == network.wifi } }

    /// Eingerichtete VPNs; ausgewählte bleiben sichtbar, auch wenn der Dienst gerade fehlt.
    var selectableVPNs: [VPNChoice] {
        var seen: Set<VPNChoice> = []
        return (network.vpns.map(\.choice) + places.vpns).filter { seen.insert($0).inserted }
    }

    func refreshNetwork() { network = NetworkScanner.scan() }

    func rememberWiFi() {
        guard let wifi = network.wifi, !isHome else { return }
        places.homes.append(HomeWiFi(signature: wifi, name: places.homes.isEmpty ? tr("Zuhause", "Home") : tr("Weiteres WLAN", "Another Wi-Fi")))
        placesChanged()
    }

    func renameHome(_ id: String, _ name: String) {
        guard let i = places.homes.firstIndex(where: { $0.id == id }) else { return }
        places.homes[i].name = name
        savePlaces()
    }

    func removeHome(_ id: String) {
        places.homes.removeAll { $0.id == id }
        placesChanged()
    }

    func setVPN(_ vpn: VPNChoice, _ on: Bool) {
        places.vpns.removeAll { $0 == vpn }
        if on { places.vpns.append(vpn) }
        placesChanged()
    }

    private func savePlaces() { UserDefaults.standard.set(try? JSONEncoder().encode(places), forKey: Self.placesKey) }

    private func placesChanged() {
        savePlaces()
        onJobsChanged()
        networkChanged()
    }

    func start() {
        watcher.onChange = { [weak self] in self?.networkChanged() }
        watcher.start()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tracker.sleep() }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tracker.wake(now: .now)
                self?.networkChanged()
            }
        }
        networkChanged()
    }

    /// Bewertet alle Shares mit Netzregel neu. Läuft im Hintergrund, weil die Namensauflösung blockieren kann.
    private func networkChanged() {
        refreshNetwork()
        let checks = shares.filter { $0.enabled && $0.rule != .anywhere }.map { ($0.id, NetworkCheck($0, places)) }
        evaluating?.cancel()
        evaluating = Task { [weak self] in
            var result: [UUID: Access] = [:]
            for (id, check) in checks { result[id] = await check.access() }
            if !Task.isCancelled { self?.apply(result) }
        }
    }

    private func apply(_ new: [UUID: Access]) {
        let old = access
        access = new
        // Nach der Anmeldung kennt macOS den Router oft erst nach der ersten Prüfung.
        for (id, now) in new where (old[id] ?? .denied) != now { onAccessChanged("smb.\(id.uuidString)", now != .denied) }
        updateQuestion()
    }

    // MARK: Frage beim Verlassen des Netzes

    private func mountPath(_ id: UUID) -> String? {
        guard let share = shares.first(where: { $0.id == id }), case .success(let c) = share.config else { return nil }
        return MountTable.current().first { $0.matches(c) }?.path
    }

    private func updateQuestion() {
        let away = Set(access.filter { $0.value == .denied && mountPath($0.key) != nil }.keys)
        let ask = tracker.update(away: away, now: .now)
        let items = shares.filter { ask.contains($0.id) }.map { LeaveDisplay.Item(id: $0.id, title: $0.title) }
        if items.isEmpty {
            // Von selbst geschlossen ist keine Antwort, sonst käme beim nächsten Verlassen keine Frage.
            question?.display.items = []
            question?.window.close()
        } else if let question {
            question.display.items = items
        } else {
            show(items)
        }
        timer?.cancel()
        if let deadline = tracker.nextDeadline, question == nil {
            timer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0.1, deadline.timeIntervalSinceNow + 0.1)))
                if !Task.isCancelled { self?.updateQuestion() }
            }
        }
    }

    private func show(_ items: [LeaveDisplay.Item]) {
        let display = LeaveDisplay(items: items)
        let window = WindowPresenter.make(LeaveQuestion(display: display) { [weak self] disconnect in
            if disconnect { self?.disconnect(display.items) }
            self?.question?.window.close()
        })
        window.level = .floating
        question = (display, window)
        WindowPresenter.shared.present(window) { [weak self] in
            self?.tracker.answer(Set(display.items.map(\.id)))
            self?.question = nil
        }
    }

    /// Normales Auswerfen im Hintergrund. Ist das Share in Benutzung, bleibt es verbunden.
    private func disconnect(_ items: [LeaveDisplay.Item]) {
        for item in items {
            guard let path = mountPath(item.id), !disconnecting.contains(item.id) else { continue }
            disconnecting.insert(item.id)
            Task {
                do {
                    try await Unmount.run(path)
                    ButlerLog.write(tr("\(item.title) – getrennt", "\(item.title) – disconnected"))
                    ButlerEvents.didDisconnect(item.title)
                } catch {
                    // Meldet macOS einen Fehler, obwohl das Share weg ist, gibt es nichts zu tun.
                    if mountPath(item.id) != nil { showFailure(item, error) }
                }
                disconnecting.remove(item.id)
                // Inzwischen wieder zu Hause: gleich neu verbinden.
                if let now = access[item.id], now != .denied { onAccessChanged("smb.\(item.id.uuidString)", true) }
            }
        }
    }

    private func showFailure(_ item: LeaveDisplay.Item, _ error: any Error) {
        let reason = error.localizedDescription
        ButlerLog.write(tr("\(item.title) – nicht getrennt: \(reason)", "\(item.title) – not disconnected: \(reason)"))
        var window: NSWindow?
        let w = WindowPresenter.make(LeaveFailure(title: item.title, timedOut: error is GateError) { window?.close() })
        window = w
        w.level = .floating
        WindowPresenter.shared.present(w) { window = nil }
    }

    func menu() -> AnyView {
        AnyView(ForEach(shares.filter { disconnecting.contains($0.id) }) { share in
            Label(tr("\(share.title) wird getrennt …", "Disconnecting \(share.title)…"), systemImage: "eject")
        })
    }

    func settingsView(butler: Butler) -> AnyView { AnyView(SharesView(module: self, butler: butler)) }
}

/// Prüft die Netzregel eines Shares außerhalb des Hauptthreads.
struct NetworkCheck: Sendable {
    let rule: ConnectRule
    let places: NetworkPlaces
    let host: String
    let port: Int?

    init(_ share: ShareRecord, _ places: NetworkPlaces) {
        rule = share.rule
        self.places = places
        let config = try? share.config.get()
        host = config?.host ?? ""
        port = config?.port
    }

    func access() async -> Access {
        if rule == .anywhere { return .unrestricted }
        // Im Zweifel nicht verbinden.
        return (try? await BlockingGate().run(timeout: 15) {
            rule.access(NetworkScanner.scan(), places: places) { Route.localAddresses(to: host, port: port) }
        }) ?? .denied
    }

    /// Wirft `JobOnHold`, solange das Share nicht verbunden werden soll.
    @Sendable func require() async throws {
        switch await access() {
        case .unrestricted, .home: return
        case .vpn:
            // macOS meldet ein VPN schon als verbunden, bevor Daten fließen.
            if (try? await BlockingGate().run(timeout: 15) { Route.answers(host, port: port) }) == true { return }
            throw JobOnHold(reason: LocalizedText { tr("VPN ist an, der Server antwortet noch nicht", "VPN is on, the server does not respond yet") }, retryAfter: 15)
        case .denied:
            let vpn = rule == .homeOrVPN
            throw JobOnHold(reason: LocalizedText {
                vpn ? tr("Wartet auf Heim-WLAN oder VPN", "Waiting for home Wi-Fi or VPN") : tr("Wartet auf Heim-WLAN", "Waiting for home Wi-Fi")
            }, retryAfter: 60)
        }
    }
}
