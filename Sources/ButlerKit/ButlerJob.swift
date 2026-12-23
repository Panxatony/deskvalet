import Foundation

/// Eine wiederkehrende Aufgabe. Neue Fähigkeiten von Deskvalet implementieren nur dieses Protokoll;
/// Zeitplanung, Wiederholung, Status und Mitteilungen übernimmt der `JobRunner`.
public protocol ButlerJob: Sendable {
    /// Bleibt über Neustarts und Änderungen hinweg gleich.
    var id: String { get }
    /// Ändert sich mit der Konfiguration, damit der Runner neu startet.
    var revision: String { get }
    var title: String { get }
    func run() async throws -> JobReport
}

public struct JobReport: Equatable, Sendable {
    public let summary: String
    public let warning: LocalizedText?
    public init(summary: String, warning: LocalizedText? = nil) {
        self.summary = summary
        self.warning = warning
    }
}

/// Fehler, die nur der Nutzer beheben kann, werden selten statt laufend wiederholt.
public protocol JobFailure: Error {
    var needsUserAction: Bool { get }
}
