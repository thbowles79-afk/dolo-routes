import Foundation

/// A stop the route must visit. `.edge` stops must be ridden/skied ("take this lift"),
/// `.node` stops only need to be reached (e.g. "start where I'm standing").
public enum Waypoint: Hashable, Sendable {
    case node(Int64)
    case edge(String)
}

extension Waypoint: Codable {
    private enum CodingKeys: String, CodingKey { case node, edge }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let id = try c.decodeIfPresent(String.self, forKey: .edge) {
            self = .edge(id)
        } else {
            self = .node(try c.decode(Int64.self, forKey: .node))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .node(let id): try c.encode(id, forKey: .node)
        case .edge(let id): try c.encode(id, forKey: .edge)
        }
    }
}

public enum PlanningError: Error, Equatable, Sendable, LocalizedError {
    case notEnoughWaypoints
    case unknownWaypoint(String)
    /// No allowed connection into waypoint number `stop` (0-based index into the waypoints).
    case unreachable(stop: Int)

    public var errorDescription: String? {
        switch self {
        case .notEnoughWaypoints:
            "Pick a start and at least one more stop."
        case .unknownWaypoint:
            "One of the stops no longer exists in the ski data. Remove it and pick it again."
        case .unreachable(let stop):
            "No connection to stop \(stop + 1) with the current settings. Try allowing harder runs or drag lifts."
        }
    }
}

public struct PlannedRoute: Hashable, Sendable {
    public let waypoints: [Waypoint]
    public let preferences: RoutePreferences
    public let edgeIDs: [String]
    public let steps: [RouteStep]
    public let totalSeconds: Double

    public var liftCount: Int { steps.filter { $0.kind == .lift }.count }
    public var runCount: Int { steps.filter { $0.kind == .run }.count }
    public var skiDistanceM: Double { steps.filter { $0.kind == .run }.reduce(0) { $0 + $1.lengthM } }
    public var liftSeconds: Double { steps.filter { $0.kind == .lift }.reduce(0) { $0 + $1.seconds } }
    public var coordinates: [Coordinate] {
        var out: [Coordinate] = []
        for step in steps {
            out.append(contentsOf: out.last == step.geometry.first ? Array(step.geometry.dropFirst()) : step.geometry)
        }
        return out
    }
}

/// Fastest-route search (Dijkstra) over the ski network with user preferences.
public struct RoutePlanner: Sendable {
    public let network: SkiNetwork

    public init(network: SkiNetwork) {
        self.network = network
    }

    public func plan(waypoints: [Waypoint], preferences: RoutePreferences) -> Result<PlannedRoute, PlanningError> {
        guard waypoints.count >= 2 else { return .failure(.notEnoughWaypoints) }
        var route: [Int] = []
        var current: Int64?

        for (i, waypoint) in waypoints.enumerated() {
            switch waypoint {
            case .edge(let id):
                guard let ei = network.edgeIndex(id: id) else { return .failure(.unknownWaypoint(id)) }
                let edge = network.edges[ei]
                if let from = current {
                    guard let leg = shortestPath(from: from, to: edge.from, preferences: preferences) else {
                        return .failure(.unreachable(stop: i))
                    }
                    route += leg
                }
                route.append(ei)
                current = edge.to
            case .node(let node):
                guard network.nodes[node] != nil else { return .failure(.unknownWaypoint(String(node))) }
                if let from = current {
                    guard let leg = shortestPath(from: from, to: node, preferences: preferences) else {
                        return .failure(.unreachable(stop: i))
                    }
                    route += leg
                }
                current = node
            }
        }

        let lenient = RoutePreferences.lenient(ability: preferences.ability)
        let total = route.reduce(0.0) { $0 + (CostModel.seconds(for: network.edges[$1], preferences: lenient) ?? 0) }
        return .success(PlannedRoute(
            waypoints: waypoints,
            preferences: preferences,
            edgeIDs: route.map { network.edges[$0].id },
            steps: RouteStepBuilder.steps(for: route, in: network, ability: preferences.ability),
            totalSeconds: total
        ))
    }

    /// Edge indices of the fastest allowed path, `[]` if source == target, nil if unreachable.
    public func shortestPath(from source: Int64, to target: Int64, preferences: RoutePreferences) -> [Int]? {
        if source == target { return [] }
        var dist: [Int64: Double] = [source: 0]
        var prev: [Int64: Int] = [:]
        var heap = MinHeap()
        heap.push(cost: 0, node: source)

        while let top = heap.pop() {
            let v = top.node
            if v == target { break }
            if top.cost > (dist[v] ?? .infinity) { continue }
            for ei in network.outgoingEdges(from: v) {
                let edge = network.edges[ei]
                guard let c = CostModel.seconds(for: edge, preferences: preferences) else { continue }
                let candidate = top.cost + c
                if candidate < (dist[edge.to] ?? .infinity) {
                    dist[edge.to] = candidate
                    prev[edge.to] = ei
                    heap.push(cost: candidate, node: edge.to)
                }
            }
        }

        guard prev[target] != nil else { return nil }
        var path: [Int] = []
        var v = target
        while v != source {
            guard let ei = prev[v] else { return nil }
            path.append(ei)
            v = network.edges[ei].from
        }
        return Array(path.reversed())
    }
}

/// Binary min-heap ordered by (cost, node) — the same tie-break as Python's heapq.
struct MinHeap {
    private var items: [(cost: Double, node: Int64)] = []

    var isEmpty: Bool { items.isEmpty }

    mutating func push(cost: Double, node: Int64) {
        items.append((cost: cost, node: node))
        var i = items.count - 1
        while i > 0 {
            let parent = (i - 1) / 2
            guard less(i, parent) else { break }
            items.swapAt(i, parent)
            i = parent
        }
    }

    mutating func pop() -> (cost: Double, node: Int64)? {
        guard !items.isEmpty else { return nil }
        items.swapAt(0, items.count - 1)
        let top = items.removeLast()
        var i = 0
        while true {
            let l = 2 * i + 1, r = l + 1
            var smallest = i
            if l < items.count, less(l, smallest) { smallest = l }
            if r < items.count, less(r, smallest) { smallest = r }
            if smallest == i { break }
            items.swapAt(i, smallest)
            i = smallest
        }
        return top
    }

    private func less(_ a: Int, _ b: Int) -> Bool {
        items[a].cost < items[b].cost || (items[a].cost == items[b].cost && items[a].node < items[b].node)
    }
}
