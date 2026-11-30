import Foundation
import Testing
@testable import SkiCore

@Suite("Dataset & network")
struct NetworkTests {
    @Test func decodesPipelineOutput() throws {
        let net = Fixtures.network
        #expect(net.edges.filter { $0.kind == .lift && !$0.isDescent }.count == 3)
        #expect(net.edges.filter { $0.isDescent }.map(\.id) == ["l100-down"])
        // Panorama is split where the Baita Testa hut sits (node 41), so it is 2 edges.
        #expect(net.edges.filter { $0.kind == .run }.count == 7)
        #expect(net.edges.filter { $0.kind == .link }.count == 15)
        #expect(net.nodes.count == 17)
        #expect(net.dataVersion == "20260101T000000Z")
        #expect(net.attribution.contains("OpenStreetMap"))

        let gondola = try #require(net.edge(id: "l100"))
        #expect(gondola.kind == .lift)
        #expect(gondola.liftType == .gondola)
        #expect(gondola.durationS == 360)
        #expect(gondola.area == "Testberg")
        #expect(gondola.from == 1 && gondola.to == 2)

        let black = try #require(net.edge(id: "r102:10-12"))
        #expect(black.name == "Black Wall")  // inherited from the OSM route relation
        #expect(black.difficulty == .advanced)

        let region = try #require(net.regions.first)
        #expect(region.name == "Testberg")
        #expect(region.bounds?.contains(gondola.geometry[0]) == true)

        let bus = try #require(net.edge(id: "bshuttle:valley-upper"))
        #expect(bus.kind == .bus)
        #expect(bus.from == 1 && bus.to == 30)
        #expect(bus.durationS == 360 && bus.intervalS == 1200)
        #expect(bus.fromStop == "Testberg valley" && bus.toStop == "Upper Chair")
        #expect(bus.note == "Free with the ski pass")
        #expect(bus.displayName == "Testberg shuttle")
        #expect(net.edges.filter { $0.kind == .bus }.count == 2)

        let tour = try #require(net.tours.first)
        #expect(net.tours.count == 1)
        #expect(tour.id == "testberg-loop" && tour.name == "Testberg loop")
        #expect(tour.waypoints == [.edge("l100"), .edge("l104"), .node(1)])
        #expect(tour.prefs == Tour.Needs(maxDifficulty: .intermediate))
    }

