import Foundation
import Testing
@testable import SkiCore

@Suite("Turn-by-turn guidance")
struct GuidanceTests {
    @Test func followsARoundTripToTheEnd() throws {
        let route = try Fixtures.roundTrip()
        var engine = GuidanceEngine(steps: route.steps)
        let events = simulateFixes(along: route.steps, into: &engine)
        #expect(events.advancedTo == [1, 2, 3])
        #expect(events.last == .finished)
        #expect(!events.contains(.offRoute))
        #expect(engine.state.isFinished)
        #expect(engine.state.remainingSeconds == 0)
    }

    @Test func recoversWhenGPSMissesTheEndOfALift() throws {
        let route = try Fixtures.roundTrip()
        var engine = GuidanceEngine(steps: route.steps)
        // No fixes for the last 150 m of the Upper Chair and the first 200 m of the Valley Run.
        let events = simulateFixes(along: route.steps, skip: { step, m, length in
            (step == 2 && m > length - 150) || (step == 3 && m < 200)
        }, into: &engine)
        #expect(events.advancedTo == [1, 2, 3])
        #expect(events.last == .finished)
    }

    @Test func doesNotJumpAheadWhileRidingALiftNextToTheNextRun() throws {
        // Lift goes 1 km north; the next run comes straight back down 25 m to the east.
        let bottom = Coordinate(latitude: 46.5, longitude: 11.8)
        let top = Geo.offset(bottom, east: 0, north: 1000)
        let runStart = Geo.offset(top, east: 25, north: 0)
        let runEnd = Geo.offset(bottom, east: 25, north: 0)
        let net = SkiNetwork(
            nodes: [1: bottom, 2: top, 3: runStart, 4: runEnd],
            edges: [
                SkiEdge(id: "l", kind: .lift, from: 1, to: 2, name: "Chair", liftType: .chairLift, lengthM: 1000, geometry: [bottom, top]),
                SkiEdge(id: "x", kind: .link, from: 2, to: 3, lengthM: 25, geometry: [top, runStart]),
                SkiEdge(id: "r", kind: .run, from: 3, to: 4, name: "Back Down", difficulty: .easy, lengthM: 1000, geometry: [runStart, runEnd]),
            ]
        )
        let route = try RoutePlanner(network: net).plan(waypoints: [.edge("l"), .edge("r")], preferences: RoutePreferences()).get()
        #expect(route.steps.count == 2)

        var engine = GuidanceEngine(steps: route.steps)
        var advancedAt: Double?
        var m = 0.0
        while m <= 1000, advancedAt == nil {
            let p = try #require(Geo.coordinate(along: [bottom, top], meters: m))
            let events = engine.update(location: p, horizontalAccuracy: 8, timestamp: Date(timeIntervalSince1970: m))
            if !events.advancedTo.isEmpty { advancedAt = m }
            m += 20
        }
        let at = try #require(advancedAt)
        #expect(at >= 940, "advanced to the run while still \(1000 - at) m below the top")
    }

    @Test func detectsOffRouteAndRecovery() throws {
        let route = try Fixtures.roundTrip()
        var engine = GuidanceEngine(steps: route.steps)
        let start = try #require(route.steps.first?.start)
        var time = Date(timeIntervalSince1970: 0)
        engine.update(location: start, horizontalAccuracy: 10, timestamp: time)

        var events: [GuidanceEvent] = []
        let far = Geo.offset(start, east: -600, north: 0)
        for _ in 0..<6 {
            time += 10
            events += engine.update(location: far, horizontalAccuracy: 10, timestamp: time)
        }
        #expect(events == [.offRoute])
        #expect(engine.state.isOffRoute)

        time += 10
        #expect(engine.update(location: start, horizontalAccuracy: 10, timestamp: time) == [.backOnRoute])
        #expect(!engine.state.isOffRoute)
    }

    @Test func neverOffRouteOnABusAndArrivesNearTheStop() throws {
        let route = try Fixtures.planner.plan(
            waypoints: [.node(1), .edge("l104")],
            preferences: RoutePreferences(maxDifficulty: .intermediate, avoidedEdgeIDs: ["l100"], useSkiBuses: true)
        ).get()
        #expect(route.steps.map(\.kind) == [.bus, .lift])
        var engine = GuidanceEngine(steps: route.steps)
        let start = try #require(route.steps[0].start)
        let end = try #require(route.steps[0].end)
        var time = Date(timeIntervalSince1970: 0)
        var events = engine.update(location: start, horizontalAccuracy: 10, timestamp: time)

        // The road can be far from the straight line between stops.
        let road = Geo.offset(start, east: 0, north: 600)
        for _ in 0..<6 {
            time += 10
            events += engine.update(location: road, horizontalAccuracy: 10, timestamp: time)
        }
        #expect(!events.contains(.offRoute))
        #expect(!engine.state.isOffRoute)
        #expect(engine.state.currentStepIndex == 0)

        // Getting off 100 m short of the lift station counts as arrived.
        time += 10
        events = engine.update(location: Geo.offset(end, east: -100, north: 0), horizontalAccuracy: 10, timestamp: time)
        #expect(events == [.advanced(from: 0, to: 1)])
    }

    @Test func ignoresInaccurateFixes() throws {
        let route = try Fixtures.roundTrip()
        var engine = GuidanceEngine(steps: route.steps)
        let end = try #require(route.steps[0].end)
        #expect(engine.update(location: end, horizontalAccuracy: 500, timestamp: Date()).isEmpty)
        #expect(engine.update(location: end, horizontalAccuracy: -1, timestamp: Date()).isEmpty)
        #expect(engine.state.currentStepIndex == 0)
    }

    @Test func manualControls() throws {
        let route = try Fixtures.roundTrip()
        var engine = GuidanceEngine(steps: route.steps)
        let fullTime = engine.state.remainingSeconds
        #expect(abs(fullTime - route.totalSeconds) < 1e-6)
        #expect(engine.advanceManually() == [.advanced(from: 0, to: 1)])
        #expect(engine.state.remainingSeconds < fullTime)
        engine.goBack()
        #expect(engine.state.currentStepIndex == 0)
        for _ in 0..<3 { engine.advanceManually() }
        #expect(engine.advanceManually() == [.finished])
        #expect(engine.state.isFinished)
    }
}

@Suite("Saved routes")
struct StoreTests {
    @Test func saveAndLoadRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = RouteFileStore(fileURL: dir.appendingPathComponent("routes.json"))
        #expect(try store.load().isEmpty)

        let route = try Fixtures.roundTrip()
        let saved = SavedRoute(name: "Testberg loop", route: route, dataVersion: Fixtures.network.dataVersion,
                               now: Date(timeIntervalSince1970: 1_700_000_000))
        try store.save([saved])
        let loaded = try store.load()
        #expect(loaded == [saved])
        #expect(loaded.first?.summary.contains("2 lifts") == true)
        #expect(loaded.first?.shareText.contains("1. Ride Valley Gondola") == true)
    }
}
