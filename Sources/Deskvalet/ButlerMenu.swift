import AppKit
import ButlerKit
import SwiftUI

extension JobRunner {
    var display: (text: String, symbol: String) {
        switch state {
        case .waiting: (tr("Verbindung wird geprüft …", "Checking connection…"), "clock")
        case .onHold(let reason): (reason.text, "pause.circle")
        case .ok(let r, let date):
            if let w = r.warning { (w.text, "exclamationmark.circle") }
            else { (tr("Beschreibbar, geprüft um \(date.formatted(date: .omitted, time: .shortened))", "Writable, checked at \(date.formatted(date: .omitted, time: .shortened))"), "checkmark.circle") }
        case .failed(let m, _): (m.text, "exclamationmark.triangle")
        }
    }
}

struct ButlerMenu: View {
    let butler: Butler
    let updates: UpdateChecker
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
        // Betrifft nur die Shares und steht deshalb vor den Arbeitsplätzen.
        if !butler.runners.isEmpty {
            Button(tr("Jetzt verbinden und prüfen", "Connect and Check Now")) { butler.triggerAll() }
        }
        ForEach(butler.modules, id: \.id) { $0.menu() }
        Divider()
        // Nur hier und in den Einstellungen: Ein Update ist kein Grund für eine gelbe Glocke.
        if let version = updates.available {
            Button(tr("Version \(version) verfügbar …", "Version \(version) available…"), systemImage: "arrow.down.circle") {
                NSWorkspace.shared.open(ReleaseFeed.page)
            }
        }
        Button(tr("Einstellungen …", "Settings…"), systemImage: "gearshape", action: openSettings).keyboardShortcut(",")
        Divider()
        Button(tr("Deskvalet beenden", "Quit Deskvalet")) { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

/// Servierglocke in Statusfarbe. Das Ausrufezeichen bleibt, damit der Status nicht nur an der Farbe hängt.
/// Ohne Ergebnis (nichts eingerichtet, erste Prüfung, falsches Netz) neutral in der Farbe der Menüleiste.
@MainActor
enum MenuIcon {
    static func image(for state: Overall) -> NSImage {
        let color: NSColor? = switch state {
        case .ok: .systemGreen
        case .warning: .systemYellow
        case .problem: .systemRed
        case .idle, .checking, .onHold: nil
        }
        let alert = state == .problem || state == .warning
        let image = NSImage(size: NSSize(width: alert ? 25 : 18, height: 16), flipped: false) { _ in
            (color ?? .black).set()
            NSBezierPath(ovalIn: NSRect(x: 7.4, y: 12, width: 3.2, height: 3.2)).fill()
            let dome = NSBezierPath()
            dome.move(to: NSPoint(x: 2, y: 4.8))
            dome.appendArc(withCenter: NSPoint(x: 9, y: 4.8), radius: 7.4, startAngle: 180, endAngle: 0, clockwise: true)
            dome.close()
            // Ausgesparte Fliege wie auf dem App-Icon.
            for s in [-1.0, 1.0] {
                dome.move(to: NSPoint(x: 9, y: 7.6))
                dome.line(to: NSPoint(x: 9 + s * 3.4, y: 9.4))
                dome.line(to: NSPoint(x: 9 + s * 3.4, y: 5.8))
                dome.close()
            }
            dome.windingRule = .evenOdd
            dome.fill()
            NSBezierPath(roundedRect: NSRect(x: 0.5, y: 1.5, width: 17, height: 2), xRadius: 1, yRadius: 1).fill()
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
