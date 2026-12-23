import Foundation

public enum RetryPolicy {
    public static let healthyInterval: TimeInterval = 300
    public static let userActionInterval: TimeInterval = 1800

    /// 5, 10, 20, 40, danach 60 Sekunden.
    public static func delay(afterFailures n: Int) -> TimeInterval {
        min(60, 5 * pow(2, Double(max(0, min(n, 10) - 1))))
    }
}
