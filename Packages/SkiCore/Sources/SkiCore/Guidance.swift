import Foundation

public struct GuidanceConfig: Sendable, Equatable {
    /// Within this distance of a step's end you have "arrived".
    public var arrivalRadiusM: Double = 35
    /// Ski bus steps: the stop can be a short walk from the lift station the step ends at.
    public var busArrivalRadiusM: Double = 150
    /// Within this distance of a later step's line you are considered on it.
    public var matchRadiusM: Double = 40
    /// Farther than this from every nearby step for a while → off route.
    public var offRouteDistanceM: Double = 120
    public var offRouteMinFixes: Int = 3
    public var offRouteMinSeconds: TimeInterval = 20
    /// Fixes with worse accuracy are ignored (GPS in a gondola can be poor).
    public var maxHorizontalAccuracyM: Double = 100
    /// GPS accuracy is added to the radii, capped at this value.
    public var maxAccuracyBonusM: Double = 40
    /// How many steps ahead we look for skipped or short steps.
    public var lookAhead: Int = 2

    public init() {}
}

public enum GuidanceEvent: Equatable, Sendable {
    case advanced(from: Int, to: Int)
    case offRoute
    case backOnRoute
    case finished
}

public struct GuidanceState: Equatable, Sendable {
    public var currentStepIndex: Int = 0
    /// 0...1 progress along the current step.
    public var progressInStep: Double = 0
    /// Meters from the nearest considered step, nil before the first fix.
    public var distanceFromRoute: Double?
    public var isOffRoute = false
    public var isFinished = false
    public var remainingSeconds: Double = 0
}

/// Turns location fixes into "which step am I on". Pure value type: no CoreLocation, fully testable.
///
/// Heuristics, tuned for ski areas where runs often run parallel to the lift you're on:
/// * advance when you reach the end of the current step (after having made progress on it), or
/// * when you are clearly on a later step: close to it, beyond its first bit, and either near the
///   end of the current step or clearly farther from the current step than from the later one.
/// * on a ski bus step the line between stops is schematic: no off-route warnings, wider arrival radius.
public struct GuidanceEngine: Sendable {
    public let steps: [RouteStep]
    public let config: GuidanceConfig
    public private(set) var state = GuidanceState()

    private let stepLengths: [Double]
    private var previousAlong: [Int: Double] = [:]
    private var offRouteFixes = 0
    private var offRouteSince: Date?

    public init(steps: [RouteStep], config: GuidanceConfig = GuidanceConfig(), startAt index: Int = 0) {
        self.steps = steps
        self.config = config
        self.stepLengths = steps.map { Geo.length(of: $0.geometry) }
        state.currentStepIndex = min(max(0, index), max(0, steps.count - 1))
        state.isFinished = steps.isEmpty
        recomputeRemaining()
    }

    public var currentStep: RouteStep? { steps.indices.contains(state.currentStepIndex) ? steps[state.currentStepIndex] : nil }

    public var nextStep: RouteStep? {
        let i = state.currentStepIndex + 1
        return steps.indices.contains(i) ? steps[i] : nil
    }

