import Foundation

public enum SkiAbility: String, Codable, Sendable, CaseIterable, Identifiable {
    case relaxed, average, sporty

    public var id: String { rawValue }

    /// Multiplier on piste speed.
    public var speedFactor: Double {
        switch self {
        case .relaxed: 0.7
        case .average: 1.0
        case .sporty: 1.3
        }
    }

    public var displayName: String {
        switch self {
        case .relaxed: "Relaxed"
        case .average: "Average"
        case .sporty: "Sporty"
        }
    }
}

/// Hardest piste the planner may use on its own (explicitly chosen stops are always allowed).
public enum DifficultyLimit: String, Codable, Sendable, CaseIterable, Identifiable {
    case easy, intermediate, advanced, expert

    public var id: String { rawValue }

    public var rank: Int {
        switch self {
        case .easy: 1
        case .intermediate: 2
        case .advanced: 3
        case .expert: 4
        }
    }

    public var displayName: String {
        switch self {
        case .easy: "Blue only"
        case .intermediate: "Up to red"
        case .advanced: "Up to black"
        case .expert: "Everything"
        }
    }
}

public struct RoutePreferences: Codable, Hashable, Sendable {
    public var maxDifficulty: DifficultyLimit
    public var ability: SkiAbility
    public var avoidDragLifts: Bool
    public var allowFreeride: Bool
    public var avoidedEdgeIDs: Set<String>
    /// Ski buses are only used when this is on. Off by default.
    public var useSkiBuses: Bool

    public init(
        maxDifficulty: DifficultyLimit = .advanced,
        ability: SkiAbility = .average,
        avoidDragLifts: Bool = false,
        allowFreeride: Bool = false,
        avoidedEdgeIDs: Set<String> = [],
        useSkiBuses: Bool = false
    ) {
        self.maxDifficulty = maxDifficulty
        self.ability = ability
        self.avoidDragLifts = avoidDragLifts
        self.allowFreeride = allowFreeride
        self.avoidedEdgeIDs = avoidedEdgeIDs
        self.useSkiBuses = useSkiBuses
    }

    /// No restrictions: used to time explicitly chosen edges and to build step durations.
    public static func lenient(ability: SkiAbility) -> RoutePreferences {
        RoutePreferences(maxDifficulty: .expert, ability: ability, allowFreeride: true, useSkiBuses: true)
    }

    private enum CodingKeys: String, CodingKey {
        case maxDifficulty, ability, avoidDragLifts, allowFreeride, avoidedEdgeIDs, useSkiBuses
    }

    // Tolerant decoding: missing keys fall back to defaults so old saved routes keep working.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            maxDifficulty: try c.decodeIfPresent(DifficultyLimit.self, forKey: .maxDifficulty) ?? .advanced,
            ability: try c.decodeIfPresent(SkiAbility.self, forKey: .ability) ?? .average,
            avoidDragLifts: try c.decodeIfPresent(Bool.self, forKey: .avoidDragLifts) ?? false,
            allowFreeride: try c.decodeIfPresent(Bool.self, forKey: .allowFreeride) ?? false,
            avoidedEdgeIDs: try c.decodeIfPresent(Set<String>.self, forKey: .avoidedEdgeIDs) ?? [],
            useSkiBuses: try c.decodeIfPresent(Bool.self, forKey: .useSkiBuses) ?? false
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(maxDifficulty, forKey: .maxDifficulty)
        try c.encode(ability, forKey: .ability)
        try c.encode(avoidDragLifts, forKey: .avoidDragLifts)
        try c.encode(allowFreeride, forKey: .allowFreeride)
        try c.encode(avoidedEdgeIDs.sorted(), forKey: .avoidedEdgeIDs)
        // Only written when on, so route links without ski buses read exactly as before buses existed.
        if useSkiBuses { try c.encode(true, forKey: .useSkiBuses) }
    }
}

/// Expected travel time per edge. Mirrors tools/skidata/skidata/routing.py exactly; the golden
/// route fixtures fail if the two drift apart.
public enum CostModel {
    static func liftSpeed(_ type: LiftType?) -> Double {
        switch type {
        case .cableCar: 10.0
        case .gondola: 5.5
        case .mixedLift: 5.0
        case .chairLift: 4.0
        case .dragLift, .tBar, .jBar, .platter: 3.0
        case .ropeTow: 2.0
        case .magicCarpet: 0.8
        case nil: 4.0
        }
    }

    /// Average queue + boarding time.
    static func liftWait(_ type: LiftType?) -> Double {
        switch type {
        case .cableCar: 300
        case .gondola, .mixedLift: 120
        case .chairLift: 90
        case .dragLift, .tBar, .jBar, .platter: 60
        case .ropeTow, .magicCarpet: 30
        case nil: 90
        }
    }

    static func runSpeed(_ d: Difficulty?) -> Double {
        switch d {
        case .novice: 6.0
        case .easy: 7.0
        case .intermediate: 6.5
        case .advanced: 5.5
        case .expert: 4.5
        case .freeride: 4.0
        case nil: 6.0
        }
    }

    /// Riding a gondola down is allowed but should only win when skiing isn't possible or is much slower.
    static let descentPenalty = 300.0
    static let walkSpeed = 1.2
    static let linkPenalty = 20.0
    /// Unknown difficulty is filtered like a red run: safer than assuming blue.
    static let unknownDifficultyRank = 2

    /// Seconds to traverse `edge`, or nil if the preferences forbid it.
    public static func seconds(for edge: SkiEdge, preferences p: RoutePreferences) -> Double? {
        if p.avoidedEdgeIDs.contains(edge.id) { return nil }
        switch edge.kind {
        case .lift:
            if p.avoidDragLifts, edge.liftType?.isDragLift == true { return nil }
            let ride: Double
            if let duration = edge.durationS, duration > 0 {
                ride = duration
            } else {
                ride = edge.lengthM / liftSpeed(edge.liftType)
            }
            return ride + liftWait(edge.liftType) + (edge.isDescent ? descentPenalty : 0)
        case .run:
            if edge.difficulty == .freeride {
                if !p.allowFreeride { return nil }
            } else if (edge.difficulty?.rank ?? unknownDifficultyRank) > p.maxDifficulty.rank {
                return nil
            }
            return edge.lengthM / (runSpeed(edge.difficulty) * p.ability.speedFactor)
        case .link:
            return edge.lengthM / walkSpeed + linkPenalty
        case .bus:
            guard p.useSkiBuses else { return nil }
            // Ride time plus the expected wait: half the time between buses.
            return (edge.durationS ?? 0) + (edge.intervalS ?? 0) / 2
        }
    }
}
