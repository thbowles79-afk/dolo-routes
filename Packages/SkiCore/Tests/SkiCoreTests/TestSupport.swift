import Foundation
@testable import SkiCore

enum Fixtures {
    struct Missing: Error { let name: String }

    static func url(_ name: String) throws -> URL {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
            throw Missing(name: name)
        }
        return url
    }

    /// The synthetic "Testberg" resort produced by tools/skidata/fixtures.py (real pipeline output).
    static let network: SkiNetwork = {
        do {
            return try SkiNetwork.load(from: Fixtures.url("testberg"))
        } catch {
            fatalError("Fixture testberg.json failed to load: \(error)")
        }
    }()

    static var planner: RoutePlanner { RoutePlanner(network: network) }

    /// Valley Gondola → Panorama → Upper Chair → Valley Run back to the valley.
    static func roundTrip() throws -> PlannedRoute {
        try planner.plan(
            waypoints: [.edge("l100"), .edge("l104"), .node(1)],
            preferences: RoutePreferences(maxDifficulty: .intermediate)
        ).get()
    }
}

struct GoldenFile: Decodable {
    struct Case: Decodable {
        let name: String
        let waypoints: [Waypoint]
        let prefs: RoutePreferences
        let expectedEdgeIDs: [String]?
        let expectedSeconds: Double?
    }

    let cases: [Case]
}

/// Simulated GPS: walks every step's polyline at a fixed spacing.
func simulateFixes(
    along steps: [RouteStep], every meters: Double = 15, accuracy: Double = 8,
    skip: (Int, Double, Double) -> Bool = { _, _, _ in false },
    into engine: inout GuidanceEngine
) -> [GuidanceEvent] {
    var events: [GuidanceEvent] = []
    var time = Date(timeIntervalSince1970: 0)
    for (index, step) in steps.enumerated() {
        let length = Geo.length(of: step.geometry)
        var m = 0.0
        while m <= length {
            if !skip(index, m, length), let p = Geo.coordinate(along: step.geometry, meters: m) {
                events += engine.update(location: p, horizontalAccuracy: accuracy, timestamp: time)
            }
            m += meters
            time += 5
        }
    }
    if let end = steps.last?.end {
        events += engine.update(location: end, horizontalAccuracy: accuracy, timestamp: time)
    }
    return events
}

extension Array where Element == GuidanceEvent {
    var advancedTo: [Int] {
        compactMap { event -> Int? in
            if case .advanced(_, let to) = event { return to }
            return nil
        }
    }
}
