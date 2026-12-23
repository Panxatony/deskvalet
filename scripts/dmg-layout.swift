// Richtet das Fenster des DMG ein: Hintergrundbild mit Kurzanleitung und Symbolpositionen.
// Schreibt die .DS_Store selbst, damit der Finder dafür nicht gesteuert werden muss.
//   swift dmg-layout.swift <Volume>
import AppKit

let volume = URL(filePath: CommandLine.arguments[1])
let size = NSSize(width: 680, height: 480)
let icons: [(name: String, x: UInt32, y: UInt32)] = [
    // Nach Name sortiert, wie es die .DS_Store verlangt.
    ("Applications", 510, 130), ("Deskvalet.app", 170, 130), ("Kurzanleitung.txt", 595, 345), ("Quick Guide.txt", 460, 345),
]

// MARK: Hintergrundbild

func draw(scale: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale,
                               pixelsHigh: Int(size.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let navy = NSColor(srgbRed: 0.106, green: 0.165, blue: 0.255, alpha: 1)
    let gold = NSColor(srgbRed: 0.784, green: 0.588, blue: 0.243, alpha: 1)
    NSColor(srgbRed: 0.969, green: 0.953, blue: 0.918, alpha: 1).set()
    NSRect(origin: .zero, size: size).fill()

    // Pfeil von der App zum Ordner (y zählt hier von unten)
    let y = size.height - 130
    gold.set()
    let arrow = NSBezierPath()
    arrow.lineWidth = 6
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.move(to: NSPoint(x: 285, y: y)); arrow.line(to: NSPoint(x: 393, y: y))
    arrow.move(to: NSPoint(x: 373, y: y + 18)); arrow.line(to: NSPoint(x: 393, y: y))
    arrow.line(to: NSPoint(x: 373, y: y - 18))
    arrow.stroke()
    NSRect(x: 40, y: size.height - 240, width: size.width - 80, height: 1).fill()

    let steps = [
        ("Drag Deskvalet to Applications", "Deskvalet auf „Applications“ (Programme) ziehen"),
        ("Open it from Applications", "Aus dem Ordner „Programme“ starten"),
        ("Add a share or a workplace", "Share oder Arbeitsplatz hinzufügen"),
        ("Allow the macOS requests", "Abfragen von macOS erlauben"),
    ]
    for (i, step) in steps.enumerated() {
        let top = size.height - 262 - CGFloat(i) * 50
        let circle = NSRect(x: 40, y: top - 32, width: 30, height: 30)
        navy.set()
        NSBezierPath(ovalIn: circle).fill()
        let number = NSAttributedString(string: "\(i + 1)", attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .bold), .foregroundColor: NSColor.white])
        number.draw(at: NSPoint(x: circle.midX - number.size().width / 2, y: circle.midY - number.size().height / 2))
        NSAttributedString(string: step.0, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: navy,
        ]).draw(at: NSPoint(x: 84, y: top - 17))
        NSAttributedString(string: step.1, attributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: navy.withAlphaComponent(0.75),
        ]).draw(at: NSPoint(x: 84, y: top - 34))
    }
    return rep
}

let folder = volume.appending(path: ".background")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let picture = folder.appending(path: "hintergrund.tiff")
try NSBitmapImageRep.tiffRepresentationOfImageReps(in: [draw(scale: 1), draw(scale: 2)])!.write(to: picture)

// MARK: Verweis auf das Bild

/// Der Finder erwartet in "icvp" einen klassischen Alias; dafür gibt es keine Swift-Schnittstelle mehr.
func classicAlias(_ url: URL) -> Data? {
    guard let lib = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW),
          let makeRef = dlsym(lib, "FSPathMakeRef"), let newAlias = dlsym(lib, "FSNewAlias"),
          let handleSize = dlsym(lib, "GetHandleSize") else { return nil }
    typealias MakeRef = @convention(c) (UnsafePointer<CChar>, UnsafeMutableRawPointer, UnsafeMutableRawPointer?) -> Int32
    typealias Handle = UnsafeMutablePointer<UnsafeMutableRawPointer>
    typealias NewAlias = @convention(c) (UnsafeRawPointer?, UnsafeRawPointer, UnsafeMutablePointer<Handle?>) -> Int16
    typealias HandleSize = @convention(c) (Handle) -> Int
    var ref = [UInt8](repeating: 0, count: 80)
    guard unsafeBitCast(makeRef, to: MakeRef.self)(url.path, &ref, nil) == 0 else { return nil }
    var handle: Handle?
    guard unsafeBitCast(newAlias, to: NewAlias.self)(nil, ref, &handle) == 0, let handle else { return nil }
    return Data(bytes: handle.pointee, count: unsafeBitCast(handleSize, to: HandleSize.self)(handle))
}

