import Foundation

/// Lädt gespeicherte Listen Eintrag für Eintrag: Ein unlesbarer Eintrag, etwa aus einer neueren
/// Version, kostet nicht die übrigen.
public enum StoredList {
    /// Sind Einträge unlesbar, bleibt das Original unter „<key>.unreadable“ erhalten, denn beim
    /// nächsten Sichern stehen unter `key` nur noch die lesbaren.
    public static func load<T: Decodable>(_ key: String, from defaults: UserDefaults = .standard) -> [T] {
        guard let data = defaults.data(forKey: key) else { return [] }
        let entries = try? JSONDecoder().decode([Entry<T>].self, from: data)
        let values = entries?.compactMap(\.value) ?? []
        if entries == nil || values.count != entries?.count { defaults.set(data, forKey: key + ".unreadable") }
        return values
    }

    private struct Entry<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: any Decoder) throws { value = try? T(from: decoder) }
    }
}
