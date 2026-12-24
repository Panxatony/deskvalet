import AppKit
import ButlerKit
import Observation
import SwiftUI
import Workplace

/// Sekunden für die Anzeige im Fenster.
@MainActor @Observable
final class CountdownDisplay {
    let total: Int
    var seconds: Int

    init(total: Int) {
        self.total = total
        seconds = total
    }
}

@MainActor @Observable
final class WorkplaceModule: ButlerModule {
    let id = "workplace"
    var title: String { tr("Apps am Arbeitsplatz", "Workplace Apps") }
    let symbol = "desktopcomputer"
    let jobs: [any ButlerJob] = []
    @ObservationIgnored var onJobsChanged: () -> Void = {}

    private(set) var workplaces: [Workplace]
    /// Erkannte Arbeitsplätze.
    private(set) var connected: Set<UUID> = []
    /// Apps, die nicht starten konnten, mit dem Grund.
    private(set) var problems: [String: LocalizedText] = [:]
    let monitor = DeviceMonitor()

    @ObservationIgnored private var engine = WorkplaceEngine()
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var started = Date.now
    @ObservationIgnored private var questions: [UUID] = []
    @ObservationIgnored private var question: (id: UUID, window: NSWindow)?
    @ObservationIgnored private var countdown: Countdown?
    @ObservationIgnored private var ticking: Task<Void, Never>?

    private static let key = "workplace.list"
    private static let sessionKey = "workplace.lastSession"

    init() {
        workplaces = StoredList.load(Self.key)
    }

    // MARK: Ablauf

