import AppKit
import ButlerKit
import SwiftUI

extension JobRunner {
    var display: (text: String, symbol: String) {
        switch state {
        case .waiting: (tr("Verbindung wird geprüft …", "Checking connection …"), "clock")
        case .ok(let r, let date):
            if let w = r.warning { (w.text, "exclamationmark.circle") }
            else { (tr("Beschreibbar, geprüft um \(date.formatted(date: .omitted, time: .shortened))", "Writable, checked at \(date.formatted(date: .omitted, time: .shortened))"), "checkmark.circle") }
        case .failed(let m, _): (m.text, "exclamationmark.triangle")
        }
    }
}

struct ButlerMenu: View {
    let butler: Butler
    let openSettings: () -> Void

    var body: some View {
        Text(butler.overall.text)
        Divider()
        ForEach(butler.runners) { r in
            Section(r.job.title) {
                Label(r.display.text, systemImage: r.display.symbol)
                if case .ok(let report, _) = r.state {
                    Button(tr("Im Finder öffnen", "Open in Finder")) { NSWorkspace.shared.open(URL(filePath: report.summary)) }
                }
            }
        }
        ForEach(butler.modules, id: \.id) { $0.menu() }
        Divider()
        Button(tr("Jetzt verbinden und prüfen", "Connect and Check Now")) { butler.triggerAll() }.disabled(butler.runners.isEmpty)
        Button(tr("Einstellungen …", "Settings …"), action: openSettings).keyboardShortcut(",")
        Divider()
        Button(tr("Mr Butler beenden", "Quit Mr Butler")) { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

/// Fliege in Statusfarbe. Das Ausrufezeichen bleibt, damit der Status nicht nur an der Farbe hängt.
/// Ohne Ergebnis (nichts eingerichtet, erste Prüfung) neutral in der Farbe der Menüleiste.
@MainActor
enum MenuIcon {
    static func image(for state: Overall) -> NSImage {
        let color: NSColor? = switch state {
        case .ok: .systemGreen
        case .warning: .systemYellow
        case .problem: .systemRed
        case .idle, .checking: nil
        }
        let alert = state == .problem || state == .warning
        let image = NSImage(size: NSSize(width: alert ? 25 : 18, height: 16), flipped: false) { _ in
            (color ?? .black).set()
            let p = NSBezierPath()
            for s in [-1.0, 1.0] {
                p.move(to: NSPoint(x: 9 + s * 1.5, y: 8))
                p.line(to: NSPoint(x: 9 + s * 7.5, y: 12.5))
                p.curve(to: NSPoint(x: 9 + s * 7.5, y: 3.5), controlPoint1: NSPoint(x: 9 + s * 8.8, y: 10),
                        controlPoint2: NSPoint(x: 9 + s * 8.8, y: 6))
                p.close()
            }
            p.lineJoinStyle = .round
            p.lineWidth = 1
            p.fill()
            p.stroke()
            NSBezierPath(roundedRect: NSRect(x: 7, y: 5.8, width: 4, height: 4.4), xRadius: 1.2, yRadius: 1.2).fill()
            if alert {
                NSBezierPath(roundedRect: NSRect(x: 21, y: 6.5, width: 2.2, height: 7), xRadius: 1.1, yRadius: 1.1).fill()
                NSBezierPath(ovalIn: NSRect(x: 20.9, y: 2.6, width: 2.4, height: 2.4)).fill()
            }
            return true
        }
        image.isTemplate = color == nil
        return image
    }
}
