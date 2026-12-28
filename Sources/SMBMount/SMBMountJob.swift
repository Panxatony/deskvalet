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
    private let gate: BlockingGate
    private let control = MountControl()

    /// - Parameter gate: Eines pro Share, auch über Änderungen hinweg. So blockiert ein hängender
    ///   Server die anderen nicht, und an einem Share arbeiten nie zwei Versuche zugleich.
    public init(id: String, revision: String, title: LocalizedText, config: Result<ShareConfig, SMBError>,
                installID: String, gate: BlockingGate = BlockingGate(), condition: @escaping @Sendable () async throws -> Void = {},
                password: @escaping @Sendable () throws -> String) {
        self.id = id
        self.revision = revision
        titleText = title
        self.config = config
        self.installID = installID
        self.gate = gate
        self.password = password
        self.condition = condition
    }

    public func cancel() { control.cancel() }

    public func run() async throws -> JobReport {
        let config = try config.get()
        // Vor jedem Zugriff auf Schlüsselbund und Server.
        try await condition()
        let path: String
        do {
            path = try await gate.run(timeout: 60) { [installID, password, control] in
                try ShareCheck.run(config: config, installID: installID, control: control, password: password)
            }
        } catch GateError.stillHanging where !control.hasStarted {
            // Noch der Versuch von vor der Änderung, also keine Störung dieser Aufgabe.
            throw JobOnHold(reason: LocalizedText { tr("Der vorherige Versuch läuft noch", "The previous attempt is still running") }, retryAfter: 3)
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
                         },
                         isNew: control.takeMounted())
    }
}
