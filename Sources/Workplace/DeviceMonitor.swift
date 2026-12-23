import CoreGraphics
import AppKit
import IOKit
import Observation

/// Liest angeschlossene Docks, Displays und USB-Geräte.
public enum DeviceScanner {
    public struct Found: Identifiable, Hashable, Sendable {
        public let device: Device
        /// Vermutlich ein Dock oder Display, sonst irgendein USB-Gerät.
        public let isLikely: Bool
        public var id: String { device.id }
    }

    @MainActor public static func scan() -> [Found] {
        var seen: Set<String> = []
        let all = services("IOThunderboltSwitch").compactMap(thunderbolt) + displays() + services("IOUSBHostDevice").compactMap(usb)
        return all.sorted { $0.isLikely && !$1.isLikely }.filter { seen.insert($0.id).inserted }
    }

    static func thunderbolt(_ p: [String: Any]) -> Found? {
        // Tiefe 0 sind die Anschlüsse des Macs selbst.
        guard let depth = p["Depth"] as? Int, depth > 0, let uid = (p["UID"] as? NSNumber)?.uint64Value, uid != 0 else { return nil }
        let name = title(p["Device Vendor Name"], p["Device Model Name"]) ?? "Thunderbolt"
        return Found(device: Device(kind: .thunderbolt, key: String(uid, radix: 16), name: name, isUnique: true), isLikely: true)
    }

    static func usb(_ p: [String: Any]) -> Found? {
        guard let vendor = p["idVendor"] as? Int, let product = p["idProduct"] as? Int else { return nil }
        let serial = (p["USB Serial Number"] ?? p["kUSBSerialNumberString"]) as? String ?? ""
        let unique = isRealSerial(serial)
        let model = String(format: "%04x-%04x", vendor, product)
        let name = title(p["USB Vendor Name"] ?? p["kUSBVendorString"], p["USB Product Name"] ?? p["kUSBProductString"]) ?? "USB \(model)"
        // Ein USB-Dock ist ein Hub direkt am Mac: genau eine Ebene in der Ortsangabe.
        // Hubs von Intel stecken in Thunderbolt-Docks, die schon als solche erscheinen.
        let location = (p["locationID"] as? Int ?? 0) & 0xffffff
        let isTop = location != 0 && location & 0x0fffff == 0
        return Found(device: Device(kind: .usb, key: unique ? "\(model)-\(serial)" : model, name: name, isUnique: unique),
                     isLikely: isTop && p["bDeviceClass"] as? Int == 9 && vendor != 0x8087)
    }

    /// Viele Hersteller tragen Platzhalter wie „000000001“ ein.
    static func isRealSerial(_ s: String) -> Bool {
        let rest = s.filter { $0.isLetter || $0.isNumber }.drop { $0 == "0" }
        return rest.count >= 4 && Set(rest).count > 2 && !"0123456789".contains(rest) && !"123456789ABCDEF".contains(rest.uppercased())
    }

    @MainActor private static func displays() -> [Found] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }.compactMap { id in
            let vendor = CGDisplayVendorNumber(id), model = CGDisplayModelNumber(id), serial = CGDisplaySerialNumber(id)
            // Virtuelle Displays (Bildschirmfreigabe) melden keinen Hersteller.
            guard vendor != 0, vendor != UInt32.max else { return nil }
            let name = NSScreen.screens.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
            }?.localizedName ?? "Display \(vendor)-\(model)"
            let unique = isRealSerial(String(serial))
            return Found(device: Device(kind: .display, key: "\(vendor)-\(model)" + (unique ? "-\(serial)" : ""), name: name,
                                        isUnique: unique), isLikely: true)
        }
    }

    private static func title(_ vendor: Any?, _ product: Any?) -> String? {
        let clean = { (v: Any?) in (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let v = clean(vendor).replacingOccurrences(of: #",? (Inc|Corporation|Corp|Ltd)\.?$"#, with: "", options: .regularExpression)
        let p = clean(product)
        if p.isEmpty { return v.isEmpty ? nil : v }
        return v.isEmpty || p.localizedCaseInsensitiveContains(v) ? p : "\(v) \(p)"
    }

    private static func services(_ name: String) -> [[String: Any]] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [[String: Any]] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var p: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &p, kCFAllocatorDefault, 0) == KERN_SUCCESS else { continue }
            if let d = p?.takeRetainedValue() as? [String: Any] { result.append(d) }
        }
        return result
    }
}

/// Hält die Liste der angeschlossenen Geräte aktuell. Lebt so lange wie die App.
@MainActor @Observable
public final class DeviceMonitor {
    public private(set) var found: [DeviceScanner.Found] = []
    public var present: Set<String> { Set(found.map(\.id)) }

    @ObservationIgnored public var onChange: () -> Void = {}
    @ObservationIgnored private var port: IONotificationPortRef?
    @ObservationIgnored private var pending: Task<Void, Never>?

    public init() {}

    public func start() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let me = Unmanaged.passUnretained(self).toOpaque()
        let changed: IOServiceMatchingCallback = { context, iterator in
            DeviceMonitor.drain(iterator)
            guard let context else { return }
            let monitor = Unmanaged<DeviceMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.rescanSoon() }
        }
        for name in ["IOThunderboltSwitch", "IOUSBHostDevice"] {
            for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {
                var iterator: io_iterator_t = 0
                if IOServiceAddMatchingNotification(port, event, IOServiceMatching(name), changed, me, &iterator) == KERN_SUCCESS {
                    Self.drain(iterator) // Erst danach meldet IOKit weitere Änderungen.
                }
            }
        }
        CGDisplayRegisterReconfigurationCallback({ _, _, context in
            guard let context else { return }
            let monitor = Unmanaged<DeviceMonitor>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { monitor.rescanSoon() }
        }, me)
        found = DeviceScanner.scan()
    }

    public func rescan() {
        let now = DeviceScanner.scan()
        guard now != found else { return }
        found = now
        onChange()
    }

    /// Ein Dock meldet viele Geräte auf einmal.
    private func rescanSoon() {
        guard pending == nil else { return }
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            self?.pending = nil
            self?.rescan()
        }
    }

    private nonisolated static func drain(_ iterator: io_iterator_t) {
        while case let o = IOIteratorNext(iterator), o != 0 { IOObjectRelease(o) }
    }
}
