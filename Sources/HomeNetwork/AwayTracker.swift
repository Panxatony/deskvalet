import Foundation

/// Entscheidet, wann für noch verbundene Shares gefragt wird, ob sie getrennt werden sollen.
public struct AwayTracker: Sendable {
    /// Kurze Wechsel zwischen WLAN, Kabel und VPN lösen keine Frage aus.
    public static let delay: TimeInterval = 10
    /// Nach dem Aufwachen dauert es, bis das WLAN wieder steht.
    public static let wakeGrace: TimeInterval = 20

    private var since: [UUID: Date] = [:]
    private var answered: Set<UUID> = []
    private var asleep = false
    private var quietUntil = Date.distantPast

    public init() {}

    /// - Parameter away: Shares, die verbunden sind, obwohl ihre Regel es gerade nicht erlaubt.
    /// - Returns: Shares, nach denen gefragt werden soll. Leer: ein offenes Fenster schließen.
    public mutating func update(away: Set<UUID>, now: Date) -> Set<UUID> {
        since = since.filter { away.contains($0.key) }
        answered.formIntersection(away)
        guard !asleep else { return [] }
        for id in away where since[id] == nil { since[id] = now }
        guard now >= quietUntil else { return [] }
        return Set(since.filter { now.timeIntervalSince($0.value) >= Self.delay && !answered.contains($0.key) }.keys)
    }

    /// „Verbunden lassen“ gilt, bis das Share wieder regulär erreichbar war.
    public mutating func answer(_ ids: Set<UUID>) { answered.formUnion(ids) }

    public mutating func sleep() {
        asleep = true
        since = [:]
    }

    public mutating func wake(now: Date) {
        asleep = false
        since = [:]
        quietUntil = now.addingTimeInterval(Self.wakeGrace)
    }

    public var nextDeadline: Date? {
        guard !asleep else { return nil }
        return since.filter { !answered.contains($0.key) }.map { max($0.value.addingTimeInterval(Self.delay), quietUntil) }.min()
    }
}
