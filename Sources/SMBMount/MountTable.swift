import Foundation

public struct MountEntry: Equatable, Sendable {
    public let source: String
    public let path: String
    public let type: String

    public init(source: String, path: String, type: String) {
        self.source = source
        self.path = path
        self.type = type
    }

    /// Vergleicht "//user@host:port/share" mit der Konfiguration.
    public func matches(_ config: ShareConfig) -> Bool {
        guard type == "smbfs", source.hasPrefix("//") else { return false }
        let rest = source.dropFirst(2)
        guard let slash = rest.firstIndex(of: "/") else { return false }
        var server = String(rest[..<slash])
        if let at = server.lastIndex(of: "@") { server = String(server[server.index(after: at)...]) }
        if let port = config.port, server.hasSuffix(":\(port)") {
            server = String(server.dropLast("\(port)".count + 1))
        }
        let raw = rest[rest.index(after: slash)...].split(separator: "/").joined(separator: "/")
        let share = raw.removingPercentEncoding ?? raw
        return server.caseInsensitiveCompare(config.host) == .orderedSame
            && share.caseInsensitiveCompare(config.path) == .orderedSame
    }
}

public enum MountTable {
    /// MNT_NOWAIT fragt keine Server ab und blockiert deshalb auch bei toten Shares nicht.
    public static func current() -> [MountEntry] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        var buffer = Array(repeating: statfs(), count: Int(count) + 8)
        let size = Int32(buffer.count * MemoryLayout<statfs>.stride)
        let filled = getfsstat(&buffer, size, MNT_NOWAIT)
        guard filled > 0 else { return [] }
        return buffer.prefix(Int(filled)).map {
            MountEntry(source: cString($0.f_mntfromname), path: cString($0.f_mntonname),
                       type: cString($0.f_fstypename))
        }
    }

    static func cString<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
