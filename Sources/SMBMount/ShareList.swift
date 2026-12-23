import Foundation

/// Adresse eines Servers ohne Freigabe, z. B. "smb://nas.local" oder "nas.local".
public struct ServerAddress: Equatable, Sendable {
    public let host: String
    public let port: Int?

    /// Liefert nil, wenn die Adresse ungültig ist oder schon eine Freigabe enthält.
    public init?(_ address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = URLComponents(string: trimmed.contains("://") ? trimmed : "smb://" + trimmed),
              c.scheme?.lowercased() == "smb", let host = c.host, !host.isEmpty, c.password == nil,
              c.path.allSatisfy({ $0 == "/" })
        else { return nil }
        self.host = host
        port = c.port
    }

    public func address(of share: String) -> String {
        var c = URLComponents()
        c.scheme = "smb"
        c.host = host
        c.port = port
        c.path = "/" + share
        return c.string ?? ""
    }
}

public enum ShareList {
    /// Fragt die Freigaben eines Servers ab. Blockiert bis zu `timeout` Sekunden.
    public static func fetch(server: ServerAddress, username: String, password: String,
                             tool: String = "/usr/bin/smbutil", timeout: TimeInterval = 20) throws -> [String] {
        let user = username.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let target = "//\(user)@\(server.host)" + (server.port.map { ":\($0)" } ?? "")
        // Ist das Konto auf dem Server schon angemeldet, fragt smbutil trotz -f nicht nach dem Passwort.
        let result = try PasswordPrompt.run(tool, ["view", "-f", target], password: password, timeout: timeout)
        if result.status == EX_NOPERM, !result.asked { throw SMBError.rejectedWithoutPassword }
        guard result.status == 0 else { throw SMBError.listFailed(result.status) }
        return parse(result.output)
    }

    /// Nur Laufwerke, ohne versteckte Freigaben wie IPC$ oder ADMIN$.
    static func parse(_ output: Data) -> [String] {
        let lines = output.split { $0 == UInt8(ascii: "\n") || $0 == UInt8(ascii: "\r") }.map { Data($0) }
        guard let header = lines.firstIndex(where: { $0.starts(with: Data("Share".utf8)) }),
              let column = lines[header].range(of: Data("Type".utf8))?.lowerBound else { return [] }
        let names = lines[(header + 1)...].compactMap { line -> String? in
            // Die Spalten sind nach Bytes ausgerichtet, nicht nach Zeichen (Umlaute).
            let type = Data("Disk".utf8)
            var split: Int?
            if line.count >= column + type.count, line[column - 1] == UInt8(ascii: " "),
               line[column..<(column + type.count)] == type {
                split = column
            } else if let r = line.range(of: Data(" Disk".utf8), options: .backwards), r.lowerBound >= column {
                split = r.lowerBound // Name länger als die Spalte
            }
            guard let split else { return nil }
            let name = String(decoding: line[..<split], as: UTF8.self).trimmingCharacters(in: .whitespaces)
            return name.isEmpty || name.hasSuffix("$") ? nil : name
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// Startet ein Programm mit eigenem Pseudo-Terminal und beantwortet dort die Passwortfrage.
/// So steht das Passwort nie in der Prozessliste.
enum PasswordPrompt {
    /// Mit abschließendem nil, wie posix_spawn es erwartet. Muss freigegeben werden.
    private static func cStrings(_ strings: [String]) -> [UnsafeMutablePointer<CChar>?] {
        strings.map { (s: String) in strdup(s) } + [nil]
    }

    /// Das Programm läuft unter `script`: Direkt mit posix_spawn an einem Pseudo-Terminal gestartet,
    /// meldet smbutil einen Anmeldefehler, ohne je nach dem Passwort zu fragen.
    static func run(_ tool: String, _ arguments: [String], password: String,
                    timeout: TimeInterval) throws -> (status: Int32, output: Data, asked: Bool) {
        var master: Int32 = -1, slave: Int32 = -1
        var path = [CChar](repeating: 0, count: 128)
        guard openpty(&master, &slave, &path, nil, nil) == 0 else { throw POSIXError(.EIO) }
        defer { close(master) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, path, O_RDWR, 0)
        posix_spawn_file_actions_adddup2(&actions, 0, 1)
        posix_spawn_file_actions_adddup2(&actions, 0, 2)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))

        let script = "/usr/bin/script"
        var argv = cStrings([script, "-q", "/dev/null", tool] + arguments)
        var env = cStrings(["LC_ALL=C", "PATH=/usr/bin:/bin"])
        defer { (argv + env).forEach { free($0) } }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, script, &actions, &attributes, &argv, &env)
        close(slave) // Danach endet das Lesen, sobald das Programm fertig ist.
        guard rc == 0 else { throw POSIXError(POSIXErrorCode(rawValue: rc) ?? .EIO) }

        let deadline = Date.now.addingTimeInterval(timeout)
        var output = Data(), asked = false, timedOut = false, rejected = false
        var buffer = [UInt8](repeating: 0, count: 4096)
        var fd = pollfd(fd: master, events: Int16(POLLIN), revents: 0)
        while true {
            let left = deadline.timeIntervalSinceNow
            if left <= 0 { timedOut = true; break }
            if poll(&fd, 1, Int32(left * 1000) + 1) <= 0 { continue }
            let n = read(master, &buffer, buffer.count)
            if n <= 0 { break }
            output.append(contentsOf: buffer[..<n])
            // Erst nach der Frage antworten, vorher verwirft das Programm die Eingabe.
            guard String(decoding: output, as: UTF8.self)
                .range(of: #"assword[^\n]*:\s*$"#, options: .regularExpression) != nil else { continue }
            if asked { rejected = true; break }
            asked = true
            output.removeAll()
            let line = Array((password + "\n").utf8)
            _ = line.withUnsafeBytes { write(master, $0.baseAddress, $0.count) }
        }
        // Beendet auch das Programm darunter: Es verliert sein Terminal.
        if timedOut || rejected { kill(pid, SIGKILL) }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
        if timedOut { throw SMBError.mountFailed(ETIMEDOUT) }
        if rejected { return (EX_NOPERM, output, true) }
        return (status & 0x7f == 0 ? (status >> 8) & 0xff : -1, output, asked)
    }
}
