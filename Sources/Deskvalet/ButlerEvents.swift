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
        }
    }

    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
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
