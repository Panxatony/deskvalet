import Foundation

/// Schreibt eine kleine Datei, liest sie zurück, vergleicht und löscht sie.
public enum WriteProbe {
    public static func run(directory: String, id: String, requiredType: String = "smbfs") throws {
        let dir = open(directory, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard dir >= 0 else { throw SMBError.writeTest(step: .openFolder, code: errno) }
        defer { close(dir) }

        // Am geöffneten Ordner prüfen: So landet nichts auf der lokalen Platte,
        // auch wenn das Share genau jetzt verschwindet.
        var fs = statfs()
        guard fstatfs(dir, &fs) == 0 else { throw SMBError.writeTest(step: .checkVolume, code: errno) }
        guard MountTable.cString(fs.f_fstypename) == requiredType else { throw SMBError.notSMB(directory) }

        // Fester Name pro Installation: Ein Rest nach einem Absturz wird beim nächsten Mal ersetzt.
        let name = ".deskvalet-schreibtest-\(id)"
        let data = (0..<4096).map { _ in UInt8.random(in: .min ... .max) }
        let fd = openat(dir, name, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o600)
        // Nichts angelegt, also auch nichts zu löschen.
        guard fd >= 0 else { throw SMBError.writeTest(step: .create, code: errno) }
        do {
            try write(data, to: fd)
            guard try read(dir: dir, name: name, limit: data.count + 1) == data else {
                throw SMBError.contentMismatch
            }
        } catch {
            unlinkat(dir, name, 0)
            throw error
        }
        guard unlinkat(dir, name, 0) == 0 else { throw SMBError.writeTest(step: .delete, code: errno) }
    }

    /// Schließt `fd` in jedem Fall.
    private static func write(_ data: [UInt8], to fd: Int32) throws {
        var isOpen = true
        defer { if isOpen { close(fd) } }
        var offset = 0
        while offset < data.count {
            let n = data[offset...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw SMBError.writeTest(step: .write, code: n < 0 ? errno : EIO) }
            offset += n
        }
        guard fsync(fd) == 0 else { throw SMBError.writeTest(step: .sync, code: errno) }
        isOpen = false
        // SMB meldet Schreibfehler teils erst beim Schließen.
        guard close(fd) == 0 else { throw SMBError.writeTest(step: .close, code: errno) }
    }

    private static func read(dir: Int32, name: String, limit: Int) throws -> [UInt8] {
        let fd = openat(dir, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw SMBError.writeTest(step: .reopen, code: errno) }
        defer { close(fd) }
        _ = fcntl(fd, F_NOCACHE, 1)
        var result: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: limit)
        while result.count < limit {
            let n = Darwin.read(fd, &chunk, limit - result.count)
            if n < 0 && errno == EINTR { continue }
            guard n >= 0 else { throw SMBError.writeTest(step: .read, code: errno) }
            if n == 0 { break }
            result += chunk[..<n]
        }
        return result
    }
}