    func start() {
        started = .now
        monitor.onChange = { [weak self] in self?.update() }
        monitor.start()
        let session = LoginSession.current()
        let isLogin = session.isFresh(lastSeen: UserDefaults.standard.string(forKey: Self.sessionKey))
        UserDefaults.standard.set(session.id, forKey: Self.sessionKey)

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sleep() }
            }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.wake() }
            }
        }
        center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeQuestionIfDone() }
        }
        // Von Hand geöffnet: Der Hinweis hat sich erledigt.
        center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier else { return }
            MainActor.assumeIsolated { self?.clearProblem(id) }
        }
        apply(engine.begin(workplaces, present: monitor.present, isLogin: isLogin, now: .now))
    }

    private func update() { apply(engine.update(workplaces, present: monitor.present, now: .now)) }

    private func sleep() {
        engine.sleep()
        countdown?.pause(now: .now)
        timer?.cancel()
    }

    private func wake() {
        engine.wake(now: .now)
        countdown?.resume(now: .now)
        monitor.rescan()
        update()
    }

    private func apply(_ actions: [WorkplaceEngine.Action]) {
        let now = Set(workplaces.map(\.id).filter(engine.isConnected))
        for w in workplaces where now.contains(w.id) != connected.contains(w.id) {
            let seconds = Int(Date.now.timeIntervalSince(started))
            ButlerLog.write(now.contains(w.id)
                ? tr("\(w.name) – erkannt, \(seconds) s nach dem Start von Deskvalet", "\(w.name) – detected \(seconds) s after Deskvalet started")
                : tr("\(w.name) – getrennt", "\(w.name) – disconnected"))
        }
        connected = now
        for action in actions {
            switch action {
            case .launch(let id): launchApps(id)
            case .ask(let id): questions.append(id)
            case .dismiss(let id): dismissQuestion(id)
            }
        }
        askNext()
        timer?.cancel()
        if let deadline = engine.nextDeadline {
            timer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0.1, deadline.timeIntervalSinceNow + 0.1)))
                if !Task.isCancelled { self?.update() }
            }
        }
    }

    // MARK: Apps starten

    func launchApps(_ id: UUID) {
        guard let w = workplaces.first(where: { $0.id == id }) else { return }
        for app in w.apps {
            if Self.isRunning(app) {
                problems[app.bundleID] = nil
                continue
            }
            guard let url = Self.location(of: app) else {
                problems[app.bundleID] = LocalizedText { tr("\(app.name) wurde nicht gefunden.", "\(app.name) was not found.") }
                ButlerLog.write(tr("\(w.name) – \(app.name) nicht gefunden", "\(w.name) – \(app.name) not found"))
                continue
            }
            let options = NSWorkspace.OpenConfiguration()
            options.activates = false
            options.addsToRecentItems = false
            let place = w.name
            Task {
                do {
                    _ = try await NSWorkspace.shared.openApplication(at: url, configuration: options)
                    problems[app.bundleID] = nil
                    ButlerLog.write(tr("\(place) – \(app.name) gestartet", "\(place) – \(app.name) opened"))
                } catch {
                    let reason = error.localizedDescription
                    problems[app.bundleID] = LocalizedText { tr("\(app.name) ließ sich nicht starten: \(reason)", "\(app.name) could not be opened: \(reason)") }
                    ButlerLog.write(tr("\(place) – \(app.name) nicht gestartet: \(reason)", "\(place) – \(app.name) not opened: \(reason)"))
                }
            }
        }
    }

    private func clearProblem(_ bundleID: String) {
        if problems[bundleID] != nil { problems[bundleID] = nil }
    }

    static func location(of app: WorkplaceApp) -> URL? {
        if FileManager.default.fileExists(atPath: app.path), Bundle(path: app.path)?.bundleIdentifier == app.bundleID {
            return URL(filePath: app.path)
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)
    }

    static func isRunning(_ app: WorkplaceApp) -> Bool { !instances(app).isEmpty }

    private static func instances(_ app: WorkplaceApp) -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).filter { !$0.isTerminated }
    }

    // MARK: Frage beim Trennen

    private func openApps(_ id: UUID) -> [WorkplaceApp] { engine.appsToQuit(id, in: workplaces).filter(Self.isRunning) }

    /// Immer nur ein Fenster, auch wenn mehrere Arbeitsplätze zugleich getrennt werden.
    private func askNext() {
        while question == nil, !questions.isEmpty {
            let id = questions.removeFirst()
            let apps = openApps(id)
            guard let w = workplaces.first(where: { $0.id == id }), !apps.isEmpty, w.onDisconnect != .keep else {
                engine.answered(id)
                continue
            }
            let display = w.onDisconnect == .countdown ? CountdownDisplay(total: w.countdownSeconds) : nil
            let window = WindowPresenter.make(QuitQuestion(place: w.name, apps: apps, countdown: display) { [weak self] quit in
                if quit { self?.quitApps(id) }
                self?.question?.window.close()
            })
            window.level = .floating
            question = (id, window)
            WindowPresenter.shared.present(window) { [weak self] in
                self?.ticking?.cancel()
                self?.countdown = nil
                self?.question = nil
                self?.engine.answered(id)
                self?.askNext()
            }
            if let display { startCountdown(id, display) }
        }
    }

    private func startCountdown(_ id: UUID, _ display: CountdownDisplay) {
        countdown = Countdown(seconds: display.total, now: .now)
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let countdown, question?.id == id else { return }
                if countdown.isOver(now: .now) {
                    quitApps(id)
                    question?.window.close()
                    return
                }
                display.seconds = Int(countdown.remaining(now: .now).rounded(.up))
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    /// Normales Beenden, damit jede App nach ungesicherten Dokumenten fragen kann.
    private func quitApps(_ id: UUID) {
        for app in openApps(id) {
            Self.instances(app).forEach { $0.terminate() }
            ButlerLog.write(tr("\(app.name) – Beenden angefordert", "\(app.name) – asked to quit"))
        }
    }

    private func dismissQuestion(_ id: UUID) {
        questions.removeAll { $0 == id }
        if question?.id == id { question?.window.close() }
    }

    private func closeQuestionIfDone() {
        if let question, openApps(question.id).isEmpty { question.window.close() }
    }

    // MARK: Einstellungen

    func save(_ workplace: Workplace) {
        if let i = workplaces.firstIndex(where: { $0.id == workplace.id }) { workplaces[i] = workplace } else { workplaces.append(workplace) }
        persist()
    }

    func setEnabled(_ on: Bool, id: UUID) {
        guard let i = workplaces.firstIndex(where: { $0.id == id }) else { return }
        workplaces[i].enabled = on
        persist()
    }

    func remove(_ id: UUID) {
        workplaces.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(workplaces), forKey: Self.key)
        let used = Set(workplaces.filter(\.enabled).flatMap(\.apps).map(\.bundleID))
        problems = problems.filter { used.contains($0.key) }
        update()
    }

    // MARK: Anzeige

    var isConfigured: Bool { !workplaces.isEmpty }

    var status: Overall {
        if !workplaces.contains(where: \.enabled) { return .idle }
        return problems.isEmpty ? .ok : .warning
    }

    func problems(of w: Workplace) -> [String] { w.apps.compactMap { problems[$0.bundleID]?.text } }

    func statusText(of w: Workplace) -> String {
        if !w.enabled { return tr("Ausgeschaltet", "Turned off") }
        guard connected.contains(w.id) else { return tr("Nicht verbunden", "Not connected") }
        let present = monitor.present
        let names = w.devices.filter { present.contains($0.id) }.map(\.name)
        return names.isEmpty ? tr("Erkannt", "Detected") : tr("Erkannt: \(names.formatted())", "Detected: \(names.joined(separator: ", "))")
    }

    func menu() -> AnyView {
        AnyView(ForEach(workplaces.filter(\.enabled)) { w in
            Section(w.name) {
                Label(self.statusText(of: w), systemImage: self.connected.contains(w.id) ? "checkmark.circle" : "circle.dashed")
                ForEach(self.problems(of: w), id: \.self) { Label($0, systemImage: "exclamationmark.circle") }
                Button(tr("Apps jetzt starten", "Open Apps Now")) { self.launchApps(w.id) }
            }
        })
    }

    func settingsView(butler: Butler) -> AnyView { AnyView(WorkplacesView(module: self)) }
}
