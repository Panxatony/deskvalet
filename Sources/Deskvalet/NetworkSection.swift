import ButlerKit
import HomeNetwork
import SMBMount
import SwiftUI

/// Regel eines Shares und die gemeinsam genutzten Netze. Netze gelten sofort, die Regel erst mit „Sichern“.
struct NetworkSection: View {
    let module: SMBModule
    @Binding var share: ShareRecord

    var body: some View {
        Section {
            Picker(tr("Verbinden", "Connect"), selection: $share.rule) {
                Text(tr("In jedem Netz", "On any network")).tag(ConnectRule.anywhere)
                Text(tr("Nur im Heim-WLAN", "Only on home Wi-Fi")).tag(ConnectRule.home)
                Text(tr("Im Heim-WLAN oder per VPN", "On home Wi-Fi or VPN")).tag(ConnectRule.homeOrVPN)
            }
        }
        if share.rule != .anywhere {
            Section {
                ForEach(module.places.homes) { home in
                    HStack {
                        TextField(tr("Name", "Name"), text: .init(get: { home.name }, set: { module.renameHome(home.id, $0) })).labelsHidden()
                        if home.signature == module.network.wifi {
                            Text(tr("verbunden", "connected")).font(.callout).foregroundStyle(.secondary)
                        }
                        Button(tr("Entfernen", "Remove"), systemImage: "trash") { module.removeHome(home.id) }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
                if module.network.wifi == nil {
                    Text(tr("Verbinde den Mac mit deinem WLAN, um es hier zu merken.", "Connect your Mac to your Wi-Fi to remember it here."))
                        .foregroundStyle(.secondary)
                } else if !module.isHome {
                    Button(tr("Dieses WLAN als Heim-WLAN merken", "Remember This Wi-Fi as Home")) { module.rememberWiFi() }
                }
            } header: {
                Text(tr("Heim-WLAN", "Home Wi-Fi"))
            } footer: {
                Text(tr("Gilt für alle Shares. Eine reine Kabelverbindung zählt nicht als Heim-WLAN.",
                        "Applies to all shares. A cable connection alone does not count as home Wi-Fi."))
                    .hint()
            }
        }
        if share.rule == .homeOrVPN {
            Section {
                ForEach(module.selectableVPNs) { vpn in
                    Toggle(isOn: .init(get: { module.places.vpns.contains { $0.id == vpn.id } }, set: { module.setVPN(vpn, $0) })) {
                        Text(vpn.name)
                    }
                    .toggleStyle(.checkbox)
                }
                if module.selectableVPNs.isEmpty {
                    Text(tr("Auf diesem Mac ist kein VPN eingerichtet.", "No VPN is set up on this Mac.")).foregroundStyle(.secondary)
                }
            } header: {
                Text("VPN")
            } footer: {
                if isBonjourName {
                    Label(tr("Namen mit „.local“ funktionieren über VPN meist nicht. Trage besser die IP-Adresse des Servers ein.",
                             "Names ending in “.local” usually do not work over VPN. Use the server’s IP address instead."),
                          systemImage: "exclamationmark.triangle")
                        .hint()
                }
            }
        }
    }

    private var isBonjourName: Bool {
        guard case .success(let c) = share.config else { return ServerAddress(share.address)?.host.lowercased().hasSuffix(".local") ?? false }
        return c.host.lowercased().hasSuffix(".local")
    }
}
