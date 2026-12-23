import ButlerKit
import ServiceManagement
import SwiftUI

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

struct SettingsView: View {
    let butler: Butler

    var body: some View {
        TabView {
            ForEach(butler.modules, id: \.id) { m in
                Tab(m.title, systemImage: m.symbol) { m.settingsView(butler: butler) }
            }
            Tab(tr("Allgemein", "General"), systemImage: "gearshape") { GeneralView() }
        }
        .frame(width: 560, height: 460)
    }
}

/// Angaben aus der Info.plist.
enum AppInfo {
    /// Zum Beispiel „Version 1.0 (1)“.
    static var version: String { "Version \(value("CFBundleShortVersionString")) (\(value("CFBundleVersion")))" }
    static var copyright: String { value("NSHumanReadableCopyright") }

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
                    Text(tr("Bewege Deskvalet zuerst in den Ordner „Programme“.", "Move Deskvalet to the Applications folder first."))
                } else if status == .requiresApproval {
                    HStack {
                        Text(tr("macOS wartet auf deine Freigabe.", "macOS is waiting for your approval."))
                        Button(tr("Anmeldeobjekte öffnen", "Open Login Items")) { SMAppService.openSystemSettingsLoginItems() }
                    }
                } else if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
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
