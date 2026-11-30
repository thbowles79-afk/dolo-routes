import Foundation
import Testing
@testable import SkiCore

@Suite("Route planning")
struct PlannerTests {
    /// Contract test: the Swift planner must agree with the Python reference router
    /// (tools/skidata/skidata/routing.py) on every golden case.
    @Test func matchesPythonReferenceRoutes() throws {
        let data = try Data(contentsOf: Fixtures.url("golden_routes"))
        let golden = try JSONDecoder().decode(GoldenFile.self, from: data)
        #expect(golden.cases.count >= 5)
        for c in golden.cases {
            switch Fixtures.planner.plan(waypoints: c.waypoints, preferences: c.prefs) {
            case .success(let route):
                #expect(route.edgeIDs == c.expectedEdgeIDs, "\(c.name)")
                if let expected = c.expectedSeconds {
                    #expect(abs(route.totalSeconds - expected) < 0.01, "\(c.name)")
                }
            case .failure(let error):
                #expect(c.expectedEdgeIDs == nil, "\(c.name) failed: \(error)")
            }
        }
    }

    @Test func reportsWhichStopIsUnreachable() {
        let result = Fixtures.planner.plan(
            waypoints: [.edge("l104"), .node(1)],
            preferences: RoutePreferences(maxDifficulty: .easy)
        )
        #expect(result == .failure(.unreachable(stop: 1)))
    }

    @Test func validatesWaypoints() {
        let p = Fixtures.planner
        #expect(p.plan(waypoints: [.node(1)], preferences: RoutePreferences()) == .failure(.notEnoughWaypoints))
        #expect(p.plan(waypoints: [.node(1), .edge("nope")], preferences: RoutePreferences()) == .failure(.unknownWaypoint("nope")))
        #expect(p.plan(waypoints: [.node(424242), .node(1)], preferences: RoutePreferences()) == .failure(.unknownWaypoint("424242")))
    }

    @Test func avoidedEdgesForceAnAlternative() throws {
        var prefs = RoutePreferences(maxDifficulty: .advanced)
        prefs.avoidedEdgeIDs = ["r102:10-12"]
        let route = try Fixtures.planner.plan(waypoints: [.edge("l100"), .node(1)], preferences: prefs).get()
        #expect(route.edgeIDs.contains("r101:10-12"))
        #expect(!route.edgeIDs.contains("r102:10-12"))
    }

    @Test func abilityChangesTimingNotRoute() throws {
        let relaxed = try Fixtures.planner.plan(
            waypoints: [.edge("l100"), .node(1)], preferences: RoutePreferences(maxDifficulty: .easy, ability: .relaxed)
        ).get()
        let sporty = try Fixtures.planner.plan(
            waypoints: [.edge("l100"), .node(1)], preferences: RoutePreferences(maxDifficulty: .easy, ability: .sporty)
        ).get()
        #expect(relaxed.edgeIDs == sporty.edgeIDs)
        #expect(relaxed.totalSeconds > sporty.totalSeconds)
    }

    @Test func ridesAGondolaDownOnlyWhenSkiingIsNotAnOption() throws {
        let blue = try Fixtures.planner.plan(
            waypoints: [.edge("l100"), .node(1)], preferences: RoutePreferences(maxDifficulty: .easy)
        ).get()
        #expect(!blue.edgeIDs.contains("l100-down"))

        var noRuns = RoutePreferences()
        noRuns.avoidedEdgeIDs = ["r101:10-12", "r102:10-12"]
        let down = try Fixtures.planner.plan(waypoints: [.edge("l100"), .node(1)], preferences: noRuns).get()
        #expect(down.edgeIDs.contains("l100-down"))
        #expect(down.steps.map(\.instruction).contains("Ride Valley Gondola down (gondola)"))
    }

    @Test func usesSkiBusesOnlyWhenTurnedOn() throws {
        var prefs = RoutePreferences(maxDifficulty: .intermediate, avoidedEdgeIDs: ["l100"])
        let waypoints: [Waypoint] = [.node(1), .edge("l104")]
        #expect(Fixtures.planner.plan(waypoints: waypoints, preferences: prefs) == .failure(.unreachable(stop: 1)))

        prefs.useSkiBuses = true
        let route = try Fixtures.planner.plan(waypoints: waypoints, preferences: prefs).get()
        #expect(route.edgeIDs == ["bshuttle:valley-upper", "l104"])
        let bus = try #require(route.steps.first)
        #expect(bus.kind == .bus)
        #expect(bus.title == "Testberg shuttle")
        #expect(bus.instruction == "Take Testberg shuttle to Upper Chair")
        #expect(bus.detail == "From Testberg valley · 6 min ride · about every 20 min · Free with the ski pass · check the timetable")
        #expect(bus.seconds == 360 + 600)  // ride + half the interval
        #expect(route.liftCount == 1)
    }

