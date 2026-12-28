import Foundation
import Observation

public enum JobState: Equatable, Sendable {
    case waiting
    /// Wartet auf eine Voraussetzung, siehe `JobOnHold`.
    case onHold(LocalizedText)
    case ok(JobReport, Date)
    case failed(message: LocalizedText, needsUserAction: Bool)
}

public enum JobEvent: Sendable {
    case succeeded(JobReport)
    case failed(String)
    case held(String)
    /// Störung hält an oder braucht den Nutzer. Kommt einmal pro Störung.
    case alert(String)
    case recovered
    /// Nach dem Warten oder einer Unterbrechung neu verbunden. Nicht beim ersten Verbinden nach dem Start.
    case reconnected
}

@MainActor @Observable
public final class JobRunner: Identifiable {
    public let job: any ButlerJob
    public private(set) var state: JobState = .waiting
    public private(set) var isRunning = false
    public nonisolated var id: String { job.id }

    @ObservationIgnored private let onEvent: (any ButlerJob, JobEvent) -> Void
    @ObservationIgnored private let alertAfter: TimeInterval
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private var rerun = false
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var failingSince: Date?
    @ObservationIgnored private var alerted = false
    /// Hat schon einmal gewartet oder funktioniert.
    @ObservationIgnored private var hasHistory = false

    public init(job: any ButlerJob, alertAfter: TimeInterval = 90,
                onEvent: @escaping (any ButlerJob, JobEvent) -> Void) {
        self.job = job
        self.alertAfter = alertAfter
        self.onEvent = onEvent
    }

    /// - Parameter automatic: Netzwechsel oder Aufwachen. Wird ignoriert, solange der Nutzer
    ///   etwas korrigieren muss, damit falsche Passwörter kein Konto sperren.
    public func trigger(automatic: Bool = false) {
        guard !stopped else { return }
        if automatic, case .failed(_, needsUserAction: true) = state { return }
        if isRunning {
            rerun = true
            return
        }
        timer?.cancel()
        isRunning = true
        Task { await execute() }
    }

    public func stop() {
        stopped = true
        timer?.cancel()
        job.cancel()
    }

    private func execute() async {
        let result: Result<JobReport, any Error>
        do { result = .success(try await job.run()) } catch { result = .failure(error) }
        isRunning = false
        guard !stopped else { return }

        let delay: TimeInterval
        switch result {
        case .success(let report):
            state = .ok(report, .now)
            onEvent(job, .succeeded(report))
            if alerted { onEvent(job, .recovered) } else if report.isNew, hasHistory { onEvent(job, .reconnected) }
            hasHistory = true
            failures = 0
            failingSince = nil
            alerted = false
            delay = RetryPolicy.healthyInterval
        case .failure(let hold as JobOnHold):
            state = .onHold(hold.reason)
            hasHistory = true
            onEvent(job, .held(hold.reason.text))
            failures = 0
            failingSince = nil
            alerted = false
            delay = hold.retryAfter
        case .failure(let error):
            let needsUser = (error as? any JobFailure)?.needsUserAction ?? false
            let message = error.localizedDescription
            failures += 1
            let since = failingSince ?? .now
            failingSince = since
            state = .failed(message: LocalizedText { error.localizedDescription }, needsUserAction: needsUser)
            onEvent(job, .failed(message))
            if !alerted, needsUser || Date.now.timeIntervalSince(since) >= alertAfter {
                alerted = true
                onEvent(job, .alert(message))
            }
            delay = needsUser ? RetryPolicy.userActionInterval : RetryPolicy.delay(afterFailures: failures)
        }

        if rerun {
            rerun = false
            trigger(automatic: true)
            if isRunning { return }
        }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { self?.trigger() }
        }
    }
}
