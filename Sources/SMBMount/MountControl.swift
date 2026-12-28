import Foundation

/// Merkt sich, ob eine Aufgabe noch gebraucht wird. Einen laufenden Verbindungsversuch kann macOS
/// nicht abbrechen: `NetFSMountURLCancel` meldet Erfolg, verbindet im Hintergrund aber weiter.
/// Deshalb läuft er zu Ende, und `ShareCheck` räumt danach auf.
final class MountControl: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var started = false
    private var mounted = false

    var isCancelled: Bool { lock.withLock { cancelled } }
    /// Hat die Aufgabe schon einmal auf das Share zugegriffen?
    var hasStarted: Bool { lock.withLock { started } }

    func didMount() { lock.withLock { mounted = true } }

    /// Wurde seit der letzten Abfrage neu verbunden?
    func takeMounted() -> Bool {
        lock.withLock {
            defer { mounted = false }
            return mounted
        }
    }

    func cancel() { lock.withLock { cancelled = true } }

    func begin() throws {
        try lock.withLock {
            started = true
            if cancelled { throw CancellationError() }
        }
    }
}
