import Foundation
import Testing
@testable import ButlerKit
@testable import SMBMount

@Test func parsesAddress() throws {
    let c = try ShareConfig(address: " smb://NAS.local/Meine%20Daten/ ", username: "lars")
    #expect(c.host == "NAS.local")
    #expect(c.path == "Meine Daten")
    #expect(c.url.absoluteString == "smb://NAS.local/Meine%20Daten")
}

@Test(arguments: ["", "nas.local/Daten", "http://nas/Daten", "smb://nas", "smb://nas/"])
func rejectsBadAddress(_ s: String) {
    #expect(throws: SMBError.invalidAddress) { try ShareConfig(address: s, username: "u") }
}

@Test func rejectsPasswordInAddress() {
    #expect(throws: SMBError.passwordInAddress) {
        try ShareConfig(address: "smb://u:geheim@nas/Daten", username: "u")
    }
}

@Test func matchesOnlyTheRightMount() throws {
    let c = try ShareConfig(address: "smb://nas.local/Meine%20Daten", username: "lars")
    func e(_ s: String, _ t: String = "smbfs") -> Bool {
        MountEntry(source: s, path: "/Volumes/x", type: t).matches(c)
    }
    #expect(e("//lars@NAS.local/Meine%20Daten"))
    #expect(!e("//lars@nas.local/Meine%20Daten2"))
    #expect(!e("//lars@other.local/Meine%20Daten"))
    #expect(!e("//lars@nas.local/Meine%20Daten", "apfs"))
}

@Test func readsMountTable() {
    #expect(MountTable.current().contains { $0.path == "/" && $0.type == "apfs" })
}

private func tempDir() throws -> URL {
    let d = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

@Test func probeRefusesLocalDisk() throws {
    let d = try tempDir()
    defer { try? FileManager.default.removeItem(at: d) }
    #expect(throws: SMBError.notSMB(d.path)) { try WriteProbe.run(directory: d.path, id: "t") }
    #expect(try FileManager.default.contentsOfDirectory(atPath: d.path).isEmpty)
}

@Test func probeWritesAndCleansUp() throws {
    let d = try tempDir()
    defer { try? FileManager.default.removeItem(at: d) }
    try WriteProbe.run(directory: d.path, id: "t", requiredType: "apfs")
    #expect(try FileManager.default.contentsOfDirectory(atPath: d.path).isEmpty)
}

@Test func probeDetectsReadOnlyFolder() throws {
    let d = try tempDir()
    defer { chmod(d.path, 0o700); try? FileManager.default.removeItem(at: d) }
    chmod(d.path, 0o500)
    #expect(throws: SMBError.writeTest(step: .create, code: EACCES)) {
        try WriteProbe.run(directory: d.path, id: "t", requiredType: "apfs")
    }
}

@Test func gateTimesOutAndBlocksSecondRun() async throws {
    let gate = BlockingGate()
    await #expect(throws: GateError.timeout) {
        try await gate.run(timeout: 0.1) { Thread.sleep(forTimeInterval: 1) }
    }
    await #expect(throws: GateError.stillHanging) { try await gate.run(timeout: 1) {} }
    try await Task.sleep(for: .seconds(1.3))
    #expect(try await gate.run(timeout: 1) { 42 } == 42)
}

@Test func backoffIsCapped() {
    #expect((1...6).map(RetryPolicy.delay) == [5, 10, 20, 40, 60, 60])
}

/// Läuft nur mit DESKVALET_TEST_URL, _USER und _PASSWORD gegen einen echten Server.
@Test(.enabled(if: ProcessInfo.processInfo.environment["DESKVALET_TEST_URL"] != nil))
func realServer() throws {
    let env = ProcessInfo.processInfo.environment
    let c = try ShareConfig(address: env["DESKVALET_TEST_URL"]!, username: env["DESKVALET_TEST_USER"]!)
    #expect(throws: SMBError.self) {
        try ShareCheck.run(config: c, installID: "test") { "falsch-\(UUID())" }
    }
    let path = try ShareCheck.run(config: c, installID: "test") { env["DESKVALET_TEST_PASSWORD"]! }
    defer { unmount(path, 0) }
    // Zweiter Lauf nutzt den bestehenden Mount und braucht kein Passwort.
    let again = try ShareCheck.run(config: c, installID: "test") { throw SMBError.missingPassword }
    #expect(again == path)
}

private struct FakeFailure: JobFailure { let needsUserAction: Bool }

private final class FakeJob: ButlerJob, @unchecked Sendable {
    let id = "x", revision = "1", title = "Fake"
    var runs = 0
    var error: FakeFailure?
    init(_ e: FakeFailure?) { error = e }
    func run() async throws -> JobReport {
        runs += 1
        if let error { throw error }
        return JobReport(summary: "gut")
    }
}

@MainActor private func settle(_ r: JobRunner) async throws {
    while r.isRunning { try await Task.sleep(for: .milliseconds(5)) }
}

@MainActor @Test func runnerDoesNotHammerWrongPassword() async throws {
    let job = FakeJob(FakeFailure(needsUserAction: true))
    var alerts = 0, recoveries = 0
    let r = JobRunner(job: job) { _, e in
        if case .alert = e { alerts += 1 }
        if case .recovered = e { recoveries += 1 }
    }
    defer { r.stop() }
    r.trigger(); try await settle(r)
    r.trigger(automatic: true); try await settle(r)
    #expect(job.runs == 1)
    #expect(alerts == 1)
    job.error = nil
    r.trigger(); try await settle(r)
    #expect(job.runs == 2)
    #expect(recoveries == 1)
}

@MainActor @Test func runnerStaysQuietOnShortOutage() async throws {
    var alerts = 0
    let r = JobRunner(job: FakeJob(FakeFailure(needsUserAction: false))) { _, e in
        if case .alert = e { alerts += 1 }
    }
    defer { r.stop() }
    r.trigger(); try await settle(r)
    #expect(alerts == 0)
    #expect(r.state == .failed(message: LocalizedText { FakeFailure(needsUserAction: false).localizedDescription }, needsUserAction: false))
}
