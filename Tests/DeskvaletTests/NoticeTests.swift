import Foundation
import Testing
@testable import ButlerKit
@testable import SMBMount

private final class Steps: ButlerJob, @unchecked Sendable {
    let id = "x", revision = "1", title = "x"
    private var results: [Result<JobReport, any Error>]
    init(_ r: [Result<JobReport, any Error>]) { results = r }
    func run() async throws -> JobReport { try results.removeFirst().get() }
}

private struct Broken: JobFailure { let needsUserAction = true }
private let new = Result<JobReport, any Error>.success(JobReport(summary: "", isNew: true))
private let same = Result<JobReport, any Error>.success(JobReport(summary: ""))
private let hold = Result<JobReport, any Error>.failure(JobOnHold(reason: LocalizedText { "x" }, retryAfter: 60))

@MainActor private func reconnects(_ results: [Result<JobReport, any Error>]) async throws -> Int {
    var count = 0
    let r = JobRunner(job: Steps(results)) { _, e in if case .reconnected = e { count += 1 } }
    defer { r.stop() }
    for _ in results {
        r.trigger()
        while r.isRunning { try await Task.sleep(for: .milliseconds(5)) }
    }
    return count
}

@MainActor @Test func reportsOnlyNewConnectionsAfterAnInterruption() async throws {
    #expect(try await reconnects([new]) == 0)
    #expect(try await reconnects([hold, new, same]) == 1)
    #expect(try await reconnects([new, hold, new]) == 1)
    // War noch eingebunden, zum Beispiel nach „Verbunden lassen“.
    #expect(try await reconnects([same, hold, same]) == 0)
    // Dafür gibt es schon „Funktioniert wieder“.
    #expect(try await reconnects([same, .failure(Broken()), new]) == 0)
}

@MainActor @Test func severalSharesMakeOneNotice() async throws {
    var sent: [[String]] = []
    let batch = NoticeBatch(delay: 0.1) { sent.append($0) }
    batch.add("a"); batch.add("b"); batch.add("a")
    try await Task.sleep(for: .seconds(0.4))
    batch.add("c")
    try await Task.sleep(for: .seconds(0.4))
    #expect(sent == [["a", "b"], ["c"]])
}

@Test func newMountIsReportedOnce() {
    let c = MountControl()
    #expect(!c.takeMounted())
    c.didMount()
    #expect(c.takeMounted())
    #expect(!c.takeMounted())
}
