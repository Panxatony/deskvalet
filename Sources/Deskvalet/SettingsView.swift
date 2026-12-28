import ButlerKit
import ServiceManagement
import SwiftUI
import UserNotifications

@MainActor
enum LoginItem {
    static var isInstalled: Bool { Bundle.main.bundlePath.hasPrefix("/Applications/") }
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }

    static func enableIfInstalled() {
        if isInstalled, status == .notRegistered || status == .notFound { try? set(true) }
    }
}

extension View {
    /// Hinweis unter einem Abschnitt. Ausdrücklich festgelegt, weil macOS ihn sonst je nach Version
    /// rechtsbündig und in voller Größe zeigt.
    func hint() -> some View {
        font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsView: View {
    let butler: Butler
    /// Meldet den Namen des sichtbaren Bereichs für den Fenstertitel.
    let onTitle: (String) -> Void
    @AppStorage("settings.pane") private var stored = ""

    private static let general = "general"
    private var generalTitle: String { tr("Allgemein", "General") }

    /// Ein unbekannter gespeicherter Bereich führt zum ersten.
    private var pane: String {
        let known = butler.modules.map(\.id) + [Self.general]
        return known.contains(stored) ? stored : known[0]
    }

    private var title: String { butler.modules.first { $0.id == pane }?.title ?? generalTitle }

    var body: some View {
        TabView(selection: .init(get: { pane }, set: { stored = $0 })) {
            ForEach(butler.modules, id: \.id) { m in
                Tab(m.title, systemImage: m.symbol, value: m.id) { m.settingsView(butler: butler) }
            }
            Tab(generalTitle, systemImage: "gearshape", value: Self.general) { GeneralView() }
        }
        .frame(width: 560, height: 460)
        .onChange(of: title, initial: true) { onTitle(title) }
    }
}

extension UpdateChecker {
    static let shared = UpdateChecker(current: AppInfo.number)
}

/// Angaben aus der Info.plist.
enum AppInfo {
    /// Zum Beispiel „Version 1.0 (1)“.
    static var version: String { "Version \(value("CFBundleShortVersionString")) (\(value("CFBundleVersion")))" }
    static var copyright: String { value("NSHumanReadableCopyright") }

    static var number: AppVersion? { AppVersion(value("CFBundleShortVersionString")) }

    /// Diagnose im Terminal. Merkt sich nichts.
    static func printUpdate() async -> Bool {
        do {
            let latest = try await ReleaseFeed.latest()
            let newer = number.map { latest > $0 } ?? false
            print("\(version), GitHub: \(latest) → " + (newer ? tr("Update verfügbar", "update available") : tr("aktuell", "up to date")))
            return true
        } catch {
            print(tr("Suche fehlgeschlagen: \(error.localizedDescription)", "Check failed: \(error.localizedDescription)"))
            return false
        }
    }

    private static func value(_ key: String) -> String { Bundle.main.infoDictionary?[key] as? String ?? "?" }
}

struct GeneralView: View {
    @State private var status = LoginItem.status
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 56, height: 56)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Deskvalet").font(.headline).foregroundStyle(.primary)
                        Text(AppInfo.version)
                        Text(AppInfo.copyright)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                }
            }
            Section {
                Toggle(tr("Bei der Anmeldung starten", "Start at login"), isOn: .init(
                    get: { status == .enabled || status == .requiresApproval },
                    // Nicht `set: change`: Daran stürzt der Compiler von Swift 6.3 ab.
                    set: { change($0) }))
                    .disabled(!LoginItem.isInstalled && status != .enabled)
            } footer: {
                if !LoginItem.isInstalled {
                    Text(tr("Bewege Deskvalet zuerst in den Ordner „Programme“.", "Move Deskvalet to the Applications folder first.")).hint()
                } else if status == .requiresApproval {
                    HStack {
                        Text(tr("macOS wartet auf deine Freigabe.", "macOS is waiting for your approval.")).hint()
                        Button(tr("Anmeldeobjekte öffnen …", "Open Login Items…")) { SMAppService.openSystemSettingsLoginItems() }
                    }
                } else if let error {
                    Text(error).foregroundStyle(.red).hint()
                }
            }
            NoticeSection()
            UpdateSection(updates: .shared)
            Section {
                @Bindable var localization = Localization.shared
                Picker(tr("Sprache", "Language"), selection: $localization.choice) {
                    let system = Localization.system == .german ? "Deutsch" : "English"
                    Text(tr("Systemsprache (\(system))", "System language (\(system))")).tag(LanguageChoice.system)
                    Divider()
                    Text(verbatim: "Deutsch").tag(LanguageChoice.german)
                    Text(verbatim: "English").tag(LanguageChoice.english)
                }
            } footer: {
                Text(tr("Dialoge von macOS folgen erst nach einem Neustart von Deskvalet.",
                        "macOS dialogs follow after you restart Deskvalet."))
                    .hint()
            }
            Section {
                LabeledContent(tr("Protokoll", "Log")) {
                    Button(tr("Im Finder zeigen", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([ButlerLog.url]) }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { status = LoginItem.status }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = LoginItem.status
        }
    }

    private func change(_ on: Bool) {
        error = nil
        do { try LoginItem.set(on) } catch { self.error = error.localizedDescription }
        status = LoginItem.status
    }
}

