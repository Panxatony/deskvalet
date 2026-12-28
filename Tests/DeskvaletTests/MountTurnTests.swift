import Foundation
import Testing
@testable import SMBMount

private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var active = 0
    private(set) var most = 0
    func work(_ seconds: TimeInterval = 0.05) {
        lock.withLock { active += 1; most = max(most, active) }
        Thread.sleep(forTimeInterval: seconds)
        lock.withLock { active -= 1 }
    }
}

private func inParallel(_ jobs: [@Sendable () -> Void]) async {
    await withCheckedContinuation { done in
        let group = DispatchGroup()
        for job in jobs {
            group.enter()
            Thread.detachNewThread { job(); group.leave() }
        }
        group.notify(queue: .global()) { done.resume() }
    }
}

@Test func sameServerConnectsOneAfterTheOther() async {
    let turn = MountTurn(), log = Log()
    await inParallel(["nas.local", "NAS.local", "nas.local"].map { host in { turn.run(server: host) { log.work() } } })
    #expect(log.most == 1)
}

@Test func hangingShareDoesNotBlockForever() async {
    let turn = MountTurn(), log = Log()
    // Anderer Server: ohne Warten. Gleicher Server: nach Ablauf der Geduld.
    await inParallel([{ turn.run(server: "a") { log.work(1) } }, { turn.run(server: "b") { log.work(1) } }])
    #expect(log.most == 2)
    let slow = Log()
    await inParallel((0..<2).map { _ in { turn.run(server: "a", patience: 0.1) { slow.work(1) } } })
    #expect(slow.most == 2)
}

@Test func turnIsFreeAfterError() {
    struct Oops: Error {}
    let turn = MountTurn()
    #expect(throws: Oops.self) { try turn.run(server: "a") { throw Oops() } }
    let start = Date.now
    turn.run(server: "a", patience: 5) {}
    #expect(Date.now.timeIntervalSince(start) < 1)
}

@Test func waitsForTheOldFolder() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    var start = Date.now
    ShareCheck.waitUntilGone(folder.path, seconds: 0.3)
    #expect(Date.now.timeIntervalSince(start) >= 0.3)
    // Verschwindet er währenddessen, geht es gleich weiter.
    Thread.detachNewThread {
        Thread.sleep(forTimeInterval: 0.3)
        try? FileManager.default.removeItem(at: folder)
    }
    start = .now
    ShareCheck.waitUntilGone(folder.path, seconds: 10)
    #expect(Date.now.timeIntervalSince(start) < 5)
}
