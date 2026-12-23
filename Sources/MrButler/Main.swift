import ButlerKit
import AppKit
import SMBMount
import SwiftUI

@main
enum Main {
    @MainActor static func main() async {
        // Diagnose im Terminal: MrButler --check
        if CommandLine.arguments.contains("--check") {
            exit(await Butler.checkOnce() ? 0 : 1)
        }
        // Per mDNS sichtbare SMB-Server: MrButler --servers
        if CommandLine.arguments.contains("--servers") {
            let browser = ServerBrowser()
            browser.start()
            try? await Task.sleep(for: .seconds(4))
            if browser.denied { print(tr("Kein Zugriff auf das lokale Netzwerk.", "No access to the local network.")) }
            for s in browser.servers { print("\(s.name)\(s.announcesSMB ? "" : tr(" (ohne SMB-Ankündigung)", " (SMB not announced)")): \((try? await s.address()) ?? tr("nicht auflösbar", "cannot be resolved"))") }
            exit(browser.servers.isEmpty ? 1 : 0)
        }
        // Freigaben der eingerichteten Server: MrButler --shares
        if CommandLine.arguments.contains("--shares") {
            exit(SMBModule().printServerShares() ? 0 : 1)
        }
        MrButlerApp.main()
    }
}

struct MrButlerApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            ButlerMenu(butler: delegate.butler, openSettings: delegate.showSettings)
        } label: {
            Image(nsImage: MenuIcon.image(for: delegate.butler.overall))
                .accessibilityLabel("Mr Butler: \(delegate.butler.overall.text)")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let butler = Butler()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        butler.start()
        if butler.runners.isEmpty { showSettings() }
    }

    /// Erneutes Öffnen der laufenden App zeigt die Einstellungen.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    func showSettings() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(butler: butler)))
            w.title = "Mr Butler"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.moveToActiveSpace]
            w.delegate = self
            w.center()
            window = w
        }
        // Reine Menüleisten-Apps holt macOS nicht zuverlässig nach vorn. Solange das Fenster
        // offen ist, läuft Mr Butler deshalb als normale App mit Dock-Symbol.
        NSApp.setActivationPolicy(.regular)
        // Erst wenn das Menü geschlossen ist, sonst bekommt die vorige App den Fokus zurück.
        DispatchQueue.main.async { [window] in
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
            window?.orderFrontRegardless()
        }
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}
