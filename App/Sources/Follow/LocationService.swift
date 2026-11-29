import CoreLocation
import Foundation
import Observation

/// Thin wrapper over the modern Core Location API (iOS 18: CLLocationUpdate + CLServiceSession).
@Observable
final class LocationService {
    private(set) var lastLocation: CLLocation? = nil
    private(set) var authorizationDenied = false
    private(set) var isRunning = false

    @ObservationIgnored private var updatesTask: Task<Void, Never>? = nil
    @ObservationIgnored private var serviceSession: CLServiceSession? = nil
    @ObservationIgnored private var backgroundSession: CLBackgroundActivitySession? = nil
    @ObservationIgnored private var handler: ((CLLocation) -> Void)? = nil

    /// Starts continuous updates. With `background`, updates continue while the phone is locked
    /// (shows the blue location indicator), which is what you want on a lift with the phone in a pocket.
    func start(background: Bool, onLocation: @escaping (CLLocation) -> Void) {
        stop()
        handler = onLocation
        isRunning = true
        serviceSession = CLServiceSession(authorization: .whenInUse)
        if background { backgroundSession = CLBackgroundActivitySession() }
        updatesTask = Task { [weak self] in
            do {
                for try await update in CLLocationUpdate.liveUpdates(.otherNavigation) {
                    guard let self, !Task.isCancelled else { return }
                    self.authorizationDenied = update.authorizationDenied || update.authorizationDeniedGlobally
                    if let location = update.location {
                        self.lastLocation = location
                        self.handler?(location)
                    }
                }
            } catch {
                // The stream ends on cancellation; nothing to recover.
            }
        }
    }

    func stop() {
        updatesTask?.cancel()
        updatesTask = nil
        backgroundSession?.invalidate()
        backgroundSession = nil
        serviceSession?.invalidate()
        serviceSession = nil
        handler = nil
        isRunning = false
    }

    /// One reasonably accurate fix (≤ 10 s), for "start at my location".
    func currentLocation(timeout: Duration = .seconds(10)) async -> CLLocation? {
        let session = CLServiceSession(authorization: .whenInUse)
        defer { session.invalidate() }
        let deadline = ContinuousClock.now + timeout
        do {
            for try await update in CLLocationUpdate.liveUpdates() {
                if update.authorizationDenied || update.authorizationDeniedGlobally { return nil }
                if let location = update.location, location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 100 {
                    return location
                }
                if ContinuousClock.now > deadline { return update.location }
            }
        } catch {
            return nil
        }
        return nil
    }
}