guard let alias = classicAlias(picture), !alias.isEmpty else { fatalError("Alias auf das Hintergrundbild fehlgeschlagen") }
let bookmark = try picture.bookmarkData(options: .suitableForBookmarkFile)

// MARK: .DS_Store (B-Baum mit einem einzigen Blatt)

extension Data {
    mutating func u32(_ v: Int) { Swift.withUnsafeBytes(of: UInt32(v).bigEndian) { append(contentsOf: $0) } }
    mutating func ascii(_ s: String) { append(contentsOf: s.utf8) }
    func padded(to n: Int) -> Data { precondition(count <= n); return self + Data(count: n - count) }
}

func record(_ name: String, _ code: String, _ type: String, _ value: Data) -> Data {
    var d = Data()
    d.u32(name.utf16.count)
    for unit in name.utf16 { Swift.withUnsafeBytes(of: unit.bigEndian) { d.append(contentsOf: $0) } }
    d.ascii(code); d.ascii(type)
    if type == "blob" { d.u32(value.count) }
    return d + value
}

func plist(_ d: [String: Any]) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: d, format: .binary, options: 0)
}

var one = Data(); one.u32(1)
// Reihenfolge ist Pflicht: nach Name, dann nach Kürzel.
var records = [
    record(".", "bwsp", "blob", try plist([
        "WindowBounds": "{{200, 160}, {\(Int(size.width)), \(Int(size.height) + 32)}}",
        "ShowSidebar": false, "ContainerShowSidebar": false, "ShowStatusBar": false,
        "ShowToolbar": false, "ShowTabView": false, "ShowPathbar": false])),
    record(".", "icvl", "type", Data("icnv".utf8)),
    record(".", "icvp", "blob", try plist([
        "viewOptionsVersion": 1, "backgroundType": 2, "backgroundImageAlias": alias,
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
        "iconSize": 112.0, "textSize": 13.0, "labelOnBottom": true, "arrangeBy": "none",
        "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
        "showIconPreview": false, "showItemInfo": false])),
    record(".", "pBBk", "blob", bookmark),
    record(".", "vSrn", "long", one),
]
for icon in icons {
    var p = Data()
    p.u32(Int(icon.x)); p.u32(Int(icon.y)); p.u32(0xFFFF_FFFF); p.u32(0xFFFF_0000)
    records.append(record(icon.name, "Iloc", "blob", p))
}

// Blöcke: 0 = Verzeichnis (2048 @ 2048), 1 = Baumkopf (32 @ 32), 2 = Blatt (leafSize @ leafSize)
var leaf = Data(); leaf.u32(0); leaf.u32(records.count)
records.forEach { leaf.append($0) }
var bits = 12
while 1 << bits < leaf.count { bits += 1 }
let leafSize = 1 << bits
var tree = Data(); tree.u32(2); tree.u32(0); tree.u32(records.count); tree.u32(1); tree.u32(0x1000)
var root = Data(); root.u32(3); root.u32(0)
root.u32(2048 | 11); root.u32(32 | 5); root.u32(leafSize | bits)
root.append(Data(count: 253 * 4))
root.u32(1); root.append(4); root.ascii("DSDB"); root.u32(1)
let used: Set<Int> = [5, 11, bits]
for n in 0..<32 {
    if n >= 5, n < 31, !used.contains(n) { root.u32(1); root.u32(1 << n) } else { root.u32(0) }
}
var file = Data(); file.u32(1)
var body = Data(); body.ascii("Bud1"); body.u32(2048); body.u32(2048); body.u32(2048)
body = body.padded(to: 32) + tree.padded(to: 32)
body = body.padded(to: 2048) + root.padded(to: 2048)
file += body.padded(to: leafSize) + leaf.padded(to: leafSize)
try file.write(to: volume.appending(path: ".DS_Store"))