    @discardableResult
    public mutating func update(location: Coordinate, horizontalAccuracy: Double, timestamp: Date) -> [GuidanceEvent] {
        guard !state.isFinished, !steps.isEmpty else { return [] }
        guard horizontalAccuracy >= 0, horizontalAccuracy <= config.maxHorizontalAccuracyM else { return [] }
        let bonus = min(horizontalAccuracy, config.maxAccuracyBonusM)
        var events: [GuidanceEvent] = []

        let cur = state.currentStepIndex
        let last = min(steps.count - 1, cur + config.lookAhead)
        var projections: [Int: Geo.Projection] = [:]
        for j in max(0, cur - 1)...last {
            if let p = Geo.project(location, onto: steps[j].geometry) { projections[j] = p }
        }

        // 1) Where should we be?
        var target = cur
        if let p = projections[cur], hasArrived(at: cur, projection: p, location: location, bonus: bonus) {
            target = cur + 1
        }
        if cur + 1 <= last {
            let curP = projections[cur]
            let remainingOnCurrent = curP.map { stepLengths[cur] - $0.along } ?? 0
            for j in (cur + 1)...last {
                guard let p = projections[j], p.distance <= config.matchRadiusM + bonus else { continue }
                let pastStart = p.fraction >= 0.1 || p.along >= 30
                // Riding a lift next to the run you'll ski later moves you *backwards* along that run;
                // only actually skiing it moves you forwards.
                let movingForward = previousAlong[j].map { p.along > $0 + 2 } ?? false
                guard pastStart, movingForward else { continue }
                let clearlyLeftCurrent = (curP?.distance ?? .infinity) > p.distance + 15
                let nearCurrentEnd = remainingOnCurrent <= 100
                if clearlyLeftCurrent || nearCurrentEnd { target = max(target, j) }
            }
        }

        if target > cur {
            if target >= steps.count {
                state.currentStepIndex = steps.count - 1
                state.progressInStep = 1
                state.isFinished = true
                events.append(.finished)
            } else {
                state.currentStepIndex = target
                events.append(.advanced(from: cur, to: target))
                if let p = Geo.project(location, onto: steps[target].geometry) { projections[target] = p }
            }
        }

        previousAlong = projections.mapValues(\.along)

        // 2) Progress and off-route detection.
        let now = state.currentStepIndex
        if !state.isFinished { state.progressInStep = projections[now]?.fraction ?? state.progressInStep }
        let nearest = projections.filter { $0.key >= now - 1 }.map { $0.value.distance }.min()
        state.distanceFromRoute = nearest
        // A bus follows the road, not the straight line between its stops: never "off route" on a bus.
        let onBus = steps[now].kind == .bus && !state.isFinished
        if let nearest, nearest > config.offRouteDistanceM + bonus, !onBus {
            offRouteFixes += 1
            if offRouteSince == nil { offRouteSince = timestamp }
            let duration = timestamp.timeIntervalSince(offRouteSince ?? timestamp)
            if !state.isOffRoute, offRouteFixes >= config.offRouteMinFixes, duration >= config.offRouteMinSeconds {
                state.isOffRoute = true
                events.append(.offRoute)
            }
        } else {
            offRouteFixes = 0
            offRouteSince = nil
            if state.isOffRoute {
                state.isOffRoute = false
                events.append(.backOnRoute)
            }
        }
        recomputeRemaining()
        return events
    }

    /// For when GPS is unreliable: tap "Next".
    @discardableResult
    public mutating func advanceManually() -> [GuidanceEvent] {
        guard !state.isFinished else { return [] }
        let cur = state.currentStepIndex
        if cur + 1 < steps.count {
            state.currentStepIndex = cur + 1
            state.progressInStep = 0
            recomputeRemaining()
            return [.advanced(from: cur, to: cur + 1)]
        }
        state.isFinished = true
        state.progressInStep = 1
        recomputeRemaining()
        return [.finished]
    }

    public mutating func goBack() {
        guard state.currentStepIndex > 0 else { return }
        state.currentStepIndex -= 1
        state.progressInStep = 0
        state.isFinished = false
        recomputeRemaining()
    }

    private func hasArrived(at index: Int, projection p: Geo.Projection, location: Coordinate, bonus: Double) -> Bool {
        let step = steps[index]
        guard let end = step.end else { return false }
        let radius = (step.kind == .bus ? config.busArrivalRadiusM : config.arrivalRadiusM) + bonus
        let closeToEnd = Geo.distance(location, end) <= radius
        let madeProgress = p.fraction >= 0.5 || step.lengthM <= 2 * radius
        return closeToEnd && madeProgress
    }

    private mutating func recomputeRemaining() {
        guard !steps.isEmpty else { state.remainingSeconds = 0; return }
        if state.isFinished { state.remainingSeconds = 0; return }
        let i = state.currentStepIndex
        let later = steps[(i + 1)...].reduce(0.0) { $0 + $1.seconds }
        state.remainingSeconds = later + steps[i].seconds * (1 - min(1, max(0, state.progressInStep)))
    }
}
