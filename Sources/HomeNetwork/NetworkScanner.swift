import Foundation
import SystemConfiguration

public enum NetworkScanner {
    /// Gleichzeitige Abfragen meldet macOS teils als „getrennt“, obwohl das VPN verbunden ist.
    private static let lock = NSLock()

    public static func scan() -> NetworkState { lock.withLock { read() } }

    private static func read() -> NetworkState {
        guard let store = SCDynamicStoreCreate(nil, "Deskvalet" as CFString, nil, nil) else { return NetworkState() }
        let wifi = wifiInterfaces()
        var state = NetworkState()
        for key in SCDynamicStoreCopyKeyList(store, "State:/Network/Service/[^/]+/IPv4" as CFString) as? [String] ?? [] {
            guard let v = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
                  let interface = v["InterfaceName"] as? String, wifi.contains(interface) else { continue }
            state.wifi = signature(v)
        }
        state.vpns = vpnServices(store)
        return state
    }

    /// Nur mit Hardware-Adresse: Die IP-Adresse des Routers allein ist in vielen Netzen gleich.
    static func signature(_ v: [String: Any]) -> String? {
        guard let s = v["NetworkSignature"] as? String, s.contains("IPv4.RouterHardwareAddress=") else { return nil }
        return s
    }

    /// Der Status kann auch Schlüssel des VPN enthalten. Nur die Adressen lesen und ihn nie ausgeben.
    static func tunnelAddresses(_ status: [String: Any]) -> Set<String> {
        ["IPv4", "IPv6"].reduce(into: []) { result, family in
            result.formUnion((status[family] as? [String: Any])?["Addresses"] as? [String] ?? [])
        }
    }

    private static func wifiInterfaces() -> Set<String> {
        let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        return Set(all.filter { SCNetworkInterfaceGetInterfaceType($0) == kSCNetworkInterfaceTypeIEEE80211 }
            .compactMap { SCNetworkInterfaceGetBSDName($0) as String? })
    }

    private static func vpnServices(_ store: SCDynamicStore) -> [VPNService] {
        guard let prefs = SCPreferencesCreate(nil, "Deskvalet" as CFString, nil), let set = SCNetworkSetCopyCurrent(prefs) else { return [] }
        return (SCNetworkSetCopyServices(set) as? [SCNetworkService] ?? []).compactMap { service in
            guard let interface = SCNetworkServiceGetInterface(service), let id = SCNetworkServiceGetServiceID(service) as String?,
                  let type = SCNetworkInterfaceGetInterfaceType(interface) as String?,
                  ["VPN", kSCNetworkInterfaceTypeIPSec as String, kSCNetworkInterfaceTypePPP as String].contains(type),
                  let connection = SCNetworkConnectionCreateWithServiceID(nil, id as CFString, nil, nil) else { return nil }
            // Bei VPN-Apps steht darunter deren Kennung. Sie bleibt, wenn die App den Dienst neu anlegt.
            let app = type == "VPN" ? SCNetworkInterfaceGetInterface(interface).flatMap { SCNetworkInterfaceGetInterfaceType($0) as String? } : nil
            // VPN-Apps führen ihren Tunnel im Dynamic Store unter einer anderen Dienst-ID, deshalb zählt der Verbindungsstatus.
            // Reihenfolge wichtig: Fragt ein Prozess den erweiterten Status zuerst ab, meldet macOS danach „getrennt“.
            let isConnected = SCNetworkConnectionGetStatus(connection) == .connected
            var addresses = isConnected ? tunnelAddresses(SCNetworkConnectionCopyExtendedStatus(connection) as? [String: Any] ?? [:]) : []
            for family in ["IPv4", "IPv6"] {
                let v = SCDynamicStoreCopyValue(store, "State:/Network/Service/\(id)/\(family)" as CFString) as? [String: Any]
                addresses.formUnion(v?["Addresses"] as? [String] ?? [])
            }
            return VPNService(id: app ?? id, name: SCNetworkServiceGetName(service) as String? ?? id,
                              isConnected: isConnected, addresses: addresses)
        }
    }
}

/// Meldet Änderungen an Netzen und VPN.
@MainActor
public final class NetworkWatcher {
    public var onChange: () -> Void = {}
    private var store: SCDynamicStore?
    private var later: Task<Void, Never>?

    public init() {}

    public func start() {
        var context = SCDynamicStoreContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        guard store == nil, let s = SCDynamicStoreCreate(nil, "Deskvalet" as CFString, { _, _, info in
            guard let info else { return }
            let watcher = Unmanaged<NetworkWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.changed() }
        }, &context) else { return }
        SCDynamicStoreSetNotificationKeys(s, ["State:/Network/Global/IPv4"] as CFArray, ["State:/Network/Service/[^/]+/IPv4"] as CFArray)
        SCDynamicStoreSetDispatchQueue(s, .main)
        store = s
    }

    /// Ein VPN meldet „verbunden“ erst einige Sekunden nach der Netzänderung, ohne weitere Nachricht.
    private func changed() {
        later?.cancel()
        later = Task { [weak self] in
            for wait in [0.5, 2, 4, 6] {
                try? await Task.sleep(for: .seconds(wait))
                if Task.isCancelled { return }
                self?.onChange()
            }
        }
    }
}
