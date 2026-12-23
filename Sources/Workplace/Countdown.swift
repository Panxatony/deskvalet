import Foundation

/// Frist bis zum automatischen Beenden. Steht still, solange der Mac schläft, damit niemand
/// die Gelegenheit zum Eingreifen verpasst.
public struct Countdown: Sendable {
    public static let duration: TimeInterval = 30
    /// So viel Zeit bleibt nach dem Aufwachen mindestens.
    public static let minimumAfterWake: TimeInterval = 10

    private var deadline: Date
    private var paused: TimeInterval?

    public init(now: Date) { deadline = now.addingTimeInterval(Self.duration) }

    public func remaining(now: Date) -> TimeInterval { paused ?? max(0, deadline.timeIntervalSince(now)) }

    public func isOver(now: Date) -> Bool { paused == nil && now >= deadline }

    public mutating func pause(now: Date) {
        if paused == nil { paused = remaining(now: now) }
    }

    public mutating func resume(now: Date) {
        guard let left = paused else { return }
        paused = nil
        deadline = now.addingTimeInterval(max(left, Self.minimumAfterWake))
    }
}
