import Foundation

/// Verbindet Shares desselben Servers nacheinander. Gleichzeitige Versuche können sich in macOS verhaken:
/// Einer wird fertig, der andere wartet minutenlang auf eine Antwort des Servers.
final class MountTurn: @unchecked Sendable {
    static let shared = MountTurn()

    private let lock = NSLock()
    private var servers: [String: DispatchSemaphore] = [:]

    /// - Parameter patience: Danach geht es trotzdem weiter, damit ein hängendes Share die anderen nicht dauerhaft aufhält.
    func run<T>(server: String, patience: TimeInterval = 20, _ work: () throws -> T) rethrows -> T {
        let turn = lock.withLock { () -> DispatchSemaphore in
            let key = server.lowercased()
            let s = servers[key] ?? DispatchSemaphore(value: 1)
            servers[key] = s
            return s
        }
        let mine = turn.wait(timeout: .now() + patience) == .success
        defer { if mine { turn.signal() } }
        return try work()
    }
}
