import Foundation

/// Wege zum Server. Beides blockiert (Namensauflösung), deshalb nicht auf dem Hauptthread aufrufen.
public enum Route {
    /// Eigene Adressen, über die macOS den Server ansprechen würde. Es wird nichts an ihn gesendet.
    public static func localAddresses(to host: String, port: Int?) -> Set<String> {
        var result: Set<String> = []
        for target in resolve(host, port) {
            let s = socket(target.family, SOCK_DGRAM, 0)
            guard s >= 0 else { continue }
            defer { close(s) }
            guard target.connect(s) == 0 else { continue }
            var me = sockaddr_storage(), length = socklen_t(MemoryLayout<sockaddr_storage>.size)
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let rc = withUnsafeMutablePointer(to: &me) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getsockname(s, $0, &length) == 0 ? getnameinfo($0, length, &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) : -1
                }
            }
            if rc == 0 { result.insert(String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)) }
        }
        return result
    }

    /// Baut nur eine TCP-Verbindung auf und meldet sich nicht an.
    public static func answers(_ host: String, port: Int?, timeout: TimeInterval = 4) -> Bool {
        let deadline = Date.now + timeout
        for target in resolve(host, port) {
            let s = socket(target.family, SOCK_STREAM, 0)
            guard s >= 0 else { continue }
            defer { close(s) }
            _ = fcntl(s, F_SETFL, O_NONBLOCK)
            if target.connect(s) == 0 { return true }
            guard errno == EINPROGRESS else { continue }
            var p = pollfd(fd: s, events: Int16(POLLOUT), revents: 0)
            guard poll(&p, 1, Int32(max(0, deadline.timeIntervalSinceNow) * 1000)) == 1 else { continue }
            var code: Int32 = 0, length = socklen_t(MemoryLayout<Int32>.size)
            if getsockopt(s, SOL_SOCKET, SO_ERROR, &code, &length) == 0, code == 0 { return true }
        }
        return false
    }

    private struct Target {
        let family: Int32
        let address: Data
        func connect(_ s: Int32) -> Int32 {
            address.withUnsafeBytes { Darwin.connect(s, $0.baseAddress!.assumingMemoryBound(to: sockaddr.self), socklen_t(address.count)) }
        }
    }

    private static func resolve(_ host: String, _ port: Int?) -> [Target] {
        // In Adressen stehen IPv6-Adressen in eckigen Klammern, getaddrinfo kennt sie nur ohne.
        let host = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "\(port ?? 445)", &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        return sequence(first: list, next: { $0?.pointee.ai_next }).compactMap { $0 }.map {
            Target(family: $0.pointee.ai_family, address: Data(bytes: $0.pointee.ai_addr, count: Int($0.pointee.ai_addrlen)))
        }
    }
}
