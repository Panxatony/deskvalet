import Foundation
import Testing
@testable import ButlerKit
@testable import SMBMount
@testable import Workplace

/// Server, der Verbindungen annimmt und nie antwortet.
private struct SilentServer: Sendable {
    let socket: Int32
    let port: Int

    init() throws {
        socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        var a = sockaddr_in(), length = socklen_t(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        let s = socket
        let rc = withUnsafeMutablePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, length) == 0 && listen(s, 5) == 0 ? getsockname(s, $0, &length) : -1 }
        }
        try #require(rc == 0)
        port = Int(UInt16(bigEndian: a.sin_port))
    }

    /// Wartet auf eine Verbindung; -1, wenn keine kommt.
    func accept(seconds: Int32) -> Int32 {
        var p = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
        return poll(&p, 1, seconds * 1000) == 1 ? Darwin.accept(socket, nil, nil) : -1
    }
}

private func job(_ port: Int, _ gate: BlockingGate, password: @escaping @Sendable () throws -> String) -> SMBMountJob {
    let config = Result { try ShareConfig(address: "smb://127.0.0.1:\(port)/Daten", username: "u") }.mapError { $0 as! SMBError }
    return SMBMountJob(id: "x", revision: "1", title: LocalizedText { "x" }, config: config, installID: "t", gate: gate, password: password)
}

@Test func successorWaitsWithoutFault() async throws {
    let server = try SilentServer(), gate = BlockingGate()
    let old = job(server.port, gate) { "p" }
    let running = Task { try await old.run() }
    let client = try await BlockingGate().run(timeout: 12) { server.accept(seconds: 10) }
    try #require(client >= 0)
    old.cancel()
    let new = job(server.port, gate) {
        Issue.record("Zweiter Versuch, obwohl der erste noch läuft")
        return ""
    }
    await #expect(throws: JobOnHold.self) { try await new.run() }
    // Hängt der eigene Versuch, ist das dagegen eine Störung.
    await #expect(throws: GateError.stillHanging) { try await old.run() }
    close(client)
    close(server.socket)
    await #expect(throws: (any Error).self) { try await running.value }
    // Abgelöst: kein neuer Versuch, auch das Passwort wird nicht mehr gelesen.
    await #expect(throws: CancellationError.self) { try await old.run() }
}

@Test func lateMountIsRemovedOnlyIfNew() throws {
    let config = try ShareConfig(address: "smb://gibt-es-nicht.invalid/Daten", username: "u")
    for isNew in [true, false] {
        let control = MountControl()
        var removed: [String] = []
        #expect(throws: CancellationError.self) {
            try ShareCheck.run(config: config, installID: "t", control: control, connect: { _, _ in
                control.cancel()
                return ("/Volumes/gibt-es-nicht", isNew)
            }, disconnect: { removed.append($0) }) { "p" }
        }
        #expect(removed == (isNew ? ["/Volumes/gibt-es-nicht"] : []))
    }
}

private struct IdleJob: ButlerJob {
    let id = "x", revision = "1", title = "x"
    let onCancel: @Sendable () -> Void
    func run() async throws -> JobReport { JobReport(summary: "") }
    func cancel() { onCancel() }
}

@MainActor @Test func stoppingTellsTheJob() async {
    await confirmation { done in JobRunner(job: IdleJob { done() }) { _, _ in }.stop() }
}

@Test func unreadableEntryKeepsTheOthers() throws {
    let name = "test-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    var w = Workplace()
    w.name = "Büro"
    w.devices = [Device(kind: .usb, key: "a", name: "a", isUnique: true)]
    let good = String(decoding: try JSONEncoder().encode(w), as: UTF8.self)
    let data = Data("[\(good),\(good.replacingOccurrences(of: "\"usb\"", with: "\"neu\""))]".utf8)
    defaults.set(data, forKey: "liste")
    #expect(StoredList.load("liste", from: defaults) == [w])
    #expect(defaults.data(forKey: "liste.unreadable") == data)

    defaults.set(Data("[\(good)]".utf8), forKey: "heil")
    #expect(StoredList.load("heil", from: defaults) == [w])
    #expect(defaults.data(forKey: "heil.unreadable") == nil)
    #expect(StoredList.load("fehlt", from: defaults) == [Workplace]())
}

@Test func probeDeletesOnlyItsOwnFile() throws {
    let d = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: d) }
    let link = d.appending(path: ".deskvalet-schreibtest-t").path
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "/dev/null")
    #expect(throws: SMBError.writeTest(step: .create, code: ELOOP)) {
        try WriteProbe.run(directory: d.path, id: "t", requiredType: "apfs")
    }
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == "/dev/null")
}
