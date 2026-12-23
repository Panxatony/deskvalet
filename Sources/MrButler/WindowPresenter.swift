import AppKit
import SwiftUI

/// Zeigt Fenster zuverlässig im Vordergrund. Reine Menüleisten-Apps holt macOS nicht immer nach
/// vorn. Solange ein Fenster offen ist, läuft Mr Butler deshalb als normale App mit Dock-Symbol.
@MainActor
final class WindowPresenter: NSObject, NSWindowDelegate {
    static let shared = WindowPresenter()
    private var open: [ObjectIdentifier: () -> Void] = [:]

    static func make(_ content: some View) -> NSWindow {
        let w = NSWindow(contentViewController: NSHostingController(rootView: content))
        w.title = "Mr Butler"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.moveToActiveSpace]
        w.center()
        return w
    }

    func present(_ window: NSWindow, onClose: @escaping () -> Void = {}) {
        window.delegate = self
        open[ObjectIdentifier(window)] = onClose
        NSApp.setActivationPolicy(.regular)
        // Erst wenn das Menü geschlossen ist, sonst bekommt die vorige App den Fokus zurück.
        DispatchQueue.main.async { [self] in
            guard open[ObjectIdentifier(window)] != nil else { return }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        let onClose = open.removeValue(forKey: ObjectIdentifier(window))
        if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
        onClose?()
    }
}
