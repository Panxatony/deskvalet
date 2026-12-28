import Foundation
import NetFS

enum ShareCheck {
    /// Mountet bei Bedarf und macht den Schreibtest. Blockiert; über `BlockingGate` aufrufen.
    /// - Parameters connect, disconnect: Nur für Tests austauschbar.
    /// - Returns: Pfad, unter dem das Share liegt.
    static func run(config: ShareConfig, installID: String, control: MountControl = MountControl(),
                    connect: (ShareConfig, String) throws -> (path: String, isNew: Bool) = mount,
                    disconnect: (String) throws -> Void = Unmount.now,
                    password: () throws -> String) throws -> String {
        try control.begin()
        let path: String
        if let entry = MountTable.current().first(where: { $0.matches(config) }) {
            path = entry.path
        } else {
            let mounted = try MountTurn.shared.run(server: "\(config.host):\(config.port ?? 445)") {
                // Beim Warten kann die Aufgabe weggefallen sein.
                if control.isCancelled { throw CancellationError() }
                return try connect(config, password())
            }
            path = mounted.path
            // Währenddessen ausgeschaltet oder geändert. Nur trennen, was gerade erst hier entstanden ist.
            if control.isCancelled {
                if mounted.isNew { try? disconnect(path) }
                throw CancellationError()
            }
            if mounted.isNew { control.didMount() }
        }
        try WriteProbe.run(directory: path, id: installID)
        return path
    }

    /// Wird das Share gerade erst getrennt, liegt sein Ordner noch kurz da und macOS wiche auf „Daten-1“ aus.
    /// Ein liegengebliebener Ordner hält das Verbinden nur einmal kurz auf.
    static func waitUntilGone(_ path: String, seconds: TimeInterval = 5) {
        let end = Date.now + seconds
        while FileManager.default.fileExists(atPath: path), .now < end { Thread.sleep(forTimeInterval: 0.1) }
    }

    private static func mount(_ config: ShareConfig, password: String) throws -> (path: String, isNew: Bool) {
        let before = Set(MountTable.current().map(\.path))
        let expected = "/Volumes/" + config.path.split(separator: "/").last!
        if !before.contains(expected) { waitUntilGone(expected) }
        let open = NSMutableDictionary()
        open[kNAUIOptionKey] = kNAUIOptionNoUI
        let options = NSMutableDictionary()
        options[kNetFSSoftMountKey] = true
        var points: Unmanaged<CFArray>?
        let rc = NetFSMountURLSync(config.url as CFURL, nil, config.username as CFString,
                                   password as CFString, open, options, &points)
        let mounted = (points?.takeRetainedValue() as? [String])?.first
        // EEXIST: schon gemountet, z. B. im Finder unter einem anderen Servernamen.
        guard rc == 0 || rc == EEXIST else { throw SMBError.mountFailed(rc) }
        if let mounted { return (mounted, rc == 0 && !before.contains(mounted)) }
        guard let entry = MountTable.current().first(where: { $0.matches(config) }) else {
            throw SMBError.notMounted
        }
        return (entry.path, false)
    }
}
