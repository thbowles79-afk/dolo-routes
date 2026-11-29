import Foundation

/// A route the user saved. Steps are stored as a snapshot so a route stays readable even after the
/// bundled ski data is refreshed and edge ids change; `waypoints` let us re-plan it.
public struct SavedRoute: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var updatedAt: Date
    public var waypoints: [Waypoint]
    public var preferences: RoutePreferences
    public var dataVersion: String
    public var steps: [RouteStep]
    public var totalSeconds: Double
    public var notes: String?

    public init(
        id: UUID = UUID(), name: String, createdAt: Date = Date(), updatedAt: Date? = nil,
        waypoints: [Waypoint], preferences: RoutePreferences, dataVersion: String,
        steps: [RouteStep], totalSeconds: Double, notes: String? = nil
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.waypoints = waypoints
        self.preferences = preferences
        self.dataVersion = dataVersion
        self.steps = steps
        self.totalSeconds = totalSeconds
        self.notes = notes
    }

    public init(name: String, route: PlannedRoute, dataVersion: String, now: Date = Date()) {
        self.init(
            name: name, createdAt: now, waypoints: route.waypoints, preferences: route.preferences,
            dataVersion: dataVersion, steps: route.steps, totalSeconds: route.totalSeconds
        )
    }

    public var liftCount: Int { steps.filter { $0.kind == .lift }.count }
    public var skiDistanceM: Double { steps.filter { $0.kind == .run }.reduce(0) { $0 + $1.lengthM } }

    public var summary: String {
        "\(RouteFormatting.duration(totalSeconds)) · \(liftCount) lift\(liftCount == 1 ? "" : "s") · \(RouteFormatting.distance(skiDistanceM)) skiing"
    }

    public var shareText: String { RouteFormatting.shareText(name: name, steps: steps, totalSeconds: totalSeconds) }
}

/// JSON file persistence with atomic writes. Small, transparent and easy to migrate later
/// (e.g. to SwiftData + CloudKit if sync across devices becomes a requirement).
public struct RouteFileStore: Sendable {
    public static let currentVersion = 1

    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// `Application Support/Routes/routes.json`
    public static func appDefault() throws -> RouteFileStore {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let dir = base.appendingPathComponent("Routes", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return RouteFileStore(fileURL: dir.appendingPathComponent("routes.json"))
    }

    private struct Envelope: Codable {
        var version: Int
        var routes: [SavedRoute]
    }

    public func load() throws -> [SavedRoute] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Envelope.self, from: data).routes
    }

    public func save(_ routes: [SavedRoute]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(Envelope(version: Self.currentVersion, routes: routes))
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: [.atomic])
    }
}
