import ButlerKit
import SwiftUI

/// Ein Funktionsbereich mit eigenen Aufgaben und eigener Einstellungsseite.
/// Neue Module werden nur in `Butler.init` eingetragen.
@MainActor
protocol ButlerModule: AnyObject {
    var id: String { get }
    var title: String { get }
    var symbol: String { get }
    var jobs: [any ButlerJob] { get }
    /// Vom Modul aufzurufen, wenn sich `jobs` geändert hat.
    var onJobsChanged: () -> Void { get set }
    func settingsView(butler: Butler) -> AnyView
}
