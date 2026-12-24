import AppKit
import ButlerKit
import SMBMount
import SwiftUI

struct SharesView: View {
    let module: SMBModule
    let butler: Butler
    @State private var editing: ShareRecord?
    @State private var removing: ShareRecord?

    var body: some View {
        Form {
            Section {
                if module.shares.isEmpty {
                    ContentUnavailableView(tr("Noch kein Share eingerichtet", "No share set up yet"), systemImage: module.symbol,
                                           description: Text(tr("Deskvalet verbindet eingerichtete Shares nach der Anmeldung und prüft, ob sie beschreibbar sind.", "Deskvalet connects your shares after login and checks that they are writable.")))
                        .frame(maxWidth: .infinity)
                }
                ForEach(module.shares) { share in row(share) }
            } footer: {
                HStack {
                    Spacer()
                    Button(tr("Share hinzufügen …", "Add Share …")) { editing = ShareRecord() }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editing) { ShareEditor(module: module, share: $0) }
        .confirmationDialog(tr("„\(removing?.title ?? "")“ entfernen?", "Remove “\(removing?.title ?? "")”?"), isPresented: .init(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { share in
            Button(tr("Entfernen", "Remove"), role: .destructive) { module.remove(share.id) }
        } message: { _ in
            Text(tr("Das gespeicherte Passwort wird gelöscht. Ein verbundenes Share bleibt bis zum Auswerfen verbunden.", "The saved password will be deleted. A connected share stays connected until you eject it."))
        }
    }

    private func row(_ share: ShareRecord) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(share.title)
                if share.enabled, let r = butler.runner(for: "smb.\(share.id.uuidString)") {
                    StatusLabel(runner: r)
                } else {
                    Text(tr("Ausgeschaltet", "Turned off")).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle(tr("Aktiv", "Active"), isOn: .init(get: { share.enabled }, set: { module.setEnabled($0, id: share.id) }))
                .labelsHidden()
            Button(tr("Bearbeiten", "Edit"), systemImage: "pencil") { editing = share }.labelStyle(.iconOnly)
            Button(tr("Entfernen", "Remove"), systemImage: "trash") { removing = share }.labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
    }
}

struct StatusLabel: View {
    let runner: JobRunner

    var body: some View {
        let s = runner.display
        Label(s.text, systemImage: s.symbol)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct ShareEditor: View {
    let module: SMBModule
    @State var share: ShareRecord
    @State private var password = ""
    @State private var error: String?
    /// Freigaben des Servers; nil, solange sie nicht abgefragt sind.
    @State private var found: [String]?
    @State private var selected: Set<String> = []
    @State private var loading: Task<Void, Never>?
    @State private var browser = ServerBrowser()
    @State private var resolving: FoundServer?
    @Environment(\.dismiss) private var dismiss

    private var isNew: Bool { !module.shares.contains { $0.id == share.id } }
    /// Gesetzt, wenn nur der Server ohne Freigabe eingetragen ist.
    private var server: ServerAddress? { ServerAddress(share.address) }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField(tr("Server oder Adresse", "Server or address"), text: $share.address, prompt: Text("smb://nas.local"))
                    TextField(tr("Benutzername", "User name"), text: $share.username)
                    SecureField(tr("Passwort", "Password"), text: $password, prompt: Text(isNew ? tr("Erforderlich", "Required") : tr("Unverändert", "Unchanged")))
                    if server == nil || selected.count == 1 {
                        TextField(tr("Anzeigename", "Display name"), text: $share.name, prompt: Text("Optional"))
                    }
                } footer: {
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).hint()
                    } else if server != nil, found == nil {
                        Text(tr("Ohne Freigabenamen zeigt Deskvalet die Freigaben des Servers zur Auswahl.", "Without a share name, Deskvalet lists the server’s shares for you to choose from.")).hint()
                    }
                }
                if showsServers { serverSection } else { NetworkSection(module: module, share: $share) }
                if let server, let found {
                    Section(tr("Freigaben auf \(server.host)", "Shares on \(server.host)")) {
                        if found.isEmpty {
                            Text(tr("Der Server zeigt diesem Benutzer keine Freigaben.", "The server shows no shares to this user.")).foregroundStyle(.secondary)
                        }
                        ForEach(found, id: \.self) { name in row(name, server) }
                    }
                }
            }
            .formStyle(.grouped)
            .disabled(loading != nil || resolving != nil)
            HStack {
                if loading != nil {
                    ProgressView().controlSize(.small)
                    Text(tr("Freigaben werden abgefragt …", "Loading shares …")).foregroundStyle(.secondary)
                }
                Spacer()
                Button(tr("Abbrechen", "Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if let server, found == nil {
                    Button(tr("Freigaben anzeigen", "Show Shares")) { load(server) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(loading != nil || resolving != nil)
                } else {
                    Button(tr("Sichern", "Save"), action: save)
                        .keyboardShortcut(.defaultAction)
                        .disabled(server != nil && selected.isEmpty)
                }
            }
            .padding([.horizontal, .bottom], 20)
            .padding(.top, 12)
        }
        .frame(width: 440, height: rows > 6 ? 520 : nil)
        .fixedSize(horizontal: false, vertical: rows <= 6)
        .onChange(of: [share.address, share.username, password]) {
            found = nil
            selected = []
            error = nil
        }
        .onAppear {
            browser.start()
            module.refreshNetwork()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            browser.restartIfEmpty()
        }
        .onDisappear {
            loading?.cancel()
            browser.stop()
        }
    }

    /// Solange noch keine Freigabe feststeht.
    private var showsServers: Bool {
        found == nil && (server != nil || ["", "smb:", "smb:/", "smb://"].contains(share.address))
    }

    private var rows: Int { showsServers ? browser.servers.count : found?.count ?? 0 }

    private var serverSection: some View {
        Section(tr("Server im Netzwerk", "Servers on the network")) {
            if browser.servers.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if browser.denied {
                        Text(tr("macOS erlaubt Deskvalet den Zugriff auf das lokale Netzwerk nicht.",
                                "macOS does not allow Deskvalet to access the local network."))
                    } else {
                        Text(tr("Bisher kein Server gefunden. Zeigt der Finder deinen Server an, prüfe, ob Deskvalet auf das lokale Netzwerk zugreifen darf. Du kannst die Adresse auch oben eintragen.",
                                "No server found so far. If Finder shows your server, check that Deskvalet may access the local network. You can also enter the address above."))
                    }
                    Button(tr("Einstellungen für lokales Netzwerk öffnen", "Open Local Network Settings")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!)
                    }
                }
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(browser.servers) { s in
                Button { choose(s) } label: {
                    HStack {
                        Label {
                            Text(s.name)
                            if !s.announcesSMB {
                                Text(tr("Meldet kein SMB, kann es aber trotzdem anbieten",
                                        "Does not announce SMB, but may still offer it"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "server.rack") }
                        Spacer()
                        if resolving == s { ProgressView().controlSize(.small) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(tr("Übernimmt die Adresse", "Uses this address"))
            }
        }
    }

    private func choose(_ s: FoundServer) {
        resolving = s
        error = nil
        Task {
            defer { resolving = nil }
            do { share.address = try await s.address() } catch { self.error = error.localizedDescription }
        }
    }

    private func row(_ name: String, _ server: ServerAddress) -> some View {
        let known = module.contains(address: server.address(of: name), except: share.id)
        return Toggle(isOn: .init(get: { known || selected.contains(name) }, set: { on in
            if on { selected.insert(name) } else { selected.remove(name) }
        })) {
            Text(name)
            if known { Text(tr("Bereits eingerichtet", "Already set up")) }
        }
        .toggleStyle(.checkbox)
        .disabled(known)
    }

    private func load(_ server: ServerAddress) {
        error = nil
        let user = share.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret: String
        do {
            if user.isEmpty { throw SMBError.missingUsername }
            secret = try module.password(for: share, typed: password)
        } catch {
            self.error = error.localizedDescription
            return
        }
        loading = Task {
            defer { loading = nil }
            do {
                let names = try await BlockingGate().run(timeout: 25) {
                    try ShareList.fetch(server: server, username: user, password: secret)
                }
                if !Task.isCancelled { found = names }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func save() {
        do {
            let first = module.shares.isEmpty
            if let server {
                // Die erste Auswahl ersetzt den bearbeiteten Eintrag, weitere kommen dazu.
                let secret = try module.password(for: share, typed: password)
                for (i, name) in selected.sorted().enumerated() {
                    var record = share
                    if i > 0 { record.id = UUID() }
                    if selected.count > 1 { record.name = "" }
                    record.address = server.address(of: name)
                    try module.save(record, password: secret)
                }
            } else {
                try module.save(share, password: password)
            }
            ButlerEvents.requestPermission()
            if first { LoginItem.enableIfInstalled() }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
