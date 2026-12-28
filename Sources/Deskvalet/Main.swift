import ButlerKit
import AppKit
import HomeNetwork
import SMBMount
import SwiftUI
import Workplace

@main
enum Main {
    @MainActor static func main() async {
        // Diagnose im Terminal: Deskvalet --check
        if CommandLine.arguments.contains("--check") {
            exit(await Butler.checkOnce() ? 0 : 1)
        }
        // Per mDNS sichtbare SMB-Server: Deskvalet --servers
        if CommandLine.arguments.contains("--servers") {
            let browser = ServerBrowser()
            browser.start()
            try? await Task.sleep(for: .seconds(4))
            if browser.denied { print(tr("Kein Zugriff auf das lokale Netzwerk.", "No access to the local network.")) }
            for s in browser.servers { print("\(s.name)\(s.announcesSMB ? "" : tr(" (ohne SMB-Ankündigung)", " (SMB not announced)")): \((try? await s.address()) ?? tr("nicht auflösbar", "cannot be resolved"))") }
            exit(browser.servers.isEmpty ? 1 : 0)
        }
        // Freigaben der eingerichteten Server: Deskvalet --shares
        if CommandLine.arguments.contains("--shares") {
            exit(SMBModule().printServerShares() ? 0 : 1)
        }
        // Erkanntes WLAN, VPNs und was die Regeln gerade erlauben: Deskvalet --network
        if CommandLine.arguments.contains("--network") {
            await SMBModule().printNetwork()
            exit(0)
        }
        // Neueste Version auf GitHub: Deskvalet --update
        if CommandLine.arguments.contains("--update") {
            exit(await AppInfo.printUpdate() ? 0 : 1)
        }
        // Angeschlossene Docks, Displays und USB-Geräte: Deskvalet --devices
        if CommandLine.arguments.contains("--devices") {
            for f in DeviceScanner.scan() {
                print("\(f.isLikely ? "*" : " ") \(f.device.kind.rawValue)\t\(f.device.name)" + (f.device.isUnique ? "" : tr(" (nur Modell)", " (model only)")))
            }
            exit(0)
        }
        DeskvaletApp.main()
    }
}

struct DeskvaletApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            ButlerMenu(butler: delegate.butler, updates: .shared, openSettings: delegate.showSettings)
        } label: {
            Image(nsImage: MenuIcon.image(for: delegate.butler.overall))
                .accessibilityLabel("Deskvalet: \(delegate.butler.overall.text)")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let butler = Butler()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        ButlerEvents.start()
        butler.start()
        UpdateChecker.shared.start()
        if !butler.modules.contains(where: \.isConfigured) { showSettings() }
    }

    /// Erneutes Öffnen der laufenden App zeigt die Einstellungen.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    func showSettings() {
        let w = window ?? WindowPresenter.make(SettingsView(butler: butler) { [weak self] title in
            // Der erste Aufruf kommt womöglich, bevor `window` gesetzt ist.
            DispatchQueue.main.async { self?.window?.title = title }
        })
        window = w
        WindowPresenter.shared.present(w)
    }
}
