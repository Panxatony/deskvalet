import Foundation
import Observation

/// Versionsnummer wie „1.4“ oder „v1.4.1“, Zahl für Zahl verglichen: 1.10 ist neuer als 1.9.
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    private let parts: [Int]
    public let description: String

    /// Nil bei allem, was keine reine Versionsnummer ist, zum Beispiel „1.5-beta“.
    public init?(_ text: String) {
        let number = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let fields = number.split(separator: ".", omittingEmptySubsequences: false)
        let values = fields.compactMap { f in f.allSatisfy { $0.isASCII && $0.isNumber } ? Int(f) : nil }
        guard !values.isEmpty, values.count == fields.count else { return nil }
        parts = values
        description = number
    }

    public static func < (a: Self, b: Self) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0, y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    public static func == (a: Self, b: Self) -> Bool { !(a < b) && !(b < a) }
}

public enum ReleaseFeed {
    /// Fest eingebaut. Eine Adresse aus der Antwort wird nie geöffnet.
    public static let page = URL(string: "https://github.com/Panxatony/deskvalet/releases/latest")!
    static let api = URL(string: "https://api.github.com/repos/Panxatony/deskvalet/releases/latest")!

    /// Neueste veröffentlichte Version. Entwürfe und Vorabversionen liefert GitHub hier nicht.
    public static func latest() async throws -> AppVersion {
        var request = URLRequest(url: api, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // Sonst stünden hier die Versionen von App und macOS.
        request.setValue("Deskvalet", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try version(in: data)
    }

    static func version(in data: Data) throws -> AppVersion {
        struct Release: Decodable { let tag_name: String }
        guard let v = AppVersion(try JSONDecoder().decode(Release.self, from: data).tag_name) else {
            throw URLError(.cannotParseResponse)
        }
        return v
    }
}

/// Sucht einmal am Tag nach einer neuen Version. Meldet sich nur, wenn es eine gibt; Fehler bleiben still.
@MainActor @Observable
public final class UpdateChecker {
    public enum Status: Sendable { case idle, checking, upToDate, failed }

    public static let interval: TimeInterval = 24 * 3600
    private static let automaticKey = "update.automatic", dateKey = "update.lastCheck", latestKey = "update.latest"

    public private(set) var status = Status.idle
    private var latest: AppVersion?
    public var automatic: Bool {
        didSet { defaults.set(automatic, forKey: Self.automaticKey) }
    }

    @ObservationIgnored private let current: AppVersion?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: @Sendable () async throws -> AppVersion
    @ObservationIgnored private var loop: Task<Void, Never>?

    /// - Parameter current: Eigene Version; nil ohne App-Bundle, dann wird nie gesucht.
    public init(current: AppVersion?, defaults: UserDefaults = .standard,
                fetch: @escaping @Sendable () async throws -> AppVersion = { try await ReleaseFeed.latest() }) {
        self.current = current
        self.defaults = defaults
        self.fetch = fetch
        automatic = defaults.object(forKey: Self.automaticKey) as? Bool ?? true
        latest = defaults.string(forKey: Self.latestKey).flatMap { AppVersion($0) }
    }

    /// Neuere Version, falls bekannt. Verschwindet von selbst, sobald sie installiert ist.
    public var available: AppVersion? {
        guard let current, let latest, latest > current else { return nil }
        return latest
    }

    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            // Direkt nach der Anmeldung steht das Netz oft noch nicht.
            try? await Task.sleep(for: .seconds(60))
            while !Task.isCancelled {
                if let self, self.isDue(at: .now) { await self.check() }
                // Nach einem Fehlschlag also in einer Stunde wieder.
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    func isDue(at now: Date) -> Bool {
        guard automatic, current != nil else { return false }
        guard let last = defaults.object(forKey: Self.dateKey) as? Date else { return true }
        // Liegt der Zeitpunkt in der Zukunft, wurde die Uhr verstellt.
        return last > now || now.timeIntervalSince(last) >= Self.interval
    }

    public func check() async {
        guard status != .checking, current != nil else { return }
        status = .checking
        do {
            let found = try await fetch()
            latest = found
            defaults.set(found.description, forKey: Self.latestKey)
            defaults.set(Date.now, forKey: Self.dateKey)
            status = .upToDate
        } catch {
            status = .failed
        }
    }
}
