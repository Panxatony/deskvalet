import Foundation
import Testing
@testable import ButlerKit

private func v(_ s: String) -> AppVersion { AppVersion(s)! }

@Test func comparesVersionsNumerically() {
    #expect(v("1.10") > v("1.9"))
    #expect(v("v1.5") > v("1.4"))
    #expect(v("1.4.1") > v("1.4"))
    #expect(v("2") > v("1.99"))
    #expect(v("1.4.0") == v("v1.4"))
    #expect(v("v1.5").description == "1.5")
}

@Test func rejectsOtherTags() {
    for s in ["", "v", "1.", ".5", "1.5-beta", "latest", "1..2", "-1", "1.٥", "99999999999999999999"] {
        #expect(AppVersion(s) == nil, "\(s)")
    }
}

@Test func readsReleaseAnswer() throws {
    #expect(try ReleaseFeed.version(in: Data(#"{"tag_name":"v1.5","html_url":"https://example.com","body":"x"}"#.utf8)) == v("1.5"))
    #expect(throws: (any Error).self) { try ReleaseFeed.version(in: Data(#"{"message":"Not Found"}"#.utf8)) }
    #expect(throws: (any Error).self) { try ReleaseFeed.version(in: Data(#"{"tag_name":"nightly"}"#.utf8)) }
}

@MainActor private func withDefaults(_ body: @MainActor (UserDefaults) async throws -> Void) async throws {
    let suite = "test-\(UUID())"
    let d = try #require(UserDefaults(suiteName: suite))
    defer { d.removePersistentDomain(forName: suite) }
    try await body(d)
}

@MainActor @Test func reportsNewerVersionUntilInstalled() async throws {
    try await withDefaults { d in
        let c = UpdateChecker(current: v("1.5"), defaults: d) { v("1.6") }
        #expect(c.available == nil && c.isDue(at: .now))
        await c.check()
        #expect(c.available == v("1.6"))
        #expect(!c.isDue(at: .now))
        #expect(c.isDue(at: .now + UpdateChecker.interval + 1))
        #expect(c.isDue(at: .now - 3600))
        // Nach einem Neustart bleibt der Hinweis, nach dem Update ist er weg.
        #expect(UpdateChecker(current: v("1.5"), defaults: d).available == v("1.6"))
        #expect(UpdateChecker(current: v("1.6"), defaults: d).available == nil)
    }
}

@MainActor @Test func sameOrOlderReleaseIsNoUpdate() async throws {
    try await withDefaults { d in
        for release in ["1.5", "1.4"] {
            let c = UpdateChecker(current: v("1.5"), defaults: d) { v(release) }
            await c.check()
            #expect(c.available == nil && c.status == .upToDate)
        }
    }
}

@MainActor @Test func failedCheckIsRepeatedAndKeepsNotice() async throws {
    try await withDefaults { d in
        d.set("1.6", forKey: "update.latest")
        let c = UpdateChecker(current: v("1.5"), defaults: d) { throw URLError(.notConnectedToInternet) }
        await c.check()
        #expect(c.status == .failed && c.isDue(at: .now) && c.available == v("1.6"))
    }
}

@MainActor @Test func automaticCheckCanBeTurnedOff() async throws {
    try await withDefaults { d in
        let c = UpdateChecker(current: v("1.5"), defaults: d) { v("1.6") }
        #expect(c.automatic)
        c.automatic = false
        #expect(!c.isDue(at: .now))
        #expect(!UpdateChecker(current: v("1.5"), defaults: d).automatic)
    }
}

@MainActor @Test func neverChecksWithoutOwnVersion() async throws {
    try await withDefaults { d in
        let c = UpdateChecker(current: nil, defaults: d) {
            Issue.record("Es wurde gesucht")
            return v("1.6")
        }
        #expect(!c.isDue(at: .now))
        await c.check()
        #expect(c.status == .idle && c.available == nil)
    }
}
