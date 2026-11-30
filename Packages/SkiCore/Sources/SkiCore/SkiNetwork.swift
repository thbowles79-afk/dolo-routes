import Foundation

public enum EdgeKind: String, Codable, Sendable {
    case lift, run, link, bus
}

/// OSM `piste:difficulty`. Colors follow the Italian/European convention.
public enum Difficulty: String, Codable, Sendable, CaseIterable, Comparable {
    case novice, easy, intermediate, advanced, expert, freeride

    public var rank: Int {
        switch self {
        case .novice: 0
        case .easy: 1
        case .intermediate: 2
        case .advanced: 3
        case .expert: 4
        case .freeride: 5
        }
    }

    public static func < (lhs: Difficulty, rhs: Difficulty) -> Bool { lhs.rank < rhs.rank }

    /// Piste color name as signposted in the Dolomites.
    public var colorName: String {
        switch self {
        case .novice: "green"
        case .easy: "blue"
        case .intermediate: "red"
        case .advanced, .expert: "black"
        case .freeride: "freeride"
        }
    }
}

/// OSM `aerialway=*` values that carry skiers.
public enum LiftType: String, Codable, Sendable, CaseIterable {
    case cableCar = "cable_car"
    case gondola
    case mixedLift = "mixed_lift"
    case chairLift = "chair_lift"
    case dragLift = "drag_lift"
    case tBar = "t-bar"
    case jBar = "j-bar"
    case platter
    case ropeTow = "rope_tow"
    case magicCarpet = "magic_carpet"

    /// Surface lifts you ride on skis (avoidable via preferences).
    public var isDragLift: Bool {
        switch self {
        case .dragLift, .tBar, .jBar, .platter, .ropeTow: true
        default: false
        }
    }

    public var displayName: String {
        switch self {
        case .cableCar: "Cable car"
        case .gondola: "Gondola"
        case .mixedLift: "Chair/gondola"
        case .chairLift: "Chairlift"
        case .dragLift: "Drag lift"
        case .tBar: "T-bar"
        case .jBar: "J-bar"
        case .platter: "Platter lift"
        case .ropeTow: "Rope tow"
        case .magicCarpet: "Magic carpet"
        }
    }
}

/// A directed piece of the ski network: a lift (bottom → top), a run segment (downhill), a short
/// walking/skating link that glues features together, or a ski bus ride between two lift stations.
public struct SkiEdge: Identifiable, Sendable {
    public let id: String
    public let kind: EdgeKind
    public let from: Int64
    public let to: Int64
    public let name: String?
    public let ref: String?
    public let difficulty: Difficulty?
    public let liftType: LiftType?
    public let lengthM: Double
    public let durationS: Double?
    public let area: String?
    public let osmId: Int64?
    /// A two-way lift (gondola, cable car) ridden from top to bottom.
    public let isDescent: Bool
    /// Ski buses only: seconds between buses, a ticket note, and the stop names.
    public let intervalS: Double?
    public let note: String?
    public let fromStop: String?
    public let toStop: String?
    public let geometry: [Coordinate]

    public init(
        id: String, kind: EdgeKind, from: Int64, to: Int64, name: String? = nil, ref: String? = nil,
        difficulty: Difficulty? = nil, liftType: LiftType? = nil, lengthM: Double, durationS: Double? = nil,
        area: String? = nil, osmId: Int64? = nil, isDescent: Bool = false, intervalS: Double? = nil,
        note: String? = nil, fromStop: String? = nil, toStop: String? = nil, geometry: [Coordinate]
    ) {
        self.id = id
        self.kind = kind
        self.from = from
        self.to = to
        self.name = name
        self.ref = ref
        self.difficulty = difficulty
        self.liftType = liftType
        self.lengthM = lengthM
        self.durationS = durationS
        self.area = area
        self.osmId = osmId
        self.isDescent = isDescent
        self.intervalS = intervalS
        self.note = note
        self.fromStop = fromStop
        self.toStop = toStop
        self.geometry = geometry
    }

