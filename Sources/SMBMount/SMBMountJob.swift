import ButlerKit
import Foundation

public struct SMBMountJob: ButlerJob {
    public let id: String
    public let revision: String
    public var title: String { titleText.text }
    private let titleText: LocalizedText
    private let config: Result<ShareConfig, SMBError>
    private let installID: String
    private let password: @Sendable () throws -> String
    private let condition: @Sendable () async throws -> Void
    /// Ein Gate pro Share: Ein hängender Server blockiert die anderen nicht.
    private let gate = BlockingGate()

    public init(id: String, revision: String, title: LocalizedText, config: Result<ShareConfig, SMBError>,
                installID: String, condition: @escaping @Sendable () async throws -> Void = {},
                password: @escaping @Sendable () throws -> String) {
        self.id = id
        self.revision = revision
        titleText = title
        self.config = config
        self.installID = installID
        self.password = password
        self.condition = condition
    }

    public func run() async throws -> JobReport {
        let config = try config.get()
        // Vor jedem Zugriff auf Schlüsselbund und Server.
        try await condition()
        let path: String
        do {
            path = try await gate.run(timeout: 60) { [installID, password] in
                try ShareCheck.run(config: config, installID: installID, password: password)
            }
        } catch {
            // Hat der Mac das Netz währenddessen verlassen, ist das keine Störung.
            try await condition()
            throw error
        }
        // Liegt unter /Volumes schon ein gleichnamiger Eintrag, vergibt macOS "Daten-1".
        let expected = String(config.path.split(separator: "/").last!)
        let actual = URL(filePath: path).lastPathComponent
        let same = actual.compare(expected, options: .caseInsensitive) == .orderedSame
        return JobReport(summary: path,
                         warning: same ? nil : LocalizedText {
                             tr("Liegt unter \(path), nicht unter /Volumes/\(expected)",
                                "Mounted at \(path), not at /Volumes/\(expected)")
                         })
    }
}
