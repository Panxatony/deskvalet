import AppKit
import ButlerKit
import Network
import Observation

enum Overall {
    case idle, checking, ok, warning, problem

    var text: String {
        switch self {
        case .idle: tr("Nichts eingerichtet", "Nothing set up")
        case .checking: tr("Prüfung läuft …", "Checking …")
        case .ok: tr("Alles in Ordnung", "Everything is fine")
        case .warning: tr("Hinweis vorhanden", "There is a notice")
        case .problem: tr("Es gibt ein Problem", "There is a problem")
        }
    }
}

/// Führt die Aufgaben aller Module zusammen und stößt sie bei Netzwechsel und Aufwachen an.
@MainActor @Observable
final class Butler {
    let modules: [any ButlerModule]
    private(set) var runners: [JobRunner] = []
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var lastPath: String?

    init() {
        modules = [SMBModule(), WorkplaceModule()]
        for m in modules { m.onJobsChanged = { [weak self] in self?.reload() } }
    }

    var overall: Overall {
        let own = modules.map(\.status)
        if runners.isEmpty, own.allSatisfy({ $0 == .idle }) { return .idle }
        if runners.contains(where: { if case .failed = $0.state { true } else { false } }) { return .problem }
        if runners.contains(where: { $0.state == .waiting }) { return .checking }
        if runners.contains(where: { if case .ok(let r, _) = $0.state { r.warning != nil } else { false } }) || own.contains(.warning) {
            return .warning
        }
        return .ok
    }

    func start() {
        ButlerLog.write(tr("Mr Butler gestartet", "Mr Butler started"))
        reload()
        modules.forEach { $0.start() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.triggerAll(automatic: true) }
        }
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            let key = path.availableInterfaces.map(\.name).joined(separator: ",") + "\(path.gateways)"
            Task { @MainActor in self?.networkChanged(key) }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    func triggerAll(automatic: Bool = false) {
        for r in runners { r.trigger(automatic: automatic) }
    }

    func runner(for id: String) -> JobRunner? { runners.first { $0.id == id } }

    private func networkChanged(_ key: String) {
        defer { lastPath = key }
        if let lastPath, lastPath != key { triggerAll(automatic: true) }
    }

    /// Unveränderte Aufgaben behalten ihren Status, geänderte starten neu.
    private func reload() {
        let jobs = modules.flatMap(\.jobs)
        var old = Dictionary(uniqueKeysWithValues: runners.map { ($0.id, $0) })
        var fresh: [JobRunner] = []
        runners = jobs.map { job in
            if let r = old[job.id], r.job.revision == job.revision {
                old[job.id] = nil
                return r
            }
            let r = JobRunner(job: job) { ButlerEvents.handle(job: $0, event: $1) }
            fresh.append(r)
            return r
        }
        old.values.forEach { $0.stop() }
        fresh.forEach { $0.trigger() }
    }

    static func checkOnce() async -> Bool {
        let jobs = Butler().modules.flatMap(\.jobs)
        if jobs.isEmpty { print(tr("Keine Aufgaben eingerichtet.", "No tasks set up.")) }
        var good = !jobs.isEmpty
        for job in jobs {
            do {
                let r = try await job.run()
                print("OK      \(job.title): \(r.summary)" + (r.warning.map { " (\($0.text))" } ?? ""))
            } catch {
                good = false
                print(tr("FEHLER  \(job.title): \(error.localizedDescription)", "ERROR   \(job.title): \(error.localizedDescription)"))
            }
        }
        return good
    }
}
