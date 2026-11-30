import Foundation
import Testing
@testable import SkiCore

@Suite("Route links (shared with the web planner)")
struct RouteLinkTests {
    private struct Shared: Decodable {
        struct Case: Decodable { let encoded: String }
        let encoded: String
        let withBuses: Case
    }

    private func shared() throws -> Shared {
        try JSONDecoder().decode(Shared.self, from: Data(contentsOf: Fixtures.url("route_link")))
    }

    private var expected: RouteLink {
        RouteLink(
            name: "Testberg loop – über die Panorama",
            waypoints: [.edge("l100"), .edge("l104"), .node(1)],
            preferences: RoutePreferences(
                maxDifficulty: .intermediate, ability: .sporty, avoidDragLifts: true, allowFreeride: false,
                avoidedEdgeIDs: ["r102:10-12", "l107"]
            ),
            dataVersion: "20260101T000000Z"
        )
    }

    @Test func decodesTheSharedFixture() throws {
        let link = try RouteLink(encoded: shared().encoded)
        #expect(link == expected)
    }

    @Test func encodesByteForByteLikePythonAndTypeScript() throws {
        #expect(try expected.encoded() == shared().encoded)
    }

    @Test func parsesAppAndWebURLs() throws {
        let appURL = try expected.appURL()
        #expect(appURL.scheme == "doloroutes")
        #expect(RouteLink(url: appURL) == expected)

        let webURL = try expected.webURL(base: URL(string: "https://example.github.io/dolo-routes/")!)
        #expect(webURL.absoluteString.hasPrefix("https://example.github.io/dolo-routes/#r="))
        #expect(RouteLink(url: webURL) == expected)

        #expect(RouteLink(url: URL(string: "doloroutes://route?r=bm90LWpzb24")!) == nil)  // "not-json"
        #expect(RouteLink(url: URL(string: "https://example.com/#about")!) == nil)
    }

    @Test func skiBusesTravelInLinksByteForByte() throws {
        var withBuses = expected
        withBuses.preferences.useSkiBuses = true
        #expect(try withBuses.encoded() == shared().withBuses.encoded)
        #expect(try RouteLink(encoded: shared().withBuses.encoded) == withBuses)
        #expect(try RouteLink(encoded: shared().encoded).preferences.useSkiBuses == false)
    }

    @Test func rejectsGarbage() {
        #expect(throws: RouteLink.LinkError.malformed) { try RouteLink(encoded: "not-json") }
    }
}
