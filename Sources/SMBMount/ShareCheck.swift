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
            let mounted = try connect(config, password())
            path = mounted.path
            // Währenddessen ausgeschaltet oder geändert. Nur trennen, was gerade erst hier entstanden ist.
            if control.isCancelled {
                if mounted.isNew { try? disconnect(path) }
                throw CancellationError()
            }
        }
        try WriteProbe.run(directory: path, id: installID)
        return path
    }

    private static func mount(_ config: ShareConfig, password: String) throws -> (path: String, isNew: Bool) {
        let before = Set(MountTable.current().map(\.path))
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
