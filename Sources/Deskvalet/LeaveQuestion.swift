import AppKit
import ButlerKit
import SwiftUI

/// Inhalt des Fensters, das beim Verlassen des Heim-WLAN oder VPN erscheint.
@MainActor @Observable
final class LeaveDisplay {
    struct Item: Identifiable, Equatable {
        let id: UUID
        let title: String
    }
    var items: [Item]

    init(items: [Item]) { self.items = items }
}

struct LeaveQuestion: View {
    let display: LeaveDisplay
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Du bist nicht mehr im Heim-WLAN oder VPN. Netzlaufwerke trennen?",
                    "You are no longer on your home Wi-Fi or VPN. Disconnect network drives?")).font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(display.items) { Label($0.title, systemImage: "externaldrive.connected.to.line.below") }
            }
            Text(tr("Das Trennen läuft im Hintergrund und kann etwa eine Minute dauern. Sind noch Dateien geöffnet, bleibt das Netzlaufwerk verbunden.",
                    "Disconnecting runs in the background and can take about a minute. A drive with open files stays connected."))
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(tr("Trennen", "Disconnect")) { answer(true) }
                // Auf der Eingabetaste, damit niemand beim Tippen versehentlich trennt.
                Button(tr("Verbunden lassen", "Keep Connected")) { answer(false) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .onExitCommand { answer(false) }
    }
}

struct LeaveFailure: View {
    let title: String
    /// Der Server hat bis zuletzt nicht geantwortet; sonst ist das Share in Benutzung.
    let timedOut: Bool
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("„\(title)“ bleibt verbunden", "“\(title)” stays connected")).font(.headline)
            Text(timedOut
                ? tr("Der Server antwortet nicht. macOS trennt das Netzlaufwerk womöglich später noch.", "The server does not respond. macOS may still disconnect the drive later.")
                : tr("Es wird noch benutzt. Schließe geöffnete Dateien und wirf es dann im Finder aus.", "It is still in use. Close open files, then eject it in Finder."))
            HStack {
                Spacer()
                Button("OK", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .onExitCommand(perform: close)
    }
}
