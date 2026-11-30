import Foundation

/// A village, mountain pass or hut (rifugio, mountain restaurant) from the dataset's optional `places` key
/// (tools/skidata/skidata/places.py). `node` is where a route reaches it: a lift's valley station for villages,
/// the nearest lift station or run point for passes and huts. Mirrors `Place` in web/src/core/types.ts.
public struct Place: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case village, pass, hut

        public var displayName: String {
            switch self {
            case .village: "Village"
            case .pass: "Mountain pass"
            case .hut: "Hut"
            }
        }
    }

    public let id: String
    public let name: String
    public let kind: Kind
    public let lon: Double
    public let lat: Double
    public let node: Int64
    public let area: String?
    /// Names in other languages (German, Italian, Ladin), for search.
    public let aliases: [String]?

    public init(
        id: String, name: String, kind: Kind, lon: Double, lat: Double, node: Int64, area: String? = nil, aliases: [String]? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.lon = lon
        self.lat = lat
        self.node = node
        self.area = area
        self.aliases = aliases
    }

    public var coordinate: Coordinate { Coordinate(latitude: lat, longitude: lon) }
}

/// A search hit: a lift or run (grouped per feature), or a place.
public enum SearchHit: Identifiable, Hashable, Sendable {
    case feature(SearchResult)
    case place(Place)

    public var id: String {
        switch self {
        case .feature(let r): r.id
        case .place(let p): "place|\(p.id)"
        }
    }

    public var title: String {
        switch self {
        case .feature(let r): r.title
        case .place(let p): p.name
        }
    }
}

extension SkiNetwork {
    /// Where a place is reached, as shown under its name: "Hut · Alta Badia", "Village · lifts at Boè".
    /// Same text as `placeSubtitle` in web/src/core/network.ts.
    public func subtitle(for place: Place) -> String {
        var parts = [place.kind.displayName]
        if place.kind == .village {
            let lift = outgoingEdges(from: place.node).map { edges[$0] }
                .first { $0.kind == .lift && !$0.isDescent && $0.isNamed }
            if let lift { parts.append("lifts at \(lift.displayName)") }
        } else if let area = place.area {
            parts.append(area)
        }
        return parts.joined(separator: " · ")
    }

    /// Lifts, runs and places in one list, best matches first; a lift or run wins a tie.
    /// Same ranking as `SkiNetwork.search` in web/src/core/network.ts.
    public func searchAll(_ query: String, limit: Int = 40) -> [SearchHit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        var scored: [(score: Int, order: Int, title: String, hit: SearchHit)] = scoredFeatures(q).map {
            (score: $0.score, order: 0, title: $0.result.title, hit: SearchHit.feature($0.result))
        }
        for place in places {
            let score = Self.matchScore(q, in: [[place.name], place.aliases ?? [], [place.area ?? ""]])
            if score != Int.max { scored.append((score: score, order: 1, title: place.name, hit: SearchHit.place(place))) }
        }
        scored.sort { a, b in
            if a.score != b.score { return a.score < b.score }
            if a.order != b.order { return a.order < b.order }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
        return scored.prefix(limit).map { $0.hit }
    }

    /// 0 = the first field starts with the query, 5 = it contains it, +10 for each field after the first.
    static func matchScore(_ q: String, in fields: [[String]]) -> Int {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var score = Int.max
        for (i, hay) in fields.enumerated() {
            for h in hay where !h.isEmpty {
                guard let r = h.range(of: q, options: options) else { continue }
                score = min(score, i * 10 + (r.lowerBound == h.startIndex ? 0 : 5))
            }
        }
        return score
    }
}
