import Foundation
import Testing
@testable import ButlerKit
@testable import HomeNetwork
@testable import SMBMount

private let homeSignature = "IPv4.Router=192.168.1.1;IPv4.RouterHardwareAddress=aa:bb:cc:00:00:01"
private let foreignSignature = "IPv4.Router=192.168.1.1;IPv4.RouterHardwareAddress=aa:bb:cc:00:00:02"

private var places: NetworkPlaces {
    var p = NetworkPlaces()
    p.homes = [HomeWiFi(signature: homeSignature, name: "Zuhause")]
    p.vpns = [VPNChoice(id: "vpn.app", name: "Firma")]
    return p
}

private func vpn(_ id: String = "vpn.app", name: String = "Firma", connected: Bool = true, _ addresses: Set<String> = ["10.0.0.2"]) -> VPNService {
    VPNService(id: id, name: name, isConnected: connected, addresses: addresses)
}

private func access(_ rule: ConnectRule, _ state: NetworkState, via: Set<String> = ["192.168.1.50"]) -> Access {
    rule.access(state, places: places) { via }
}

@Test func anywhereIsNeverRestricted() {
    #expect(access(.anywhere, NetworkState()) == .unrestricted)
}

@Test func homeWiFiIsRecognized() {
    #expect(access(.home, NetworkState(wifi: homeSignature)) == .home)
    #expect(access(.homeOrVPN, NetworkState(wifi: homeSignature)) == .home)
}

@Test func foreignNetworkWithSameAddressesIsDenied() {
    for rule in [ConnectRule.home, .homeOrVPN] {
        #expect(access(rule, NetworkState(wifi: foreignSignature)) == .denied)
        #expect(access(rule, NetworkState()) == .denied)
    }
}

@Test func vpnCountsOnlyWhenAllowedChosenAndUsed() {
    let on = NetworkState(wifi: foreignSignature, vpns: [vpn()])
    #expect(access(.homeOrVPN, on, via: ["10.0.0.2"]) == .vpn)
    #expect(access(.home, on, via: ["10.0.0.2"]) == .denied)
    // Verbunden, aber der Server würde am Tunnel vorbei angesprochen.
    #expect(access(.homeOrVPN, on, via: ["192.168.1.50"]) == .denied)
    #expect(access(.homeOrVPN, on, via: ["10.0.0.2", "192.168.1.50"]) == .denied)
    #expect(access(.homeOrVPN, on, via: []) == .denied)
    #expect(access(.homeOrVPN, NetworkState(vpns: [vpn(connected: false)]), via: ["10.0.0.2"]) == .denied)
    #expect(access(.homeOrVPN, NetworkState(vpns: [vpn("anderes")]), via: ["10.0.0.2"]) == .denied)
    #expect(access(.homeOrVPN, NetworkState(vpns: [vpn("vpn.app", [])]), via: []) == .denied)
    // Anderer Tunnel derselben App.
    #expect(access(.homeOrVPN, NetworkState(vpns: [vpn(name: "Kunde")]), via: ["10.0.0.2"]) == .denied)
}

@Test func signatureNeedsHardwareAddress() {
    #expect(NetworkScanner.signature(["NetworkSignature": homeSignature]) == homeSignature)
    #expect(NetworkScanner.signature(["NetworkSignature": "IPv4.Router=192.168.1.1"]) == nil)
    #expect(NetworkScanner.signature([:]) == nil)
}

@Test func tunnelAddressesFromConnectionStatus() {
    let status: [String: Any] = ["IPv4": ["Addresses": ["10.0.0.2"], "InterfaceName": "utun9"], "IPv6": ["Addresses": ["fd00::2"]],
                                 "DNSServers": ["10.0.0.1"], "NEStatus": 3]
    #expect(NetworkScanner.tunnelAddresses(status) == ["10.0.0.2", "fd00::2"])
    #expect(NetworkScanner.tunnelAddresses(["IPv4": ["InterfaceName": "utun9"]]).isEmpty)
    #expect(NetworkScanner.tunnelAddresses([:]).isEmpty)
}

@Test func routeToThisMac() {
    #expect(Route.localAddresses(to: "127.0.0.1", port: nil) == ["127.0.0.1"])
    #expect(Route.localAddresses(to: "[::1]", port: nil) == ["::1"])
    #expect(Route.localAddresses(to: "gibt-es-nicht.invalid", port: nil).isEmpty)
    #expect(!Route.answers("127.0.0.1", port: 1, timeout: 1))
}

// MARK: Frage beim Verlassen

private let t0 = Date(timeIntervalSince1970: 1_000_000)
private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
private let nas = UUID(), archive = UUID()

@Test func asksAfterTenSeconds() {
    var t = AwayTracker()
    #expect(t.update(away: [nas], now: t0).isEmpty)
    #expect(t.nextDeadline == at(10))
    #expect(t.update(away: [nas], now: at(9)).isEmpty)
    #expect(t.update(away: [nas], now: at(10)) == [nas])
}

