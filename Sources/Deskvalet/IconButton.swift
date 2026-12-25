import ButlerKit
import SwiftUI

/// Knopf, der nur ein Symbol zeigt. Der Hilfetext erscheint unter dem Mauszeiger. `label` nennt für VoiceOver
/// auch das Ziel, damit gleiche Knöpfe in einer Liste unterscheidbar sind.
struct IconButton: View {
    let help: String
    let symbol: String
    let label: String
    let action: () -> Void

    static func edit(_ name: String, action: @escaping () -> Void) -> Self {
        .init(help: tr("Bearbeiten", "Edit"), symbol: "pencil", label: tr("„\(name)“ bearbeiten", "Edit “\(name)”"), action: action)
    }

    static func remove(_ name: String, symbol: String = "trash", action: @escaping () -> Void) -> Self {
        .init(help: tr("Entfernen", "Remove"), symbol: symbol, label: tr("„\(name)“ entfernen", "Remove “\(name)”"), action: action)
    }

    var body: some View {
        Button(action: action) {
            // Die Symbole selbst sind kleiner als die 20 Punkt, die Apple für Klickflächen mindestens vorsieht.
            Image(systemName: symbol)
                .frame(minWidth: 24, minHeight: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(label)
    }
}
