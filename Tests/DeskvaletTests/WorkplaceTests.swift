import Foundation
import Testing
@testable import Workplace

private let dock = Device(kind: .thunderbolt, key: "a1", name: "Dock", isUnique: true)
private let screen = Device(kind: .display, key: "1-2", name: "Display", isUnique: false)
private let t0 = Date(timeIntervalSince1970: 1_000_000)
private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
private func app(_ id: String) -> WorkplaceApp { WorkplaceApp(bundleID: id, name: id, path: "/Applications/\(id).app") }

private func workplace(_ devices: [Device] = [dock], apps: [String] = ["mail"], onConnect: Bool = false) -> Workplace {
    var w = Workplace()
    w.devices = devices
    w.apps = apps.map(app)
    w.launchesOnConnect = onConnect
    return w
}

@Test func launchesOnceAtLogin() {
    let w = workplace()
    var e = WorkplaceEngine()
    #expect(e.begin([w], present: [dock.id], isLogin: true, now: t0) == [.launch(w.id)])
    #expect(e.update([w], present: [dock.id], now: at(5)) == [])
    #expect(e.isConnected(w.id))
}

@Test func waitsForLateDeviceAtLogin() {
    let w = workplace()
    var e = WorkplaceEngine()
    #expect(e.begin([w], present: [], isLogin: true, now: t0) == [])
    #expect(e.update([w], present: [dock.id], now: at(29)) == [.launch(w.id)])

    var late = WorkplaceEngine()
    _ = late.begin([w], present: [], isLogin: true, now: t0)
    #expect(late.update([w], present: [dock.id], now: at(31)) == [])
    #expect(late.isConnected(w.id))
}

@Test func doesNotLaunchWhenOnlyDeskvaletRestarts() {
    let w = workplace(onConnect: true)
    var e = WorkplaceEngine()
    #expect(e.begin([w], present: [dock.id], isLogin: false, now: t0) == [])
}

@Test func launchesOnConnectOnlyWithOption() {
    let on = workplace(onConnect: true), off = workplace()
    var e = WorkplaceEngine()
    _ = e.begin([on, off], present: [], isLogin: false, now: t0)
    #expect(e.update([on, off], present: [dock.id], now: at(100)) == [.launch(on.id)])
    #expect(Workplace().launchesOnConnect)
}

@Test func anyDeviceIsEnough() {
    let w = workplace([dock, screen])
    var e = WorkplaceEngine()
    #expect(e.begin([w], present: [screen.id], isLogin: true, now: t0) == [.launch(w.id)])
    // Eines von beiden bleibt verbunden.
    _ = e.update([w], present: [dock.id], now: at(40))
    #expect(e.update([w], present: [dock.id], now: at(60)) == [])
}

@Test func asksOnlyAfterRealDisconnect() {
    let w = workplace(onConnect: true)
    var e = WorkplaceEngine()
    _ = e.begin([w], present: [dock.id], isLogin: false, now: t0)
    #expect(e.update([w], present: [], now: at(100)) == [])
    #expect(e.nextDeadline == at(110))
    // Wackelkontakt: weder Frage noch erneuter Start.
    #expect(e.update([w], present: [dock.id], now: at(105)) == [])
    #expect(e.nextDeadline == nil)
    _ = e.update([w], present: [], now: at(200))
    #expect(e.update([w], present: [], now: at(210)) == [.ask(w.id)])
    #expect(e.update([w], present: [], now: at(300)) == [])
}

@Test func dismissesQuestionOnReconnect() {
    let w = workplace()
    var e = WorkplaceEngine()
    _ = e.begin([w], present: [dock.id], isLogin: false, now: t0)
    _ = e.update([w], present: [], now: at(1))
    #expect(e.update([w], present: [], now: at(11)) == [.ask(w.id)])
    #expect(e.update([w], present: [dock.id], now: at(15)) == [.dismiss(w.id)])

    _ = e.update([w], present: [], now: at(20))
    _ = e.update([w], present: [], now: at(30))
    e.answered(w.id)
    #expect(e.update([w], present: [dock.id], now: at(40)) == [])
}

