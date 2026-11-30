import Foundation

/// One line of the followable route list: "Ride Ciampinoi", "Ski Saslong (black)", "Walk 120 m".
public struct RouteStep: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case lift, run, transfer, bus
    }

    public let id: Int
    public let kind: Kind
    public let title: String
    public let instruction: String
    public let detail: String
    public let difficulty: Difficulty?
    public let liftType: LiftType?
    public let area: String?
    public let edgeIDs: [String]
    public let lengthM: Double
    public let seconds: Double
    public let geometry: [Coordinate]

    public var start: Coordinate? { geometry.first }
    public var end: Coordinate? { geometry.last }

    public init(
        id: Int, kind: Kind, title: String, instruction: String, detail: String,
        difficulty: Difficulty? = nil, liftType: LiftType? = nil, area: String? = nil,
        edgeIDs: [String], lengthM: Double, seconds: Double, geometry: [Coordinate]
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.instruction = instruction
        self.detail = detail
        self.difficulty = difficulty
        self.liftType = liftType
        self.area = area
        self.edgeIDs = edgeIDs
        self.lengthM = lengthM
        self.seconds = seconds
        self.geometry = geometry
    }
}

/// Collapses a raw edge path into human-sized steps:
/// * every lift is its own step;
/// * consecutive segments of the same run (same name/ref, or all unnamed) become one step;
/// * short links (< 60 m) are folded into the following step, longer ones become "Walk" steps.
public enum RouteStepBuilder {
    public static let absorbLinksShorterThanM = 60.0

    private struct Draft {
        var kind: RouteStep.Kind
        var key: String?
        var edges: [SkiEdge] = []
        var seconds = 0.0
        var lengthM = 0.0
        var geometry: [Coordinate] = []

        mutating func add(_ edge: SkiEdge, seconds s: Double) {
            edges.append(edge)
            seconds += s
            lengthM += edge.lengthM
            if let last = geometry.last, last == edge.geometry.first {
                geometry.append(contentsOf: edge.geometry.dropFirst())
            } else {
                geometry.append(contentsOf: edge.geometry)
            }
        }

        var mainEdge: SkiEdge? {
            switch kind {
            case .lift: edges.first(where: { $0.kind == .lift })
            case .run: edges.first(where: { $0.kind == .run })
            case .bus: edges.first(where: { $0.kind == .bus })
            case .transfer: edges.first
            }
        }
    }

    private static func runKey(_ e: SkiEdge) -> String {
        if let name = e.name, !name.isEmpty { return "n:\(name)" }
        if let ref = e.ref, !ref.isEmpty { return "r:\(ref)" }
        return "unnamed"
    }

    public static func steps(for edgeIndices: [Int], in network: SkiNetwork, ability: SkiAbility = .average) -> [RouteStep] {
        let lenient = RoutePreferences.lenient(ability: ability)
        var drafts: [Draft] = []
        var carried: [(SkiEdge, Double)] = []

        for ei in edgeIndices {
            let edge = network.edges[ei]
            let secs = CostModel.seconds(for: edge, preferences: lenient) ?? 0
            if edge.kind == .link, edge.lengthM < absorbLinksShorterThanM {
                carried.append((edge, secs))
                continue
            }
            let kind: RouteStep.Kind = switch edge.kind {
            case .lift: .lift
            case .run: .run
            case .link: .transfer
            case .bus: .bus
            }
            let key: String? = kind == .run ? runKey(edge) : (kind == .transfer ? "walk" : nil)
            if kind != .lift, kind != .bus, let lastIndex = drafts.indices.last,
               drafts[lastIndex].kind == kind, drafts[lastIndex].key == key {
                for (e, s) in carried { drafts[lastIndex].add(e, seconds: s) }
                drafts[lastIndex].add(edge, seconds: secs)
            } else {
                var draft = Draft(kind: kind, key: key)
                for (e, s) in carried { draft.add(e, seconds: s) }
                draft.add(edge, seconds: secs)
                drafts.append(draft)
            }
            carried.removeAll()
        }
        if !carried.isEmpty {
            if let lastIndex = drafts.indices.last {
                for (e, s) in carried { drafts[lastIndex].add(e, seconds: s) }
            } else {
                var draft = Draft(kind: .transfer, key: "walk")
                for (e, s) in carried { draft.add(e, seconds: s) }
                drafts.append(draft)
            }
        }

        let titles = drafts.map(baseTitle)
        return drafts.enumerated().map { i, d in
            let next: String? = i + 1 < drafts.count ? titles[i + 1] : nil
            return makeStep(index: i, draft: d, title: titles[i], nextTitle: next)
        }
    }