    @Test func useSkiBusesIsOnlyWrittenWhenOn() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let off = String(decoding: try encoder.encode(RoutePreferences()), as: UTF8.self)
        #expect(!off.contains("useSkiBuses"))
        let on = String(decoding: try encoder.encode(RoutePreferences(useSkiBuses: true)), as: UTF8.self)
        #expect(on.contains(#""useSkiBuses":true"#))
        #expect(try JSONDecoder().decode(RoutePreferences.self, from: Data(on.utf8)).useSkiBuses)
    }

    @Test func plansToAHutHalfWayDownARun() throws {
        let route = try Fixtures.planner.plan(
            waypoints: [.edge("l100"), .node(41)], preferences: RoutePreferences(maxDifficulty: .advanced)
        ).get()
        #expect(route.edgeIDs == ["l100", "x2-40", "r103:40-41"])
        #expect(route.steps.map(\.title) == ["Valley Gondola", "Panorama"])
    }

    @Test func loadingATourRaisesLimitsButNeverLowersThem() throws {
        let tour = try #require(Fixtures.network.tours.first)
        let blue = RoutePreferences(maxDifficulty: .easy, ability: .sporty, avoidedEdgeIDs: ["l107"]).applying(tour)
        #expect(blue == RoutePreferences(maxDifficulty: .intermediate, ability: .sporty))
        #expect(RoutePreferences(maxDifficulty: .expert).applying(tour).maxDifficulty == .expert)
        let busTour = Tour(id: "b", name: "B", description: "", waypoints: [], prefs: Tour.Needs(useSkiBuses: true))
        #expect(RoutePreferences().applying(busTour).useSkiBuses)

        let route = try Fixtures.planner.plan(waypoints: tour.waypoints, preferences: RoutePreferences().applying(tour)).get()
        #expect(route.steps.map(\.title) == ["Valley Gondola", "Panorama", "Upper Chair", "Valley Run"])
    }

    @Test func samePlaceIsAnEmptyPath() {
        #expect(Fixtures.planner.shortestPath(from: 1, to: 1, preferences: RoutePreferences()) == [])
    }

    @Test func preferencesDecodeWithMissingKeys() throws {
        let prefs = try JSONDecoder().decode(RoutePreferences.self, from: Data(#"{"maxDifficulty":"easy"}"#.utf8))
        #expect(prefs == RoutePreferences(maxDifficulty: .easy))
    }

    @Test func waypointWireFormat() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = String(decoding: try encoder.encode([Waypoint.node(1), .edge("l100")]), as: UTF8.self)
        #expect(json == #"[{"node":1},{"edge":"l100"}]"#)
        let back = try JSONDecoder().decode([Waypoint].self, from: Data(json.utf8))
        #expect(back == [.node(1), .edge("l100")])
    }
}

@Suite("Route steps")
struct StepTests {
    @Test func roundTripBecomesFourReadableSteps() throws {
        let route = try Fixtures.roundTrip()
        #expect(route.steps.map(\.kind) == [.lift, .run, .lift, .run])
        #expect(route.steps.map(\.title) == ["Valley Gondola", "Panorama", "Upper Chair", "Valley Run"])
        #expect(route.steps[0].instruction == "Ride Valley Gondola (gondola)")
        #expect(route.steps[1].instruction == "Ski Panorama (red)")
        #expect(route.steps[0].detail == "Gondola · 8 min")  // 6 min ride + 2 min wait
        #expect(route.liftCount == 2)
        // Every edge is accounted for, in order, and times add up.
        #expect(route.steps.flatMap(\.edgeIDs) == route.edgeIDs)
        let sum = route.steps.reduce(0) { $0 + $1.seconds }
        #expect(abs(sum - route.totalSeconds) < 1e-6)
        #expect(route.coordinates.count > 6)
    }

    @Test func mergesSegmentsOfOneRunAndAddsWalkSteps() throws {
        let a = Coordinate(latitude: 46.5, longitude: 11.8)
        let b = Geo.offset(a, east: 0, north: -300)
        let c = Geo.offset(b, east: 0, north: -300)
        let d = Geo.offset(c, east: 150, north: 0)
        let e = Geo.offset(d, east: 0, north: 500)
        let net = SkiNetwork(
            nodes: [1: a, 2: b, 3: c, 4: d, 5: e],
            edges: [
                SkiEdge(id: "r1", kind: .run, from: 1, to: 2, name: "Saslong", difficulty: .advanced, lengthM: Geo.distance(a, b), geometry: [a, b]),
                SkiEdge(id: "r2", kind: .run, from: 2, to: 3, name: "Saslong", difficulty: .intermediate, lengthM: Geo.distance(b, c), geometry: [b, c]),
                SkiEdge(id: "x", kind: .link, from: 3, to: 4, lengthM: Geo.distance(c, d), geometry: [c, d]),
                SkiEdge(id: "l", kind: .lift, from: 4, to: 5, name: "Ciampinoi", liftType: .gondola, lengthM: Geo.distance(d, e), geometry: [d, e]),
            ]
        )
        let route = try RoutePlanner(network: net).plan(waypoints: [.edge("r1"), .edge("l")], preferences: RoutePreferences()).get()
        #expect(route.steps.map(\.kind) == [.run, .transfer, .lift])
        #expect(route.steps[0].edgeIDs == ["r1", "r2"])
        #expect(route.steps[0].difficulty == .advanced)  // hardest segment wins
        #expect(route.steps[0].geometry.count == 3)
        #expect(route.steps[1].title == "Walk to Ciampinoi")
        #expect(route.steps[1].instruction == "Walk or skate 150 m to Ciampinoi")
        #expect(route.steps.map(\.id) == [0, 1, 2])
    }

    @Test func formatting() {
        #expect(RouteFormatting.duration(45) == "45 s")
        #expect(RouteFormatting.duration(360) == "6 min")
        #expect(RouteFormatting.duration(3600) == "1 h")
        #expect(RouteFormatting.duration(3900) == "1 h 05 min")
        #expect(RouteFormatting.distance(80) == "80 m")
        #expect(RouteFormatting.distance(2400) == "2.4 km")
    }
}