@Test func sleepDoesNotAsk() {
    let w = workplace(onConnect: true)
    var e = WorkplaceEngine()
    _ = e.begin([w], present: [dock.id], isLogin: false, now: t0)
    e.sleep()
    #expect(e.update([w], present: [], now: at(10)) == [])
    #expect(e.nextDeadline == nil)
    e.wake(now: at(5000))
    #expect(e.update([w], present: [], now: at(5000)) == [])
    #expect(e.nextDeadline == at(5020))
    #expect(e.update([w], present: [dock.id], now: at(5015)) == [])

    // Im Ruhezustand wirklich abgezogen: Frage nach dem Aufwachen.
    e.sleep()
    e.wake(now: at(9000))
    _ = e.update([w], present: [], now: at(9000))
    #expect(e.update([w], present: [], now: at(9020)) == [.ask(w.id)])
}

@Test func editingNeverLaunchesOrAsks() {
    var w = workplace(onConnect: true)
    var e = WorkplaceEngine()
    #expect(e.begin([], present: [dock.id], isLogin: true, now: t0) == [])
    #expect(e.update([w], present: [dock.id], now: at(5)) == [])
    w.devices = [screen]
    #expect(e.update([w], present: [dock.id], now: at(50)) == [])
    #expect(e.update([w], present: [dock.id], now: at(500)) == [])
    w.enabled = false
    #expect(e.update([w], present: [screen.id], now: at(600)) == [])
    #expect(!e.isConnected(w.id))
}

@Test func removingWorkplaceClosesQuestion() {
    let w = workplace()
    var e = WorkplaceEngine()
    _ = e.begin([w], present: [dock.id], isLogin: false, now: t0)
    _ = e.update([w], present: [], now: at(1))
    _ = e.update([w], present: [], now: at(11))
    #expect(e.update([], present: [], now: at(12)) == [.dismiss(w.id)])
}

@Test func keepsAppsOfOtherConnectedWorkplace() {
    let office = workplace([dock], apps: ["mail", "teams"]), home = workplace([screen], apps: ["mail"])
    var e = WorkplaceEngine()
    _ = e.begin([office, home], present: [dock.id, screen.id], isLogin: false, now: t0)
    _ = e.update([office, home], present: [screen.id], now: at(1))
    #expect(e.update([office, home], present: [screen.id], now: at(11)) == [.ask(office.id)])
    #expect(e.appsToQuit(office.id, in: [office, home]).map(\.bundleID) == ["teams"])
}

@Test func readsThunderboltDevices() throws {
    #expect(DeviceScanner.thunderbolt(["Depth": 0, "UID": 5, "Device Model Name": "Mac"]) == nil)
    let a = try #require(DeviceScanner.thunderbolt(["Depth": 1, "UID": NSNumber(value: Int64(-5)), "Device Vendor Name": "CalDigit, Inc.",
                                                    "Device Model Name": "Element Hub", "Vendor ID": 32903]))
    let b = try #require(DeviceScanner.thunderbolt(["Depth": 2, "UID": NSNumber(value: Int64(-6)), "Vendor ID": 32903]))
    #expect(a.device.name == "CalDigit Element Hub")
    #expect(a.device.key == "fffffffffffffffb")
    #expect(a.device.isUnique && a.id != b.id)
}

@Test func recognizesUSBDocks() throws {
    func usb(_ location: Int, cls: Int = 9, serial: String? = nil, vendor: Int = 0x2109) throws -> DeviceScanner.Found {
        var p: [String: Any] = ["idVendor": vendor, "idProduct": 1, "bDeviceClass": cls, "locationID": location, "USB Product Name": "Hub"]
        p["USB Serial Number"] = serial
        return try #require(DeviceScanner.usb(p))
    }
    #expect(try usb(0x0210_0000).isLikely)
    #expect(try !usb(0x0211_0000).isLikely)
    #expect(try !usb(0x0210_0000, cls: 0).isLikely)
    #expect(try !usb(0x0210_0000, vendor: 0x8087).isLikely)
    // Der Anschluss gehört nicht zur Kennung.
    #expect(try usb(0x0210_0000, serial: "AB12CD34").id == usb(0x0330_0000, serial: "AB12CD34").id)
    #expect(try !usb(0x0210_0000, serial: "000000001").device.isUnique)
}

@Test(arguments: [("", false), ("0", false), ("000000001", false), ("123456789ABC", false), ("0123456789", false), ("11111111", false),
                  ("AB12CD34", true), ("A00XZ1278", true)])
