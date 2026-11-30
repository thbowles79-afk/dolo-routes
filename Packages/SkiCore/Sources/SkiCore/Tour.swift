import Foundation

/// A ready-made tour from the dataset (tools/skidata/data/tours.json): stops and the limits the tour needs,
/// loaded into the planner as an ordinary, editable route.
public struct Tour: Codable, Hashable, Identifiable, Sendable {
    /// The least the tour needs. Loading it raises the skier's limits to these (see `RoutePreferences.applying`).
    public struct Needs: Codable, Hashable, Sendable {
        public var maxDifficulty: DifficultyLimit?
        public var useSkiBuses: Bool?

        public init(maxDifficulty: DifficultyLimit? = nil, useSkiBuses: Bool? = nil) {
            self.maxDifficulty = maxDifficulty
            self.useSkiBuses = useSkiBuses
        }
    }

    public let id: String
    public let name: String
    public let description: String
    public let waypoints: [Waypoint]
    public let prefs: Needs

    public init(id: String, name: String, description: String, waypoints: [Waypoint], prefs: Needs = Needs()) {
        self.id = id
        self.name = name
        self.description = description
        self.waypoints = waypoints
        self.prefs = prefs
    }
}

extension RoutePreferences {
    /// These preferences raised to what `tour` needs: a harder difficulty limit if the tour needs one, and ski buses
    /// on if it uses them. Nothing is lowered; pace and the other settings stay, avoided lifts and runs are cleared.
    /// Same rule as `prefsForTour` in web/src/core/tours.ts.
    public func applying(_ tour: Tour) -> RoutePreferences {
        var next = self
        next.avoidedEdgeIDs = []
        if let need = tour.prefs.maxDifficulty, need.rank > maxDifficulty.rank { next.maxDifficulty = need }
        if tour.prefs.useSkiBuses == true { next.useSkiBuses = true }
        return next
    }
}
