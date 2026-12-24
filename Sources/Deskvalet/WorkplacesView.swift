import AppKit
import ButlerKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import Workplace

struct WorkplacesView: View {
    let module: WorkplaceModule
    @State private var editing: Workplace?
    @State private var removing: Workplace?
    @State private var login = LoginItem.status

    var body: some View {
        Form {
            if login != .enabled, !module.workplaces.isEmpty {
                Section {
                    Label(tr("Deskvalet startet nicht bei der Anmeldung und kann deshalb danach keine Apps starten. Schalte unter „Allgemein“ den Start bei der Anmeldung ein.",
                             "Deskvalet does not start at login, so it cannot open apps after login. Turn on “Start at login” under General."),
                          systemImage: "exclamationmark.triangle")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section {
                if module.workplaces.isEmpty {
                    ContentUnavailableView(tr("Noch kein Arbeitsplatz eingerichtet", "No workplace set up yet"), systemImage: module.symbol,
                                           description: Text(tr("Deskvalet startet ausgewählte Apps nach der Anmeldung nur, wenn dein Dock oder Display angeschlossen ist.", "Deskvalet opens selected apps after login only when your dock or display is connected.")))
                        .frame(maxWidth: .infinity)
                }
                ForEach(module.workplaces) { w in row(w) }
            } footer: {
                HStack {
                    Spacer()
                    Button(tr("Arbeitsplatz hinzufügen …", "Add Workplace …")) { editing = Workplace() }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { login = LoginItem.status }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login = LoginItem.status }
        .sheet(item: $editing) { WorkplaceEditor(module: module, workplace: $0) }
        .confirmationDialog(tr("„\(removing?.name ?? "")“ entfernen?", "Remove “\(removing?.name ?? "")”?"), isPresented: .init(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { w in
            Button(tr("Entfernen", "Remove"), role: .destructive) { module.remove(w.id) }
        } message: { _ in
            Text(tr("Deskvalet startet die zugeordneten Apps dann nicht mehr. Laufende Apps bleiben offen.", "Deskvalet will no longer open its apps. Running apps stay open."))
        }
    }

    private func row(_ w: Workplace) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(w.name)
                Text(module.statusText(of: w)).font(.callout).foregroundStyle(.secondary)
                Text(w.apps.map(\.name).joined(separator: ", ")).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                ForEach(module.problems(of: w), id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.callout) }
            }
            Spacer()
            Toggle(tr("Aktiv", "Active"), isOn: .init(get: { w.enabled }, set: { module.setEnabled($0, id: w.id) })).labelsHidden()
            Button(tr("Bearbeiten", "Edit"), systemImage: "pencil") { editing = w }.labelStyle(.iconOnly)
            Button(tr("Entfernen", "Remove"), systemImage: "trash") { removing = w }.labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
    }
}

struct WorkplaceEditor: View {
    let module: WorkplaceModule
    @State var workplace: Workplace
    @State private var showsAllUSB = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $workplace.name, prompt: Text(tr("Büro", "Office")))
                }
                Section {
                    if devices.isEmpty {
                        Text(tr("Schließe dein Dock oder Display an, dann erscheint es hier.", "Connect your dock or display and it will appear here."))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(devices) { d in deviceRow(d) }
                    Toggle(tr("Alle USB-Geräte anzeigen", "Show all USB devices"), isOn: $showsAllUSB)
                } header: {
                    Text(tr("Erkennen an", "Recognize by"))
                } footer: {
                    Text(tr("Es genügt, wenn eines der ausgewählten Geräte verbunden ist.", "One of the selected devices being connected is enough.")).hint()
                }
                Section {
                    Toggle(tr("Apps auch starten, wenn das Gerät später angeschlossen wird", "Also open the apps when the device is connected later"),
                           isOn: $workplace.launchesOnConnect)
                    Picker(tr("Beim Trennen", "When disconnected"), selection: $workplace.onDisconnect) {
                        Text(tr("Fragen", "Ask")).tag(DisconnectAction.ask)
                        Text(tr("Apps nach Countdown beenden", "Quit apps after a countdown")).tag(DisconnectAction.countdown)
                        Text(tr("Apps weiterlaufen lassen", "Keep apps running")).tag(DisconnectAction.keep)
                    }
                    if workplace.onDisconnect == .countdown {
                        Picker(tr("Dauer des Countdowns", "Countdown length"), selection: $workplace.countdownSeconds) {
                            ForEach(Countdown.choices, id: \.self) { Text(tr("\($0) Sekunden", "\($0) seconds")).tag($0) }
                        }
                    }
                }
                Section {
                    ForEach(workplace.apps) { app in appRow(app) }
                    addMenu
                } header: {
                    Text(tr("Apps starten", "Open these apps"))
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr("Entferne diese Apps aus den Anmeldeobjekten von macOS und schalte in den Apps selbst „Beim Anmelden starten“ aus. Sonst starten sie weiterhin immer.",
                                "Remove these apps from the macOS login items and turn off “Open at login” in the apps themselves. Otherwise they will still always open."))
                            .hint()
                        Button(tr("Anmeldeobjekte öffnen", "Open Login Items")) { SMAppService.openSystemSettingsLoginItems() }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button(tr("Abbrechen", "Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Sichern", "Save")) {
                    workplace.name = workplace.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if workplace.name.isEmpty { workplace.name = workplace.devices[0].name }
                    module.save(workplace)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(workplace.devices.isEmpty || workplace.apps.isEmpty)
            }
            .padding([.horizontal, .bottom], 20)
            .padding(.top, 12)
        }
        .frame(width: 480, height: 620)
        .onAppear { module.monitor.rescan() }
    }