    /// Human-readable name: real name, else ref, else a description.
    public var displayName: String {
        switch kind {
        case .lift:
            if let name, !name.isEmpty { return name }
            if let ref, !ref.isEmpty { return "Lift \(ref)" }
            return liftType?.displayName ?? "Lift"
        case .run:
            if let name, !name.isEmpty { return name }
            if let ref, !ref.isEmpty { return "Run \(ref)" }
            if let difficulty { return "Unnamed \(difficulty.colorName) run" }
            return "Unmarked run"
        case .link:
            return "Connection"
        case .bus:
            if let name, !name.isEmpty { return name }
            return "Ski bus"
        }
    }

    public var isNamed: Bool { (name?.isEmpty == false) || (ref?.isEmpty == false) }
}

extension SkiEdge: Hashable {
    public static func == (lhs: SkiEdge, rhs: SkiEdge) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A user-downloadable offline map area, precomputed by the data pipeline.
public struct OfflineRegion: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let bbox: [Double]
    public let minZoom: Double
    public let maxZoom: Double
    public let tileCount: Int
    public let estimatedBytes: Int

    public var bounds: BoundingBox? { BoundingBox(wsen: bbox) }
}

public enum SkiDataError: Error, Equatable, LocalizedError {
    case unsupportedSchema(Int)
    case invalidEdge(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let v): "The ski data file uses schema \(v), which this app version can't read."
        case .invalidEdge(let id): "The ski data file contains an invalid entry (\(id))."
        }
    }
}

/// The routable network of lifts and runs, loaded from the bundled dataset.
public final class SkiNetwork: Sendable {
    public static let supportedSchema = 2

    public let dataVersion: String
    public let generatedAt: String
    public let attribution: String
    public let bounds: BoundingBox?
    public let nodes: [Int64: Coordinate]
    public let edges: [SkiEdge]
    public let regions: [OfflineRegion]
    /// Ready-made tours shipped with the data.
    public let tours: [Tour]
    /// Villages, passes and huts to search for (only those reached at a node of this network).
    public let places: [Place]

    private let indexByID: [String: Int]
    private let outgoingByNode: [Int64: [Int]]
    private let placeByID: [String: Place]
    private let landmarkByNode: [Int64: Place]

    public init(
        nodes: [Int64: Coordinate], edges: [SkiEdge], regions: [OfflineRegion] = [], tours: [Tour] = [],
        places: [Place] = [],
        dataVersion: String = "dev", generatedAt: String = "", attribution: String = "", bounds: BoundingBox? = nil
    ) {
        self.nodes = nodes
        self.edges = edges
        self.regions = regions
        self.tours = tours
        let reachable = places.filter { nodes[$0.node] != nil }
        self.places = reachable
        var placeByID: [String: Place] = [:]
        var landmarks: [Int64: Place] = [:]
        for p in reachable {
            placeByID[p.id] = p
            // Huts win over passes when both are reached at the same point; villages never name a stop.
            guard p.kind != .village else { continue }
            if let current = landmarks[p.node], !(current.kind == .pass && p.kind == .hut) { continue }
            landmarks[p.node] = p
        }
        self.placeByID = placeByID
        self.landmarkByNode = landmarks
        self.dataVersion = dataVersion
        self.generatedAt = generatedAt
        self.attribution = attribution
        self.bounds = bounds ?? BoundingBox(covering: Array(nodes.values))
        var byID: [String: Int] = [:]
        var outgoing: [Int64: [Int]] = [:]
        for (i, e) in edges.enumerated() {
            byID[e.id] = i
            outgoing[e.from, default: []].append(i)
        }
        self.indexByID = byID
        self.outgoingByNode = outgoing
    }

    public func edgeIndex(id: String) -> Int? { indexByID[id] }

    public func edge(id: String) -> SkiEdge? { indexByID[id].map { edges[$0] } }

    public func outgoingEdges(from node: Int64) -> [Int] { outgoingByNode[node] ?? [] }

    public func place(id: String) -> Place? { placeByID[id] }

