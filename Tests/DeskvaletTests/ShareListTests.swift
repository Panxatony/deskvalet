import Foundation
import Testing
@testable import SMBMount

@Test func recognizesServerOnly() {
    for s in ["smb://nas.local", "smb://nas.local/", " nas.local ", "192.168.1.5"] {
        #expect(ServerAddress(s) != nil, "\(s)")
    }
    for s in ["", "smb://", "smb://nas.local/Daten", "nas.local/Daten", "http://nas.local", "smb://u:p@nas.local"] {
        #expect(ServerAddress(s) == nil, "\(s)")
    }
    #expect(ServerAddress("nas.local")?.address(of: "Meine Daten") == "smb://nas.local/Meine%20Daten")
}

private func table(_ rows: [(String, String)]) -> Data {
    func pad(_ s: String) -> String { s + String(repeating: " ", count: max(1, 48 - s.utf8.count)) }
    let lines = rows.map { pad($0.0) + $0.1 }
    return Data(([pad("Share") + "Type    Comments", "-------------------------------"] + lines
        + ["", "\(rows.count) shares listed", ""]).joined(separator: "\n").utf8)
}

@Test func parsesShareTable() {
    let long = String(repeating: "x", count: 60)
    let out = table([("Öffentliche Bücher", "Disk    "), ("Backup Disk", "Disk    alte Disk"), ("IPC$", "Pipe    IPC"),
                     ("ADMIN$", "Disk    "), ("Drucker", "Printer "), (long, "Disk    "), ("archiv", "Disk")])
    #expect(ShareList.parse(out) == ["archiv", "Backup Disk", "Öffentliche Bücher", long])
    #expect(ShareList.parse(Data("Unsinn".utf8)).isEmpty)
}

/// Ersatzprogramm, das wie smbutil am Terminal nach dem Passwort fragt.
private func fakeTool(_ body: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "smb-\(UUID()).sh")
    try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
    chmod(url.path, 0o700)
    return url
}

private let ask = """
stty -echo </dev/tty; printf 'Password for nas: ' >/dev/tty; read -r p </dev/tty
"""

@Test func answersPasswordPromptWithoutArguments() throws {
    let tool = try fakeTool(ask + """

    case "$*" in *geh*) exit 9;; esac
    [ "$p" = 'ge h"eim$ü' ] || exit 77
    printf '%-48sType    Comments\\n---\\n%-48sDisk    \\n' Share Daten
    """)
    defer { try? FileManager.default.removeItem(at: tool) }
    let server = try #require(ServerAddress("nas"))
    #expect(try ShareList.fetch(server: server, username: "lars", password: "ge h\"eim$ü", tool: tool.path) == ["Daten"])
    #expect(throws: SMBError.listFailed(77)) {
        try ShareList.fetch(server: server, username: "lars", password: "falsch", tool: tool.path)
    }
}

@Test func stopsOnSecondPromptAndTimeout() throws {
    let server = try #require(ServerAddress("nas"))
    let twice = try fakeTool(ask + "\n" + ask), hangs = try fakeTool("exec sleep 30")
    defer { [twice, hangs].forEach { try? FileManager.default.removeItem(at: $0) } }
    #expect(throws: SMBError.listFailed(77)) {
        try ShareList.fetch(server: server, username: "u", password: "x", tool: twice.path)
    }
    #expect(throws: SMBError.mountFailed(ETIMEDOUT)) {
        try ShareList.fetch(server: server, username: "u", password: "x", tool: hangs.path, timeout: 0.5)
    }
}

@Test func buildsAddressFromMDNSHost() {
    #expect(FoundServer.address(host: "nas.local.", port: 445) == "smb://nas.local")
    #expect(FoundServer.address(host: "nas.local", port: 4455) == "smb://nas.local:4455")
}

@Test func ignoresBonjourSuffix() {
    #expect(ServerBrowser.baseName("MacBook Pro (2)") == "MacBook Pro")
    #expect(ServerBrowser.baseName("NAS (Keller)") == "NAS (Keller)")
}

@Test func distinguishesMissingPasswordPrompt() throws {
    let tool = try fakeTool("exit 77")
    defer { try? FileManager.default.removeItem(at: tool) }
    #expect(throws: SMBError.rejectedWithoutPassword) {
        try ShareList.fetch(server: #require(ServerAddress("nas")), username: "u", password: "x", tool: tool.path)
    }
}

/// Echter Server mit erfundenem Benutzer: smbutil muss wirklich nach dem Passwort fragen.
/// Läuft nur mit DESKVALET_TEST_HOST.
@Test(.enabled(if: ProcessInfo.processInfo.environment["DESKVALET_TEST_HOST"] != nil))
func realServerAsksForPassword() throws {
    let server = try #require(ServerAddress(ProcessInfo.processInfo.environment["DESKVALET_TEST_HOST"]!))
    #expect(throws: SMBError.listFailed(77)) {
        try ShareList.fetch(server: server, username: "gibtsnicht", password: "erfunden")
    }
}

@Test func mergesServicesOfOneDevice() {
    func s(_ n: String, _ t: String) -> FoundServer { FoundServer(name: n, type: t, domain: "local.") }
    let merged = FoundServer.merge([s("NAS", "_afpovertcp._tcp"), s("NAS", "_smb._tcp"), s("NAS", "_adisk._tcp"),
                                    s("QNAP(TimeMachine)", "_adisk._tcp"), s("QNAP(AFP)", "_afpovertcp._tcp"),
                                    s("Büro (2)", "_smb._tcp")])
    #expect(merged == [s("NAS", "_smb._tcp"), s("QNAP(AFP)", "_afpovertcp._tcp"), s("Büro (2)", "_smb._tcp")])
    #expect(merged.filter(\.announcesSMB).count == 2)
}

@Test func infoPlistListsAllServiceTypes() throws {
    let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Resources/Info.plist")
    let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any]
    #expect(plist?["NSBonjourServices"] as? [String] == FoundServer.types)
}