func detectsPlaceholderSerials(_ s: String, _ real: Bool) {
    #expect(DeviceScanner.isRealSerial(s) == real)
}

@Test func loginSessionCountsOnce() {
    let s = LoginSession(id: "x", start: t0)
    #expect(s.isFresh(lastSeen: nil, now: at(20)))
    #expect(!s.isFresh(lastSeen: "x", now: at(20)))
    #expect(!s.isFresh(lastSeen: nil, now: at(3600)))
    #expect(LoginSession.current().id == LoginSession.current().id)
    #expect(LoginSession.current().start < .now)
}

/// Büro verlassen, unterwegs arbeiten, zurückkommen.
@Test func launchesAgainAfterReturning() {
    let w = workplace(onConnect: true)
    var e = WorkplaceEngine()
    _ = e.begin([w], present: [dock.id], isLogin: true, now: t0)
    _ = e.update([w], present: [], now: at(100))
    #expect(e.update([w], present: [], now: at(110)) == [.ask(w.id)])
    e.answered(w.id)
    #expect(e.update([w], present: [dock.id], now: at(9000)) == [.launch(w.id)])

    // Dasselbe mit zugeklapptem Mac: im Ruhezustand abgezogen und wieder angeschlossen.
    e.sleep()
    e.wake(now: at(10000))
    _ = e.update([w], present: [], now: at(10000))
    #expect(e.update([w], present: [], now: at(10020)) == [.ask(w.id)])
    e.answered(w.id)
    e.sleep()
    #expect(e.update([w], present: [dock.id], now: at(20000)) == [])
    e.wake(now: at(20010))
    #expect(e.update([w], present: [dock.id], now: at(20010)) == [.launch(w.id)])
}

/// Gespeicherte Arbeitsplätze behalten ihre Einstellung.
@Test func keepsStoredConnectOption() throws {
    let data = try JSONEncoder().encode([workplace(onConnect: false)])
    #expect(try JSONDecoder().decode([Workplace].self, from: data).first?.launchesOnConnect == false)
}

@Test func readsWorkplacesFromOlderVersion() throws {
    // So gespeichert von der ersten Fassung, ohne onDisconnect.
    let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Dock","enabled":true,"launchesOnConnect":false,"devices":[{"kind":"thunderbolt","key":"a1","name":"Dock","isUnique":true}],"apps":[{"bundleID":"mail","name":"Mail","path":"/x"}]}]"#
    let w = try #require(try JSONDecoder().decode([Workplace].self, from: Data(old.utf8)).first)
    #expect(w.devices == [dock] && w.apps.count == 1 && !w.launchesOnConnect)
    #expect(w.onDisconnect == .ask && w.countdownSeconds == 10)
    var changed = w
    changed.onDisconnect = .countdown
    changed.countdownSeconds = 30
    #expect(try JSONDecoder().decode(Workplace.self, from: JSONEncoder().encode(changed)) == changed)
}

@Test func unknownCountdownLengthFallsBack() throws {
    var w = Workplace()
    w.countdownSeconds = 0
    #expect(try JSONDecoder().decode(Workplace.self, from: JSONEncoder().encode(w)).countdownSeconds == 10)
}

@Test func shortCountdownEnds() {
    let c = Countdown(seconds: 10, now: t0)
    #expect(!c.isOver(now: at(9)))
    #expect(c.isOver(now: at(10)))
}

@Test func countdownEnds() {
    let c = Countdown(seconds: 30, now: t0)
    #expect(c.remaining(now: t0) == 30)
    #expect(!c.isOver(now: at(29)))
    #expect(c.isOver(now: at(30)))
    #expect(c.remaining(now: at(99)) == 0)
}

@Test func countdownWaitsDuringSleep() {
    var c = Countdown(seconds: 30, now: t0)
    c.pause(now: at(5))
    c.pause(now: at(8)) // Bildschirm und System melden den Ruhezustand getrennt.
    #expect(!c.isOver(now: at(5000)))
    c.resume(now: at(5000))
    c.resume(now: at(5001))
    #expect(c.remaining(now: at(5000)) == 25)
    #expect(c.isOver(now: at(5025)))

    var late = Countdown(seconds: 30, now: t0)
    late.pause(now: at(29))
    late.resume(now: at(100))
    #expect(late.remaining(now: at(100)) == 10)
}