    @Test func rejectsUnknownSchema() {
        let json = #"{"schema":99,"dataVersion":"x","generatedAt":"","attribution":"","bbox":[0,0,1,1],"nodes":[],"edges":[],"regions":[]}"#
        #expect(throws: SkiDataError.unsupportedSchema(99)) {
            try SkiNetwork.decode(Data(json.utf8))
        }
    }

    @Test func toleratesUnknownLiftTypesAndDifficulties() throws {
        let json = #"""
        {"schema":2,"dataVersion":"x","generatedAt":"","attribution":"","bbox":[0,0,1,1],
         "nodes":[{"id":1,"lon":11.0,"lat":46.0},{"id":2,"lon":11.0,"lat":46.01}],
         "edges":[{"id":"l1","kind":"lift","from":1,"to":2,"liftType":"hovercraft","lengthM":1112,"geometry":[[11.0,46.0],[11.0,46.01]]},
                  {"id":"r1","kind":"run","from":2,"to":1,"difficulty":"insane","lengthM":1112,"geometry":[[11.0,46.01],[11.0,46.0]]}],
         "regions":[]}
        """#
        let net = try SkiNetwork.decode(Data(json.utf8))
        #expect(net.edge(id: "l1")?.liftType == nil)
        #expect(net.edge(id: "r1")?.difficulty == nil)
        #expect(net.edge(id: "r1")?.displayName == "Unmarked run")
    }

    @Test func nearestNodeAndEdge() throws {
        let net = Fixtures.network
        let valley = try #require(net.nodes[1])
        let nearby = Geo.offset(valley, east: -5, north: 0)
        #expect(net.nearestNode(to: nearby)?.id == 1)
        #expect(net.nearestNode(to: Geo.offset(valley, east: -5000, north: 0)) == nil)

        let gondola = try #require(net.edge(id: "l100"))
        let midLift = try #require(Geo.coordinate(along: gondola.geometry, meters: 600))
        let hit = try #require(net.nearestEdge(to: Geo.offset(midLift, east: 8, north: 0), within: 30))
        #expect(net.edges[hit.index].id == "l100")
    }

    @Test func searchGroupsAndRanks() {
        let net = Fixtures.network
        #expect(Set(net.search("upper").map(\.title)) == ["Upper Chair", "Upper Bowl"])
        #expect(net.search("PANO").first?.title == "Panorama")
        #expect(net.search("c2").first?.title == "Upper Chair")  // by ref
        #expect(net.search("   ").isEmpty)
        #expect(net.search("shuttle").isEmpty)  // ski buses aren't stops you search for
        let valleyRun = net.search("valley run").first
        #expect(valleyRun?.kind == .run)
        #expect(valleyRun?.subtitle.hasPrefix("Red") == true)
    }

    @Test func decodesPlaces() throws {
        let net = Fixtures.network
        #expect(net.places.map(\.name) == ["Testdorf", "Testjoch", "Baita Testa", "Gipfelstube"])
        #expect(net.places.map(\.kind) == [.village, .pass, .hut, .hut])
        let hut = try #require(net.place(id: "n502"))
        #expect(hut.node == 41 && hut.area == "Testberg" && hut.aliases == ["Testahütte"])
        // Huts and passes name the stop at their node; villages don't (their lift does).
        #expect(net.landmark(at: 41)?.name == "Baita Testa")
        #expect(net.landmark(at: 1) == nil)
        let village = try #require(net.place(id: "n500"))
        let pass = try #require(net.place(id: "n501"))
        #expect(net.subtitle(for: village) == "Village · lifts at Valley Gondola")
        #expect(net.subtitle(for: pass) == "Mountain pass · Testberg")
        #expect(net.subtitle(for: hut) == "Hut · Testberg")
    }

    @Test func placesOffTheNetworkOrMalformedAreSkipped() throws {
        var raw = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: Fixtures.url("testberg"))) as? [String: Any])
        var places = try #require(raw["places"] as? [[String: Any]])
        places.append(["id": "n9", "name": "Nowhere", "kind": "hut", "lon": 1.0, "lat": 2.0, "node": 999])
        places.append(["id": "n8", "kind": "castle"])
        raw["places"] = places
        #expect(try SkiNetwork.decode(JSONSerialization.data(withJSONObject: raw)).places.count == 4)
        raw.removeValue(forKey: "places")
        #expect(try SkiNetwork.decode(JSONSerialization.data(withJSONObject: raw)).places.isEmpty)
    }

    @Test func searchFindsPlacesByAnyName() throws {
        let net = Fixtures.network
        #expect(net.searchAll("testahutte").map(\.title) == ["Baita Testa"])  // German name, no umlaut
        #expect(net.searchAll("paese di").map(\.title) == ["Testdorf"])
        // Name matches beat area matches: places named "Test…" come before every lift and run in Testberg.
        #expect(net.searchAll("test").prefix(3).map(\.title) == ["Testdorf", "Testjoch", "Baita Testa"])
        let panorama = try #require(net.search("PANO").first)
        #expect(net.searchAll("PANO").first == .feature(panorama))
        #expect(net.search("testa").isEmpty)  // plain search stays lifts and runs
    }

    @Test func displayNames() {
        let line = [Coordinate(latitude: 46, longitude: 11), Coordinate(latitude: 46.001, longitude: 11)]
        #expect(SkiEdge(id: "a", kind: .lift, from: 1, to: 2, ref: "7", liftType: .chairLift, lengthM: 1, geometry: line).displayName == "Lift 7")
        #expect(SkiEdge(id: "b", kind: .lift, from: 1, to: 2, liftType: .tBar, lengthM: 1, geometry: line).displayName == "T-bar")
        #expect(SkiEdge(id: "c", kind: .run, from: 1, to: 2, difficulty: .intermediate, lengthM: 1, geometry: line).displayName == "Unnamed red run")
    }
}

@Suite("Geo")
struct GeoTests {
    @Test func distanceOfOneDegreeLatitude() {
        let d = Geo.distance(Coordinate(latitude: 46, longitude: 11), Coordinate(latitude: 47, longitude: 11))
        #expect(abs(d - 111_195) < 1)
    }

    @Test func projectionOntoPolyline() throws {
        let a = Coordinate(latitude: 46.5, longitude: 11.8)
        let b = Geo.offset(a, east: 0, north: 100)
        let p = try #require(Geo.project(Geo.offset(a, east: 10, north: 50), onto: [a, b]))
        #expect(abs(p.distance - 10) < 0.1)
        #expect(abs(p.fraction - 0.5) < 0.01)
        #expect(abs(p.along - 50) < 0.1)
    }

    @Test func coordinateAlongLine() throws {
        let a = Coordinate(latitude: 46.5, longitude: 11.8)
        let b = Geo.offset(a, east: 100, north: 0)
        let c = Geo.offset(b, east: 0, north: 100)
        let mid = try #require(Geo.coordinate(along: [a, b, c], meters: 150))
        #expect(Geo.distance(mid, Geo.offset(b, east: 0, north: 50)) < 0.5)
        #expect(Geo.coordinate(along: [a, b, c], meters: 10_000) == c)
    }
}
