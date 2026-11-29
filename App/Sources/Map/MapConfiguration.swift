import Foundation
@preconcurrency import MapLibre

enum MapConfiguration {
    /// Free OpenStreetMap vector tiles, no API key. Offline downloads must stay within
    /// OpenFreeMap's limits (≤ 3,000 tiles and ≤ 50 MB per user-initiated download).
    static let defaultStyleURL = URL(string: "https://tiles.openfreemap.org/styles/liberty")!

    struct StylePreset: Identifiable {
        let name: String
        let url: String
        var id: String { url }
    }

    static let stylePresets: [StylePreset] = [
        StylePreset(name: "Liberty (default)", url: "https://tiles.openfreemap.org/styles/liberty"),
        StylePreset(name: "Bright", url: "https://tiles.openfreemap.org/styles/bright"),
        StylePreset(name: "Positron (light)", url: "https://tiles.openfreemap.org/styles/positron"),
    ]

    /// Dolomites overview camera used before the data bounds are known.
    static let initialCenter = (latitude: 46.55, longitude: 11.85, zoom: 9.0)

    /// Fonts served by OpenFreeMap's glyph endpoint (used for our lift/run labels).
    static let labelFont = ["Noto Sans Regular"]

    static func configureNetworking() {
        let config = URLSessionConfiguration.default
        // Be a polite client: few parallel connections (OpenFreeMap allows ≤ 4 for offline downloads).
        // MapLibre already sends a User-Agent naming this app and its version.
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 30
        MLNNetworkConfiguration.sharedManager.sessionConfiguration = config
    }
}
