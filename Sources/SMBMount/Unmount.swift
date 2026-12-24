import ButlerKit
import Foundation

public enum Unmount {
    /// Trennt ohne Zwang und ohne Fenster. Ist der Server nicht erreichbar, braucht macOS dafür
    /// etwa eine Minute; das ist noch kein Fehlschlag.
    public static func run(_ path: String) async throws {
        try await BlockingGate().run(timeout: 180) { try now(path) }
    }

    /// Dasselbe, blockiert aber.
    static func now(_ path: String) throws {
        let done = DispatchSemaphore(value: 0)
        let result = Box()
        FileManager.default.unmountVolume(at: URL(filePath: path), options: .withoutUI) { error in
            result.error = error
            done.signal()
        }
        done.wait()
        if let error = result.error { throw error }
    }

    /// Wird vor `signal` geschrieben und nach `wait` gelesen.
    private final class Box: @unchecked Sendable { var error: (any Error)? }
}
