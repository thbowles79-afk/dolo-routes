import CoreLocation
import Foundation
import Observation
import SkiCore
import UserNotifications

/// Live state of following a route: wraps the pure GuidanceEngine and talks to the system.
@Observable
final class FollowSession {
    let request: FollowRequest
    private(set) var engine: GuidanceEngine
    /// Bumped on every step change; drives haptics.
    private(set) var stepChangeCount = 0
    var isAppActive = true

    @ObservationIgnored var notifySteps: Bool

    init(request: FollowRequest, notifySteps: Bool) {
        self.request = request
        self.engine = GuidanceEngine(steps: request.steps)
        self.notifySteps = notifySteps
    }

    var state: GuidanceState { engine.state }
    var steps: [RouteStep] { engine.steps }
    var current: RouteStep? { engine.currentStep }
    var next: RouteStep? { engine.nextStep }

    func handle(_ location: CLLocation) {
        let events = engine.update(
            location: Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude),
            horizontalAccuracy: location.horizontalAccuracy,
            timestamp: location.timestamp
        )
        process(events)
    }

    func nextStep() { process(engine.advanceManually()) }

    func previousStep() {
        engine.goBack()
        stepChangeCount += 1
    }

    private func process(_ events: [GuidanceEvent]) {
        for event in events {
            switch event {
            case .advanced:
                stepChangeCount += 1
                if let step = engine.currentStep { notify(title: "Next: \(step.title)", body: step.instruction) }
            case .finished:
                stepChangeCount += 1
                notify(title: "Route complete", body: "You've finished \(request.name). Enjoy the après!")
            case .offRoute:
                notify(title: "Off route", body: "You seem to have left \(request.name). Open the app to see the way back.")
            case .backOnRoute:
                break
            }
        }
    }

    /// Only when the app is in the background: in the foreground the screen shows the change.
    private func notify(title: String, body: String) {
        guard notifySteps, !isAppActive else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.interruptionLevel = .active
        let request = UNNotificationRequest(identifier: "dolo-step", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    static func requestNotificationPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }
}
