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
    /// Status neben den Aufgaben; `.idle`, wenn es nichts zu melden gibt.
    var status: Overall { get }
    var isConfigured: Bool { get }
    /// Einmal beim Start der App, nicht bei der Diagnose im Terminal.
    func start()
    /// Zusätzliche Abschnitte im Menü.
    func menu() -> AnyView
    func settingsView(butler: Butler) -> AnyView
}

extension ButlerModule {
    var status: Overall { .idle }
    var isConfigured: Bool { !jobs.isEmpty }
    func start() {}
    func menu() -> AnyView { AnyView(EmptyView()) }
}