struct NoticeSection: View {
    @AppStorage(ButlerEvents.connectionsKey) private var connections = true
    @State private var status: UNAuthorizationStatus?
    @State private var hidden = false

    var body: some View {
        Section {
            Toggle(tr("Verbinden und Trennen von Netzlaufwerken melden", "Notify when network drives connect or disconnect"), isOn: $connections)
        } footer: {
            if status == .notDetermined {
                HStack {
                    Text(tr("Deskvalet darf noch keine Mitteilungen senden.", "Deskvalet is not allowed to send notifications yet.")).hint()
                    Button(tr("Mitteilungen erlauben …", "Allow Notifications…")) {
                        Task {
                            await ButlerEvents.requestPermission()
                            await refresh()
                        }
                    }
                }
            } else if hidden {
                HStack {
                    Text(tr("macOS zeigt Mitteilungen von Deskvalet nicht an, auch nicht bei Störungen.",
                            "macOS does not show notifications from Deskvalet, not even about problems.")).hint()
                    Button(tr("Mitteilungen öffnen …", "Open Notifications…")) { NSWorkspace.shared.open(Self.settings) }
                }
            } else {
                Text(tr("Störungen meldet Deskvalet immer.", "Deskvalet always notifies you about problems.")).hint()
            }
        }
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
    }

    private static var settings: URL {
        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")")!
    }

    private func refresh() async {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        status = s.authorizationStatus
        hidden = s.authorizationStatus == .denied || s.alertStyle == .none
    }
}

struct UpdateSection: View {
    @Bindable var updates: UpdateChecker

    var body: some View {
        Section {
            Toggle(tr("Täglich nach Updates suchen", "Check for updates daily"), isOn: $updates.automatic)
            LabeledContent(text) {
                if updates.available != nil {
                    Button(tr("Release-Seite öffnen …", "Open Release Page…")) { NSWorkspace.shared.open(ReleaseFeed.page) }
                } else {
                    Button(tr("Jetzt suchen", "Check Now")) { Task { await updates.check() } }
                        .disabled(updates.status == .checking)
                }
            }
        } footer: {
            Text(tr("Deskvalet fragt dafür bei GitHub nach. Installiert wird nichts von selbst.",
                    "Deskvalet asks GitHub for this. Nothing is installed automatically."))
                .hint()
        }
    }

    private var text: String {
        if let version = updates.available { return tr("Version \(version) ist verfügbar", "Version \(version) is available") }
        return switch updates.status {
        case .idle: tr("Updates", "Updates")
        case .checking: tr("Suche läuft …", "Checking…")
        case .upToDate: tr("Deskvalet ist aktuell", "Deskvalet is up to date")
        case .failed: tr("Suche fehlgeschlagen", "Check failed")
        }
    }
}
