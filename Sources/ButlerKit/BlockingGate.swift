import Foundation

public enum GateError: Error, Equatable, LocalizedError {
    case timeout
    case stillHanging

    public var errorDescription: String? {
        switch self {
        case .timeout: tr("Zeitüberschreitung: keine Antwort.", "Timed out: no response.")
        case .stillHanging: tr("Der vorherige Zugriff hängt noch: keine Antwort.", "The previous access is still stuck: no response.")
        }
    }
}

/// Führt blockierende Arbeit mit Zeitlimit aus. Ein hängender Netzwerkzugriff lässt sich nicht
/// abbrechen; solange er hängt, wird kein zweiter gestartet.
public final class BlockingGate: @unchecked Sendable {
    private let lock = NSLock()
    private var busy = false

    public init() {}

    public func run<T: Sendable>(timeout: TimeInterval,
                                 _ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let started = lock.withLock { () -> Bool in
                if busy { return false }
                busy = true
                return true
            }
            guard started else { return continuation.resume(throwing: GateError.stillHanging) }
            let once = Once(continuation)
            Thread.detachNewThread {
                let result = Result { try work() }
                self.lock.withLock { self.busy = false }
                once.resume(result)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                once.resume(.failure(GateError.timeout))
            }
        }
    }

    private final class Once<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, any Error>?
        init(_ c: CheckedContinuation<T, any Error>) { continuation = c }
        func resume(_ result: Result<T, any Error>) {
            let c = lock.withLock { () -> CheckedContinuation<T, any Error>? in
                defer { continuation = nil }
                return continuation
            }
            c?.resume(with: result)
        }
    }
}