@Test func shortInterruptionDoesNotAsk() {
    var t = AwayTracker()
    _ = t.update(away: [nas], now: t0)
    #expect(t.update(away: [], now: at(5)).isEmpty)
    #expect(t.nextDeadline == nil)
    #expect(t.update(away: [nas], now: at(12)).isEmpty)
}

@Test func keepConnectedLastsUntilBackHome() {
    var t = AwayTracker()
    _ = t.update(away: [nas], now: t0)
    t.answer([nas])
    #expect(t.update(away: [nas], now: at(60)).isEmpty)
    #expect(t.nextDeadline == nil)
    #expect(t.update(away: [nas, archive], now: at(61)).isEmpty)
    #expect(t.update(away: [nas, archive], now: at(71)) == [archive])
    _ = t.update(away: [], now: at(80))
    _ = t.update(away: [nas], now: at(90))
    #expect(t.update(away: [nas], now: at(100)) == [nas])
}

@Test func sleepDoesNotAskToDisconnect() {
    var t = AwayTracker()
    _ = t.update(away: [nas], now: t0)
    t.sleep()
    #expect(t.update(away: [nas], now: at(500)).isEmpty)
    t.wake(now: at(1000))
    #expect(t.update(away: [nas], now: at(1001)).isEmpty)
    #expect(t.nextDeadline == at(1020))
    #expect(t.update(away: [nas], now: at(1019)).isEmpty)
    #expect(t.update(away: [nas], now: at(1020)) == [nas])
}

// MARK: Gespeicherte Einstellungen

@Test func readsSharesFromBefore14() throws {
    let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","revision":"6F9619FF-8B86-D011-B42D-00C04FC964FE","name":"","address":"smb://nas.local/Daten","username":"alex","enabled":true}]"#
    let s = try #require(try JSONDecoder().decode([ShareRecord].self, from: Data(old.utf8)).first)
    #expect(s.rule == .anywhere && s.enabled && s.username == "alex")
    var changed = s
    changed.rule = .homeOrVPN
    #expect(try JSONDecoder().decode(ShareRecord.self, from: JSONEncoder().encode(changed)) == changed)
}

@Test func unknownRuleStaysRestricted() throws {
    let new = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","revision":"6F9619FF-8B86-D011-B42D-00C04FC964FE","name":"","address":"smb://nas.local/Daten","username":"alex","enabled":true,"rule":"cable"}"#
    #expect(try JSONDecoder().decode(ShareRecord.self, from: Data(new.utf8)).rule == .home)
}

@Test func placesSurviveStorage() throws {
    #expect(try JSONDecoder().decode(NetworkPlaces.self, from: JSONEncoder().encode(places)) == places)
    #expect(try JSONDecoder().decode(NetworkPlaces.self, from: Data("{}".utf8)) == NetworkPlaces())
    var renamed = places
    renamed.homes[0].name = "Büro"
    #expect(renamed.revision == places.revision)
}

// MARK: Wartezustand

private let hold = JobOnHold(reason: LocalizedText { "warten" }, retryAfter: 60)

@Test func passwordIsNotReadWhileOnHold() async throws {
    let config = Result { try ShareConfig(address: "smb://127.0.0.1:1/Daten", username: "u") }.mapError { $0 as! SMBError }
    let job = SMBMountJob(id: "x", revision: "1", title: LocalizedText { "x" }, config: config, installID: "t", condition: { throw hold }) {
        Issue.record("Passwort wurde gelesen")
        return ""
    }
    await #expect(throws: JobOnHold.self) { try await job.run() }
}

private final class Script: @unchecked Sendable {
    var results: [Result<JobReport, any Error>]
    init(_ r: [Result<JobReport, any Error>]) { results = r }
}

private struct ScriptedJob: ButlerJob {
    let id = "x", revision = "1", title = "x"
    let script: Script
    func run() async throws -> JobReport { try script.results.removeFirst().get() }
}

@MainActor @Test func holdIsNoAlertAndEndsTheFault() async throws {
    var events: [String] = []
    let script = Script([.failure(SMBError.missingPassword), .failure(hold), .success(JobReport(summary: "ok"))])
    let runner = JobRunner(job: ScriptedJob(script: script), alertAfter: 0) { _, e in
        switch e {
        case .succeeded: events.append("ok")
        case .failed: events.append("fehler")
        case .held: events.append("wartet")
        case .alert: events.append("mitteilung")
        case .recovered: events.append("wieder")
        case .reconnected: events.append("wieder")
        }
    }
    for expected in [JobState.failed(message: LocalizedText { SMBError.missingPassword.localizedDescription }, needsUserAction: true), .onHold(hold.reason)] {
        runner.trigger()
        while runner.isRunning { try await Task.sleep(for: .milliseconds(5)) }
        #expect(runner.state == expected)
    }
    runner.trigger(automatic: true)
    while runner.isRunning { try await Task.sleep(for: .milliseconds(5)) }
    runner.stop()
    #expect(events == ["fehler", "mitteilung", "wartet", "ok"])
}
