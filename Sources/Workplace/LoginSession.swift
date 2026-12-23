import Foundation

/// Die laufende Anmeldung am Mac. Damit starten Apps nur einmal pro Anmeldung, auch wenn
/// Mr Butler zwischendurch neu startet.
public struct LoginSession: Sendable {
    public let id: String
    public let start: Date

    public static func current() -> LoginSession {
        let boot = bootID()
        setutxent()
        defer { endutxent() }
        while let entry = getutxent() {
            let e = entry.pointee
            guard e.ut_type == Int16(USER_PROCESS), text(e.ut_line) == "console", text(e.ut_user) == NSUserName() else { continue }
            return LoginSession(id: "\(boot)-\(e.ut_tv.tv_sec)", start: Date(timeIntervalSince1970: TimeInterval(e.ut_tv.tv_sec)))
        }
        return LoginSession(id: boot, start: Date(timeIntervalSinceNow: -ProcessInfo.processInfo.systemUptime))
    }

    /// Ein Start von Hand lange nach der Anmeldung zählt nicht als Anmeldung.
    public func isFresh(lastSeen: String?, now: Date = .now) -> Bool {
        id != lastSeen && now.timeIntervalSince(start) < 300
    }

    private static func bootID() -> String {
        var buffer = [CChar](repeating: 0, count: 64), size = 64
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return "?" }
        return buffer.withUnsafeBytes { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private static func text<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
