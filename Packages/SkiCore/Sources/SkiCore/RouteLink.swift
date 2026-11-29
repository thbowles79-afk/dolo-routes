import Foundation

/// A route (stops + preferences) packed into a URL so it can travel between the web planner and
/// the iPhone app. v1 = base64url (no padding) of canonical JSON with sorted keys:
/// `{"d"?: dataVersion, "n"?: name, "p": preferences, "v": 1, "w": waypoints}`.
/// Identical encoding in web/src/core/routeLink.ts and tools/skidata/fixtures.py (shared fixture
/// `route_link.json` is checked by all three test suites).
public struct RouteLink: Codable, Equatable, Sendable {
    public static let appScheme = "doloroutes"

    public var version: Int
    public var name: String?
    public var waypoints: [Waypoint]
    public var preferences: RoutePreferences
    public var dataVersion: String?

    private enum CodingKeys: String, CodingKey {
        case version = "v", name = "n", waypoints = "w", preferences = "p", dataVersion = "d"
    }

    public enum LinkError: Error, Equatable {
        case malformed
        case unsupportedVersion(Int)
    }

    public init(name: String?, waypoints: [Waypoint], preferences: RoutePreferences, dataVersion: String?) {
        self.version = 1
        self.name = name
        self.waypoints = waypoints
        self.preferences = preferences
        self.dataVersion = dataVersion
    }

    public init(route: PlannedRoute, name: String?, dataVersion: String?) {
        self.init(name: name, waypoints: route.waypoints, preferences: route.preferences, dataVersion: dataVersion)
    }

    public init(saved: SavedRoute) {
        self.init(name: saved.name, waypoints: saved.waypoints, preferences: saved.preferences, dataVersion: saved.dataVersion)
    }

    /// Decodes the base64url payload.
    public init(encoded: String) throws {
        var b64 = encoded.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = b64.count % 4
        if remainder > 0 { b64 += String(repeating: "=", count: 4 - remainder) }
        guard let data = Data(base64Encoded: b64) else { throw LinkError.malformed }
        let link: RouteLink
        do {
            link = try JSONDecoder().decode(RouteLink.self, from: data)
        } catch {
            throw LinkError.malformed
        }
        guard link.version == 1 else { throw LinkError.unsupportedVersion(link.version) }
        self = link
    }

    /// Canonical base64url encoding (sorted keys, no padding).
    public func encoded() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var canonical = self
        canonical.name = (name?.isEmpty == true) ? nil : name
        canonical.dataVersion = (dataVersion?.isEmpty == true) ? nil : dataVersion
        return try encoder.encode(canonical).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// `doloroutes://route?r=…`, opens this app.
    public func appURL() throws -> URL {
        var components = URLComponents()
        components.scheme = Self.appScheme
        components.host = "route"
        components.queryItems = [URLQueryItem(name: "r", value: try encoded())]
        guard let url = components.url else { throw LinkError.malformed }
        return url
    }

    /// `<web planner>#r=…`, opens the web planner (works on any device).
    public func webURL(base: URL) throws -> URL {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.fragment = "r=\(try encoded())"
        guard let url = components?.url else { throw LinkError.malformed }
        return url
    }

    /// Accepts `doloroutes://route?r=…` and `https://…#r=…`.
    public init?(url: URL) {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var payload = components?.queryItems?.first(where: { $0.name == "r" })?.value
        if payload == nil, let fragment = components?.fragment {
            for part in fragment.split(separator: "&") where part.hasPrefix("r=") {
                payload = String(part.dropFirst(2))
            }
        }
        guard let payload, let link = try? RouteLink(encoded: payload) else { return nil }
        self = link
    }
}
