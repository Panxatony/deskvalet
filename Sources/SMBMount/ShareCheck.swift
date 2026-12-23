import Foundation
import NetFS

public enum ShareCheck {
    /// Mountet bei Bedarf und macht den Schreibtest. Blockiert; über `BlockingGate` aufrufen.
    /// - Returns: Pfad, unter dem das Share liegt.
    public static func run(config: ShareConfig, installID: String,
                           password: () throws -> String) throws -> String {
        let path: String
        if let entry = MountTable.current().first(where: { $0.matches(config) }) {
            path = entry.path
        } else {
            path = try mount(config, password: password())
        }
        try WriteProbe.run(directory: path, id: installID)
        return path
    }

    static func mount(_ config: ShareConfig, password: String) throws -> String {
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
        if let mounted { return mounted }
        guard let entry = MountTable.current().first(where: { $0.matches(config) }) else {
            throw SMBError.notMounted
        }
        return entry.path
    }
}