    private static func baseTitle(_ d: Draft) -> String {
        switch d.kind {
        case .lift, .run, .bus: d.mainEdge?.displayName ?? "Step"
        case .transfer: "Walk"
        }
    }

    private static func makeStep(index: Int, draft d: Draft, title: String, nextTitle: String?) -> RouteStep {
        let main = d.mainEdge
        switch d.kind {
        case .lift:
            let type = main?.liftType
            let typeName = type?.displayName ?? "Lift"
            let down = main?.isDescent == true ? " down" : ""
            let rideTitle = (main?.name?.isEmpty == false) ? "\(title)\(down) (\(typeName.lowercased()))" : "\(title)\(down)"
            return RouteStep(
                id: index, kind: .lift, title: title,
                instruction: "Ride \(rideTitle)",
                detail: "\(typeName) · \(RouteFormatting.duration(d.seconds))",
                liftType: type, area: main?.area,
                edgeIDs: d.edges.map(\.id), lengthM: d.lengthM, seconds: d.seconds, geometry: d.geometry
            )
        case .run:
            let difficulty = d.edges.compactMap(\.difficulty).max()
            let color = difficulty?.colorName.capitalized ?? "Unmarked"
            let named = main?.isNamed == true
            let instruction = named ? "Ski \(title) (\(color.lowercased()))" : "Ski the \(color.lowercased()) run"
            return RouteStep(
                id: index, kind: .run, title: title,
                instruction: instruction,
                detail: "\(color) · \(RouteFormatting.distance(d.lengthM)) · \(RouteFormatting.duration(d.seconds))",
                difficulty: difficulty, area: main?.area,
                edgeIDs: d.edges.map(\.id), lengthM: d.lengthM, seconds: d.seconds, geometry: d.geometry
            )
        case .bus:
            // Typical times from the curated timetable: always tell people to check it.
            var parts: [String] = []
            if let from = main?.fromStop, !from.isEmpty { parts.append("From \(from)") }
            parts.append("\(RouteFormatting.duration(main?.durationS ?? 0)) ride")
            if let interval = main?.intervalS, interval > 0 { parts.append("about every \(RouteFormatting.duration(interval))") }
            if let note = main?.note, !note.isEmpty { parts.append(note) }
            parts.append("check the timetable")
            var instruction = "Take \(title)"
            if let to = main?.toStop, !to.isEmpty { instruction += " to \(to)" }
            return RouteStep(
                id: index, kind: .bus, title: title,
                instruction: instruction,
                detail: parts.joined(separator: " · "),
                edgeIDs: d.edges.map(\.id), lengthM: d.lengthM, seconds: d.seconds, geometry: d.geometry
            )
        case .transfer:
            let distance = RouteFormatting.distance(d.lengthM)
            let stepTitle = nextTitle.map { "Walk to \($0)" } ?? "Walk"
            let instruction = nextTitle.map { "Walk or skate \(distance) to \($0)" } ?? "Walk or skate \(distance)"
            return RouteStep(
                id: index, kind: .transfer, title: stepTitle,
                instruction: instruction,
                detail: "\(distance) · \(RouteFormatting.duration(d.seconds))",
                edgeIDs: d.edges.map(\.id), lengthM: d.lengthM, seconds: d.seconds, geometry: d.geometry
            )
        }
    }
}

public enum RouteFormatting {
    /// "45 s", "6 min", "1 h 05 min"
    public static func duration(_ seconds: Double) -> String {
        let s = max(0, seconds)
        if s < 60 { return "\(Int(s.rounded())) s" }
        let minutes = Int((s / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) h" : String(format: "%d h %02d min", h, m)
    }

    /// "80 m", "2.4 km"
    public static func distance(_ meters: Double) -> String {
        if meters < 950 { return "\(Int((meters / 10).rounded()) * 10) m" }
        return String(format: "%.1f km", meters / 1000)
    }

    /// Plain-text route list, e.g. to share via Messages.
    public static func shareText(name: String, steps: [RouteStep], totalSeconds: Double) -> String {
        var lines = ["\(name) — \(duration(totalSeconds))"]
        for (i, step) in steps.enumerated() {
            lines.append("\(i + 1). \(step.instruction) — \(step.detail)")
        }
        lines.append("Planned with Dolo Routes · Data © OpenStreetMap contributors")
        return lines.joined(separator: "\n")
    }
}
