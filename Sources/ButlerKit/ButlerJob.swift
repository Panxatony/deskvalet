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
    /// Die Aufgabe wird nicht mehr gebraucht, auch wenn sie gerade noch läuft.
    func cancel()
}

extension ButlerJob {
    public func cancel() {}
}

public struct JobReport: Equatable, Sendable {
    public let summary: String
    public let warning: LocalizedText?
    /// Erst durch diesen Lauf hergestellt, vorher bestand die Verbindung nicht.
    public let isNew: Bool
    public init(summary: String, warning: LocalizedText? = nil, isNew: Bool = false) {
        self.summary = summary
        self.warning = warning
        self.isNew = isNew
    }
}

/// Eine Voraussetzung fehlt, zum Beispiel das richtige Netz. Das ist kein Fehler: kein Rot, keine Mitteilung.
public struct JobOnHold: Error {
    public let reason: LocalizedText
    public let retryAfter: TimeInterval
    public init(reason: LocalizedText, retryAfter: TimeInterval) {
        self.reason = reason
        self.retryAfter = retryAfter
    }
}

/// Fehler, die nur der Nutzer beheben kann, werden selten statt laufend wiederholt.
public protocol JobFailure: Error {
    var needsUserAction: Bool { get }
}
