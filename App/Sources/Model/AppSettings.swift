import Foundation
import Observation
import SkiCore

/// User settings persisted in UserDefaults.
@Observable
final class AppSettings {
    private enum Key {
        static let mapStyleURL = "mapStyleURL"
        static let keepScreenAwake = "keepScreenAwake"
        static let notifySteps = "notifySteps"
        static let followInBackground = "followInBackground"
        static let preferences = "defaultPreferences"
    }

    @ObservationIgnored private let defaults: UserDefaults

    var mapStyleURL: String { didSet { defaults.set(mapStyleURL, forKey: Key.mapStyleURL) } }
    var keepScreenAwake: Bool { didSet { defaults.set(keepScreenAwake, forKey: Key.keepScreenAwake) } }
    var notifyStepChanges: Bool { didSet { defaults.set(notifyStepChanges, forKey: Key.notifySteps) } }
    var followInBackground: Bool { didSet { defaults.set(followInBackground, forKey: Key.followInBackground) } }
    var defaultPreferences: RoutePreferences {
        didSet {
            var stored = defaultPreferences
            stored.avoidedEdgeIDs = []  // avoidances are per route, not a global default
            defaults.set(try? JSONEncoder().encode(stored), forKey: Key.preferences)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mapStyleURL = defaults.string(forKey: Key.mapStyleURL) ?? MapConfiguration.defaultStyleURL.absoluteString
        keepScreenAwake = defaults.object(forKey: Key.keepScreenAwake) as? Bool ?? true
        notifyStepChanges = defaults.object(forKey: Key.notifySteps) as? Bool ?? true
        followInBackground = defaults.object(forKey: Key.followInBackground) as? Bool ?? true
        if let data = defaults.data(forKey: Key.preferences),
           let prefs = try? JSONDecoder().decode(RoutePreferences.self, from: data) {
            defaultPreferences = prefs
        } else {
            defaultPreferences = RoutePreferences(maxDifficulty: .intermediate)
        }
    }

    var styleURL: URL { URL(string: mapStyleURL) ?? MapConfiguration.defaultStyleURL }
}
