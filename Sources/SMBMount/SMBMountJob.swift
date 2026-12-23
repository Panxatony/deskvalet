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
    /// Ein Gate pro Share: Ein hängender Server blockiert die anderen nicht.
    private let gate = BlockingGate()

    public init(id: String, revision: String, title: LocalizedText, config: Result<ShareConfig, SMBError>,
                installID: String, password: @escaping @Sendable () throws -> String) {
        self.id = id
        self.revision = revision
        titleText = title
        self.config = config
        self.installID = installID
        self.password = password
    }

    public func run() async throws -> JobReport {
        let config = try config.get()
        let path = try await gate.run(timeout: 60) { [installID, password] in
            try ShareCheck.run(config: config, installID: installID, password: password)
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