    /// The hut or pass reached at a node, which names a stop there. Villages don't: their lift does.
    public func landmark(at node: Int64) -> Place? { landmarkByNode[node] }

    public var lifts: [SkiEdge] { edges.filter { $0.kind == .lift } }

    /// Closest graph node to a coordinate (linear scan; ~20k nodes is fast enough on a phone).
    public func nearestNode(to c: Coordinate, within maxDistance: Double = 400) -> (id: Int64, distance: Double)? {
        var best: (id: Int64, distance: Double)?
        for (id, coord) in nodes {
            // Cheap reject before the trig-heavy distance.
            if abs(coord.latitude - c.latitude) > 0.01 || abs(coord.longitude - c.longitude) > 0.015 { continue }
            let d = Geo.distance(c, coord)
            if d <= maxDistance, d < (best?.distance ?? .infinity) || (d == best?.distance && id < (best?.id ?? .max)) {
                best = (id, d)
            }
        }
        return best
    }

    /// Closest lift or run to a coordinate, e.g. for map taps.
    public func nearestEdge(
        to c: Coordinate, within maxDistance: Double, kinds: Set<EdgeKind> = [.lift, .run]
    ) -> (index: Int, projection: Geo.Projection)? {
        var best: (index: Int, projection: Geo.Projection)?
        for (i, e) in edges.enumerated() where kinds.contains(e.kind) && !e.isDescent {  // ride-down twins share the line
            guard let p = Geo.project(c, onto: e.geometry), p.distance <= maxDistance else { continue }
            if p.distance < (best?.projection.distance ?? .infinity) { best = (i, p) }
        }
        return best
    }

    // MARK: Loading

    public static func load(from url: URL) throws -> SkiNetwork {
        try decode(Data(contentsOf: url))
    }

    public static func decode(_ data: Data) throws -> SkiNetwork {
        let dto = try JSONDecoder().decode(DatasetDTO.self, from: data)
        guard dto.schema == supportedSchema else { throw SkiDataError.unsupportedSchema(dto.schema) }
        var nodes: [Int64: Coordinate] = [:]
        nodes.reserveCapacity(dto.nodes.count)
        for n in dto.nodes {
            nodes[n.id] = Coordinate(latitude: n.lat, longitude: n.lon)
        }
        var edges: [SkiEdge] = []
        edges.reserveCapacity(dto.edges.count)
        for e in dto.edges {
            guard let kind = EdgeKind(rawValue: e.kind), e.geometry.count >= 2,
                  e.geometry.allSatisfy({ $0.count >= 2 }) else {
                throw SkiDataError.invalidEdge(e.id)
            }
            edges.append(SkiEdge(
                id: e.id,
                kind: kind,
                from: e.from,
                to: e.to,
                name: e.name,
                ref: e.ref,
                difficulty: e.difficulty.flatMap(Difficulty.init(rawValue:)),
                liftType: e.liftType.flatMap(LiftType.init(rawValue:)),
                lengthM: e.lengthM,
                durationS: e.durationS,
                area: e.area,
                osmId: e.osmId,
                isDescent: e.descent ?? false,
                intervalS: e.intervalS,
                note: e.note,
                fromStop: e.fromStop,
                toStop: e.toStop,
                geometry: e.geometry.map { Coordinate(latitude: $0[1], longitude: $0[0]) }
            ))
        }
        return SkiNetwork(
            nodes: nodes,
            edges: edges,
            regions: dto.regions,
            tours: dto.tours?.compactMap(\.value) ?? [],
            places: dto.places?.compactMap(\.value) ?? [],
            dataVersion: dto.dataVersion,
            generatedAt: dto.generatedAt,
            attribution: dto.attribution,
            bounds: BoundingBox(wsen: dto.bbox)
        )
    }
}

// MARK: - Search

