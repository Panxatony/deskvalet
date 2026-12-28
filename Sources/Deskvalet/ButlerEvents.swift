import ButlerKit
import Foundation
import UserNotifications

@MainActor
enum ButlerEvents {
    private static var lastLogged: [String: String] = [:]

    static func handle(job: any ButlerJob, event: JobEvent) {
        switch event {
        case .succeeded(let r): log(job, "OK: \(r.warning?.text ?? r.summary)")
        case .failed(let m): log(job, tr("FEHLER: \(m)", "ERROR: \(m)"))
        case .held(let m): log(job, tr("WARTET: \(m)", "ON HOLD: \(m)"))
        case .alert(let m): notify(job, m)
        case .recovered: notify(job, tr("Funktioniert wieder.", "Working again."))
        case .reconnected: connected.add(job.title)
        }
    }

    // MARK: Verbinden und Trennen

    static let connectionsKey = "notify.connections"
    private static let connected = NoticeBatch { connectionNotice($0, connected: true) }
    private static let disconnected = NoticeBatch { connectionNotice($0, connected: false) }

    static func didDisconnect(_ title: String) { disconnected.add(title) }

    private static func connectionNotice(_ names: [String], connected: Bool) {
        guard UserDefaults.standard.object(forKey: connectionsKey) as? Bool ?? true else { return }
        let c = UNMutableNotificationContent()
        c.title = switch (connected, names.count == 1) {
        case (true, true): tr("Netzlaufwerk verbunden", "Network drive connected")
        case (true, false): tr("Netzlaufwerke verbunden", "Network drives connected")
        case (false, true): tr("Netzlaufwerk getrennt", "Network drive disconnected")
        case (false, false): tr("Netzlaufwerke getrennt", "Network drives disconnected")
        }
        c.body = names.joined(separator: "\n")
        // Gleiche Kennung: Die neue Mitteilung ersetzt die alte, statt sich zu stapeln.
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "connections", content: c, trigger: nil))
    }

    // MARK: Erlaubnis

    /// Nötig, damit Mitteilungen auch erscheinen, wenn gerade ein Fenster von Deskvalet vorn ist.
    private static let presenter = NoticePresenter()
    static func start() { UNUserNotificationCenter.current().delegate = presenter }

    static func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    /// Nur Änderungen protokollieren, nicht jede Wiederholung.
    private static func log(_ job: any ButlerJob, _ text: String) {
        guard lastLogged[job.id] != text else { return }
        lastLogged[job.id] = text
        ButlerLog.write("\(job.title) – \(text)")
    }

    private static func notify(_ job: any ButlerJob, _ text: String) {
        let c = UNMutableNotificationContent()
        c.title = job.title
        c.body = text
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: job.id, content: c, trigger: nil))
    }
}

private final class NoticePresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }
}

@MainActor
enum ButlerLog {
    static let url = URL.libraryDirectory.appending(path: "Logs/Deskvalet.log")

    static func write(_ text: String) {
        let line = Data("\(Date.now.formatted(.iso8601)) \(text)\n".utf8)
        if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, size > 1_000_000 {
            let old = url.appendingPathExtension("old")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.moveItem(at: url, to: old)
        }
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: line)
        } else {
            try? line.write(to: url)
        }
    }
}
