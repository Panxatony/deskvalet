import Foundation

/// Entscheidet, wann Apps starten und wann nach dem Beenden gefragt wird. Kennt weder Geräte
/// noch Apps, die Zeit kommt von außen.
public struct WorkplaceEngine {
    public enum Action: Equatable, Sendable {
        case launch(UUID)
        case ask(UUID)
        /// Die Frage hat sich erledigt.
        case dismiss(UUID)
    }

    private struct State {
        var devices: [Device]
        var connected: Bool
        var goneSince: Date?
        var asking = false
    }

    /// So lange wird nach der Anmeldung auf Geräte gewartet.
    public static let loginWindow: TimeInterval = 30
    /// Kürzere Unterbrechungen zählen nicht als Trennen.
    public static let goneDelay: TimeInterval = 10
    /// Nach dem Aufwachen melden sich Docks und Displays verzögert zurück.
    public static let wakeGrace: TimeInterval = 20

    private var states: [UUID: State] = [:]
    /// Arbeitsplätze, deren Start nach der Anmeldung noch aussteht.
    private var armed: Set<UUID> = []
    private var loginUntil: Date?
    private var quietUntil: Date?
    private var asleep = false

    public init() {}

    public mutating func begin(_ workplaces: [Workplace], present: Set<String>, isLogin: Bool, now: Date) -> [Action] {
        for w in workplaces where w.enabled {
            states[w.id] = State(devices: w.devices, connected: !isLogin && w.isConnected(present))
            if isLogin { armed.insert(w.id) }
        }
        if isLogin { loginUntil = now.addingTimeInterval(Self.loginWindow) }
        return update(workplaces, present: present, now: now)
    }

    /// Bei jeder Änderung an Geräten oder Einstellungen und zu `nextDeadline` aufzurufen.
    public mutating func update(_ workplaces: [Workplace], present: Set<String>, now: Date) -> [Action] {
        var actions: [Action] = []
        let active = workplaces.filter(\.enabled)
        for (id, s) in states where !active.contains(where: { $0.id == id }) {
            if s.asking { actions.append(.dismiss(id)) }
            states[id] = nil
            armed.remove(id)
        }
        if let loginUntil, now > loginUntil {
            armed = []
            self.loginUntil = nil
        }

        for w in active {
            let here = w.isConnected(present)
            guard var s = states[w.id], s.devices == w.devices else {
                // Neu eingerichtet oder geändert: nur merken, nichts starten.
                if states[w.id]?.asking == true { actions.append(.dismiss(w.id)) }
                states[w.id] = State(devices: w.devices, connected: here)
                armed.remove(w.id)
                continue
            }
            if asleep { continue }
            if here {
                s.goneSince = nil
                if s.asking {
                    s.asking = false
                    actions.append(.dismiss(w.id))
                }
                if !s.connected {
                    s.connected = true
                    if armed.remove(w.id) != nil || w.launchesOnConnect { actions.append(.launch(w.id)) }
                }
            } else if s.connected {
                let since = s.goneSince ?? now
                s.goneSince = since
                if now >= confirmation(since) {
                    s.connected = false
                    s.goneSince = nil
                    s.asking = true
                    actions.append(.ask(w.id))
                }
            }
            states[w.id] = s
        }
        return actions
    }

    public mutating func sleep() { asleep = true }

    public mutating func wake(now: Date) {
        guard asleep else { return }
        asleep = false
        quietUntil = now.addingTimeInterval(Self.wakeGrace)
        for id in states.keys { states[id]?.goneSince = nil }
    }

    /// Der Nutzer hat geantwortet oder es gab nichts zu fragen.
    public mutating func answered(_ id: UUID) { states[id]?.asking = false }

    public func isConnected(_ id: UUID) -> Bool { states[id]?.connected ?? false }

    /// Zeitpunkt, zu dem `update` auch ohne Geräteänderung nötig ist.
    public var nextDeadline: Date? { asleep ? nil : states.values.compactMap(\.goneSince).map(confirmation).min() }

    private func confirmation(_ since: Date) -> Date {
        max(since.addingTimeInterval(Self.goneDelay), quietUntil ?? .distantPast)
    }

    /// Apps, die beim Trennen zur Wahl stehen: ohne solche, die ein anderer erkannter Arbeitsplatz braucht.
    public func appsToQuit(_ id: UUID, in workplaces: [Workplace]) -> [WorkplaceApp] {
        guard let w = workplaces.first(where: { $0.id == id }) else { return [] }
        let needed = Set(workplaces.filter { $0.id != id && $0.enabled && isConnected($0.id) }.flatMap(\.apps).map(\.bundleID))
        return w.apps.filter { !needed.contains($0.bundleID) }
    }
}
