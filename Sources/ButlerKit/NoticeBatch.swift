import Foundation

/// Sammelt kurz hintereinander eintreffende Namen, damit mehrere Shares nur eine Mitteilung auslösen.
@MainActor
public final class NoticeBatch {
    private let delay: TimeInterval
    private let send: ([String]) -> Void
    private var names: [String] = []

    public init(delay: TimeInterval = 3, send: @escaping ([String]) -> Void) {
        self.delay = delay
        self.send = send
    }

    public func add(_ name: String) {
        if names.isEmpty {
            Task {
                try? await Task.sleep(for: .seconds(delay))
                let all = names
                names = []
                send(all)
            }
        }
        if !names.contains(name) { names.append(name) }
    }
}