public struct SearchResult: Identifiable, Hashable, Sendable {
    public var id: String { "\(kind.rawValue)|\(title)|\(area ?? "")" }
    public let kind: EdgeKind
    public let title: String
    public let subtitle: String
    public let area: String?
    public let difficulty: Difficulty?
    public let liftType: LiftType?
    /// All edges sharing this name in this area (a named run is often split into segments).
    public let edgeIDs: [String]
    /// The longest edge of the group: a good default waypoint.
    public let primaryEdgeID: String
}

extension SkiNetwork {
    /// Case- and accent-insensitive search over lift and run names/refs, grouped per feature.
    /// `searchAll` adds villages, passes and huts.
    public func search(_ query: String, limit: Int = 40) -> [SearchResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return scoredFeatures(q).prefix(limit).map { $0.result }
    }

    /// Every matching lift and run with its match score, best first.
    func scoredFeatures(_ q: String) -> [(score: Int, result: SearchResult)] {
        struct Group {
            var edges: [SkiEdge]
            var score: Int
        }
        var groups: [String: Group] = [:]
        var order: [String] = []
        for e in edges where e.kind != .link && e.kind != .bus && !e.isDescent && e.isNamed {
            let title = e.displayName
            let score = Self.matchScore(q, in: [[title], [e.ref ?? ""], [e.area ?? ""]])
            guard score != Int.max else { continue }
            let key = "\(e.kind.rawValue)|\(title)|\(e.area ?? "")"
            if groups[key] == nil {
                groups[key] = Group(edges: [e], score: score)
                order.append(key)
            } else {
                groups[key]?.edges.append(e)
            }
        }

        let sortedKeys = order.sorted { a, b in
            let ga = groups[a]!, gb = groups[b]!
            if ga.score != gb.score { return ga.score < gb.score }
            return ga.edges[0].displayName.localizedStandardCompare(gb.edges[0].displayName) == .orderedAscending
        }
        return sortedKeys.compactMap { key -> (score: Int, result: SearchResult)? in
            guard let g = groups[key], let primary = g.edges.max(by: { $0.lengthM < $1.lengthM }) else { return nil }
            let total = g.edges.reduce(0) { $0 + $1.lengthM }
            let difficulty = g.edges.compactMap(\.difficulty).max()
            var parts: [String] = []
            switch primary.kind {
            case .lift: parts.append(primary.liftType?.displayName ?? "Lift")
            case .run: parts.append(difficulty.map { $0.colorName.capitalized } ?? "Run")
            case .link, .bus: break
            }
            parts.append(RouteFormatting.distance(total))
            if let area = primary.area { parts.append(area) }
            return (g.score, SearchResult(
                kind: primary.kind,
                title: primary.displayName,
                subtitle: parts.joined(separator: " · "),
                area: primary.area,
                difficulty: difficulty,
                liftType: primary.liftType,
                edgeIDs: g.edges.map(\.id),
                primaryEdgeID: primary.id
            ))
        }
    }
}

// MARK: - Wire format (schema 2, written by tools/skidata/skidata/export.py)

private struct DatasetDTO: Decodable {
    let schema: Int
    let dataVersion: String
    let generatedAt: String
    let attribution: String
    let bbox: [Double]
    let nodes: [NodeDTO]
    let edges: [EdgeDTO]
    let regions: [OfflineRegion]
    /// Optional: a tour that doesn't decode is left out rather than failing the whole dataset.
    let tours: [Lossy<Tour>]?
    /// Optional too: villages, passes and huts (a place that doesn't decode is skipped).
    let places: [Lossy<Place>]?
}

private struct Lossy<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

private struct NodeDTO: Decodable {
    let id: Int64
    let lon: Double
    let lat: Double
}

private struct EdgeDTO: Decodable {
    let id: String
    let kind: String
    let from: Int64
    let to: Int64
    let name: String?
    let ref: String?
    let difficulty: String?
    let liftType: String?
    let lengthM: Double
    let durationS: Double?
    let area: String?
    let osmId: Int64?
    let descent: Bool?
    let intervalS: Double?
    let note: String?
    let fromStop: String?
    let toStop: String?
    let geometry: [[Double]]
}