    /// Angeschlossene Geräte und dazu ausgewählte, die gerade fehlen.
    private var devices: [Device] {
        let found = module.monitor.found
        let shown = found.filter { showsAllUSB || $0.isLikely || workplace.devices.contains($0.device) }.map(\.device)
        return shown + workplace.devices.filter { d in !found.contains { $0.id == d.id } }
    }

    private func deviceRow(_ d: Device) -> some View {
        Toggle(isOn: .init(get: { workplace.devices.contains { $0.id == d.id } }, set: { on in
            workplace.devices.removeAll { $0.id == d.id }
            if on { workplace.devices.append(d) }
        })) {
            Label {
                Text(d.name)
                Text(detail(d)).font(.caption).foregroundStyle(.secondary)
            } icon: { Image(systemName: symbol(d.kind)) }
        }
        .toggleStyle(.checkbox)
    }

    private func detail(_ d: Device) -> String {
        let kind = switch d.kind {
        case .thunderbolt: "Thunderbolt"
        case .display: "Display"
        case .usb: "USB"
        }
        var parts = [kind]
        if !module.monitor.present.contains(d.id) { parts.append(tr("nicht verbunden", "not connected")) }
        if !d.isUnique { parts.append(tr("nur als Modell erkennbar, ein baugleiches zählt auch", "recognized by model only, an identical one also counts")) }
        return parts.joined(separator: " · ")
    }

    private func symbol(_ kind: Device.Kind) -> String {
        switch kind {
        case .thunderbolt: "bolt.horizontal"
        case .display: "display"
        case .usb: "cable.connector"
        }
    }

    private func appRow(_ app: WorkplaceApp) -> some View {
        HStack {
            AppLabel(app: app)
            Spacer()
            Button(tr("Entfernen", "Remove"), systemImage: "minus.circle") { workplace.apps.removeAll { $0.id == app.id } }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
    }

    private var addMenu: some View {
        Menu(tr("App hinzufügen", "Add App")) {
            Section(tr("Laufende Apps", "Running apps")) {
                ForEach(running) { app in Button(app.name) { add(app) } }
            }
            Divider()
            Button(tr("Andere App …", "Other App …"), action: choose)
        }
        .fixedSize()
    }

    private var running: [WorkplaceApp] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy != .prohibited }
            .compactMap(\.bundleURL)
            // Nur eigenständige Apps, keine Helfer innerhalb anderer Apps und keine Systemdienste.
            .filter { $0.path.hasPrefix("/Applications/") || $0.path.hasPrefix("/System/Applications/") || $0.path.hasPrefix(NSHomeDirectory() + "/Applications/") }
            .filter { !$0.deletingLastPathComponent().path.contains(".app/") }
            .compactMap(Self.app)
            .filter { app in !workplace.apps.contains { $0.id == app.id } }
            .reduce(into: [WorkplaceApp]()) { list, app in if !list.contains(where: { $0.id == app.id }) { list.append(app) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func app(_ url: URL) -> WorkplaceApp? {
        guard let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return nil }
        return WorkplaceApp(bundleID: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), path: url.path)
    }

    private func add(_ app: WorkplaceApp) {
        if !workplace.apps.contains(where: { $0.id == app.id }) { workplace.apps.append(app) }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(filePath: "/Applications")
        panel.prompt = tr("Auswählen", "Choose")
        if panel.runModal() == .OK { panel.urls.compactMap(Self.app).forEach(add) }
    }
}

struct AppLabel: View {
    let app: WorkplaceApp

    var body: some View {
        Label {
            Text(app.name)
        } icon: {
            Image(nsImage: NSWorkspace.shared.icon(forFile: WorkplaceModule.location(of: app)?.path ?? app.path))
                .resizable()
                .frame(width: 20, height: 20)
        }
    }
}

/// Erscheint, wenn alle Geräte eines Arbeitsplatzes getrennt sind.
struct QuitQuestion: View {
    let place: String
    let apps: [WorkplaceApp]
    /// Gesetzt, wenn die Apps ohne Eingriff beendet werden.
    var countdown: CountdownDisplay?
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(countdown == nil ? tr("„\(place)“ ist getrennt. Apps beenden?", "“\(place)” is disconnected. Quit its apps?")
                : tr("„\(place)“ ist getrennt. Apps werden beendet.", "“\(place)” is disconnected. Its apps will quit."))
                .font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(apps.prefix(8)) { AppLabel(app: $0) }
                if apps.count > 8 { Text(tr("und \(apps.count - 8) weitere", "and \(apps.count - 8) more")).foregroundStyle(.secondary) }
            }
            if let countdown {
                ProgressView(value: Double(countdown.seconds), total: Double(countdown.total)) {
                    Text(countdown.seconds == 1 ? tr("Noch 1 Sekunde", "1 second left")
                        : tr("Noch \(countdown.seconds) Sekunden", "\(countdown.seconds) seconds left")).monospacedDigit()
                }
            }
            Text(tr("Hat eine App ungesicherte Änderungen, fragt sie vor dem Beenden selbst nach.", "Apps with unsaved changes will ask you before they quit."))
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(countdown == nil ? tr("Apps beenden", "Quit Apps") : tr("Jetzt beenden", "Quit Now")) { answer(true) }
                // Auf der Eingabetaste, damit niemand beim Tippen versehentlich Apps beendet.
                Button(tr("Weiterlaufen lassen", "Keep Running")) { answer(false) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        .onExitCommand { answer(false) }
    }
}
