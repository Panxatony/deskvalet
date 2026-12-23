import Foundation
import Testing
@testable import ButlerKit
@testable import SMBMount

@Test func picksSystemLanguage() {
    #expect(Language.best(for: ["de-DE", "en-US"]) == .german)
    #expect(Language.best(for: ["en-GB", "de-DE"]) == .english)
    #expect(Language.best(for: ["fr-FR", "de_AT"]) == .german)
    #expect(Language.best(for: ["fr-FR"]) == .english)
    #expect(Language.best(for: ["den"]) == .english)
}

@Test func storesChoiceAndFollowsSystemByDefault() throws {
    let suite = "test-\(UUID())"
    let d = try #require(UserDefaults(suiteName: suite))
    defer { d.removePersistentDomain(forName: suite) }
    let l = Localization(defaults: d)
    #expect(l.choice == .system)
    #expect(l.effective == Localization.system)
    l.choice = .english
    #expect(l.effective == .english)
    #expect(Localization(defaults: d).choice == .english)
    l.choice = .system
    #expect(d.string(forKey: "language") == nil)
    #expect(d.persistentDomain(forName: suite)?["AppleLanguages"] == nil)
}

/// Findet Texte mit Umlauten oder deutschen Anführungszeichen, die nicht über tr() laufen.
@Test func noUntranslatedGerman() throws {
    let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Sources")
    let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
    for case let file as URL in files where file.pathExtension == "swift" {
        let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
        for (i, line) in lines.enumerated() {
            let code = line.components(separatedBy: "//")[0]
            if code.contains("\""), code.contains(/[äöüÄÖÜß„]/) {
                #expect(code.contains("tr(") || (i > 0 && lines[i - 1].contains("tr(")), "\(file.lastPathComponent):\(i + 1)")
            }
        }
    }
}
