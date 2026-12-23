import Foundation
import Observation

/// Liefert den Text in der eingestellten Sprache. Beide Fassungen stehen an der Aufrufstelle,
/// damit keine Übersetzung fehlen kann. SwiftUI-Ansichten aktualisieren sich beim Umschalten.
public func tr(_ de: @autoclosure () -> String, _ en: @autoclosure () -> String) -> String {
    Localization.shared.effective == .german ? de() : en()
}

/// Text, der erst beim Anzeigen entsteht und deshalb einem Sprachwechsel folgt.
public struct LocalizedText: Equatable, Sendable {
    private let make: @Sendable () -> String
    public init(_ make: @escaping @Sendable () -> String) { self.make = make }
    public var text: String { make() }
    public static func == (a: Self, b: Self) -> Bool { a.text == b.text }
}

public enum LanguageChoice: String, CaseIterable, Sendable {
    case system, german = "de", english = "en"
}

public enum Language: String, Sendable {
    case german = "de", english = "en"

    /// Erste unterstützte Sprache aus der Wunschliste, sonst Englisch.
    static func best(for preferences: [String]) -> Language {
        for p in preferences {
            if let l = Language(rawValue: String(p.lowercased().prefix { $0 != "-" && $0 != "_" })) { return l }
        }
        return .english
    }
}

@Observable
public final class Localization: @unchecked Sendable {
    public static let shared = Localization(defaults: .standard)

    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var storedChoice: LanguageChoice
    @ObservationIgnored private var storedEffective: Language

    private static let key = "language"

    init(defaults: UserDefaults) {
        self.defaults = defaults
        storedChoice = defaults.string(forKey: Self.key).flatMap(LanguageChoice.init) ?? .system
        storedEffective = Self.resolve(storedChoice)
    }

    public var effective: Language {
        access(keyPath: \.effective)
        return lock.withLock { storedEffective }
    }

    public var choice: LanguageChoice {
        get {
            access(keyPath: \.choice)
            return lock.withLock { storedChoice }
        }
        set {
            withMutation(keyPath: \.choice) {
                withMutation(keyPath: \.effective) {
                    // AppleLanguages: Damit folgen beim nächsten Start auch die Dialoge von macOS.
                    if newValue == .system {
                        defaults.removeObject(forKey: Self.key)
                        defaults.removeObject(forKey: "AppleLanguages")
                    } else {
                        defaults.set(newValue.rawValue, forKey: Self.key)
                        defaults.set([newValue.rawValue], forKey: "AppleLanguages")
                    }
                    lock.withLock {
                        storedChoice = newValue
                        storedEffective = Self.resolve(newValue)
                    }
                }
            }
        }
    }

    /// Sprache, die „Systemsprache“ gerade ergibt.
    public static var system: Language {
        // Nicht Locale.preferredLanguages: Das merkt sich eine frühere Auswahl bis zum Neustart.
        let list = CFPreferencesCopyAppValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication) as? [String]
        return .best(for: list ?? Locale.preferredLanguages)
    }

    private static func resolve(_ choice: LanguageChoice) -> Language {
        switch choice {
        case .system: system
        case .german: .german
        case .english: .english
        }
    }
}
