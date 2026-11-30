import Foundation
import Observation
import SkiCore

enum AppTab: Hashable {
    case plan, routes, settings
}

/// What the follow screen needs; built from a fresh plan or a saved snapshot.
struct FollowRequest: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let steps: [RouteStep]
    let totalSeconds: Double
}

/// Request to move the map camera (new id = new request).
struct FocusRequest: Equatable {
    let id = UUID()
    let bounds: BoundingBox
}

@Observable
final class AppModel {
    enum LoadState {
        case loading
        case ready(SkiNetwork)
        case failed(String)
    }

    // MARK: State

    private(set) var loadState: LoadState = .loading
    var selectedTab: AppTab = .plan

    /// Ordered stops of the route being planned.
    var waypoints: [Waypoint] = [] { didSet { replan() } }
    var preferences: RoutePreferences {
        didSet {
            settings.defaultPreferences = preferences
            replan()
        }
    }
    private(set) var plannedRoute: PlannedRoute? = nil
    private(set) var planningError: PlanningError? = nil
    /// The lift or run, or the village, pass or hut, picked on the map or in search. One at a time.
    var selectedEdgeID: String? = nil {
        didSet { if selectedEdgeID != nil { selectedPlaceID = nil } }
    }
    var selectedPlaceID: String? = nil {
        didSet { if selectedPlaceID != nil { selectedEdgeID = nil } }
    }
    var focus: FocusRequest? = nil
    /// Set while a saved route is open in the planner, so saving updates it.
    private(set) var editingRouteID: UUID? = nil
    /// Name carried by an opened route link; the default name when saving it.
    private(set) var importedName: String? = nil

    private(set) var savedRoutes: [SavedRoute] = []
    var lastError: String? = nil

    var activeFollow: FollowRequest? = nil

    let settings: AppSettings
    let location = LocationService()
    private let store: RouteFileStore?

    var network: SkiNetwork? {
        if case .ready(let network) = loadState { return network }
        return nil
    }

    // MARK: Lifecycle

    init(settings: AppSettings = AppSettings()) {
        self.settings = settings
        self.preferences = settings.defaultPreferences
        self.store = try? RouteFileStore.appDefault()
        do {
            savedRoutes = try store?.load().sorted { $0.updatedAt > $1.updatedAt } ?? []
        } catch {
            lastError = "Couldn't read saved routes: \(error.localizedDescription)"
        }
    }

    func load() async {
        guard case .loading = loadState else { return }
        guard let url = Bundle.main.url(forResource: "dolomites", withExtension: "json")
            ?? Bundle.main.url(forResource: "dolomites", withExtension: "json", subdirectory: "SkiData") else {
            loadState = .failed("This build has no ski data. Run the “Refresh ski data” GitHub Action (or `make data`) and rebuild.")
            return
        }
        do {
            let network = try await Task.detached(priority: .userInitiated) {
                try SkiNetwork.load(from: url)
            }.value
            loadState = .ready(network)
            if let bounds = network.bounds { focus = FocusRequest(bounds: bounds) }
            replan()
        } catch {
            loadState = .failed(error.localizedDescription)
        }
    }

    // MARK: Planning

    private func replan() {
        guard let network, waypoints.count >= 2 else {
            plannedRoute = nil
            planningError = nil
            return
        }
        switch RoutePlanner(network: network).plan(waypoints: waypoints, preferences: preferences) {
        case .success(let route):
            plannedRoute = route
            planningError = nil
        case .failure(let error):
            plannedRoute = nil
            planningError = error
        }
    }

    func setStart(_ waypoint: Waypoint) {
        if waypoints.isEmpty { waypoints = [waypoint] } else { waypoints[0] = waypoint }
    }

    func addStop(_ waypoint: Waypoint) {
        waypoints.append(waypoint)
    }

    /// Adds a final stop at the start of the first lift/run: a loop.
    func returnToStart() {
        guard let network, let first = waypoints.first else { return }
        switch first {
        case .node: waypoints.append(first)
        case .edge(let id):
            if let edge = network.edge(id: id) { waypoints.append(.node(edge.from)) }
        }
    }

    func removeStops(at offsets: IndexSet) { waypoints.remove(atOffsets: offsets) }

    func moveStops(from source: IndexSet, to destination: Int) { waypoints.move(fromOffsets: source, toOffset: destination) }

    func toggleAvoid(_ edgeID: String) {
        if preferences.avoidedEdgeIDs.contains(edgeID) {
            preferences.avoidedEdgeIDs.remove(edgeID)
        } else {
            preferences.avoidedEdgeIDs.insert(edgeID)
        }
    }

    func clearPlan() {
        waypoints = []
        selectedEdgeID = nil
        selectedPlaceID = nil
        editingRouteID = nil
        importedName = nil
        preferences.avoidedEdgeIDs = []
    }

    func startFromCurrentLocation() async {
        guard let network else { return }
        guard let here = await location.currentLocation() else {
            lastError = "Couldn't get your location. Check Settings › Privacy › Location Services."
            return
        }
        let coordinate = Coordinate(latitude: here.coordinate.latitude, longitude: here.coordinate.longitude)
        guard let nearest = network.nearestNode(to: coordinate, within: 500) else {
            lastError = "You're not near a lift or run in the Dolomites ski network."
            return
        }
        setStart(.node(nearest.id))
    }

    func title(for waypoint: Waypoint) -> String {
        guard let network else { return "Stop" }
        switch waypoint {
        case .edge(let id):
            return network.edge(id: id)?.displayName ?? "Unknown stop"
        case .node(let id):
            if let landmark = network.landmark(at: id) { return landmark.name }
            let starting = network.outgoingEdges(from: id).map { network.edges[$0] }
            if let named = starting.first(where: { $0.kind != .link && $0.kind != .bus && $0.isNamed }) {
                return "At \(named.displayName)"
            }
            return "Map point"
        }
    }

    func coordinate(for waypoint: Waypoint) -> Coordinate? {
        guard let network else { return nil }
        switch waypoint {
        case .edge(let id): return network.edge(id: id)?.geometry.first
        case .node(let id): return network.nodes[id]
        }
    }

    func focus(onEdges ids: [String]) {
        guard let network else { return }
        let coords = ids.compactMap { network.edge(id: $0) }.flatMap(\.geometry)
        if let bounds = BoundingBox(covering: coords) { focus = FocusRequest(bounds: bounds) }
    }

    /// Shows a place with the lifts around it (at least ~1.5 km across), including where the route reaches it.
    func focus(on place: Place) {
        let reached = network?.nodes[place.node] ?? place.coordinate
        let points = [place.coordinate, reached]
        guard let box = BoundingBox(covering: points) else { return }
        focus = FocusRequest(bounds: BoundingBox(
            southWest: Coordinate(latitude: box.southWest.latitude - 0.006, longitude: box.southWest.longitude - 0.01),
            northEast: Coordinate(latitude: box.northEast.latitude + 0.006, longitude: box.northEast.longitude + 0.01)
        ))
    }

    // MARK: Saved routes

    var isEditingSavedRoute: Bool { editingRouteID != nil }

    var editingRouteName: String? {
        savedRoutes.first { $0.id == editingRouteID }?.name
    }

    func saveCurrentRoute(named name: String) {
        guard let route = plannedRoute, let network else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? defaultRouteName() : trimmed
        if let id = editingRouteID, let index = savedRoutes.firstIndex(where: { $0.id == id }) {
            var updated = SavedRoute(name: finalName, route: route, dataVersion: network.dataVersion)
            updated.id = id
            updated.createdAt = savedRoutes[index].createdAt
            updated.notes = savedRoutes[index].notes
            savedRoutes[index] = updated
        } else {
            let saved = SavedRoute(name: finalName, route: route, dataVersion: network.dataVersion)
            savedRoutes.insert(saved, at: 0)
            editingRouteID = saved.id
        }
        persist()
    }

    func defaultRouteName() -> String {
        if let importedName, !importedName.isEmpty { return importedName }
        guard let first = waypoints.first else { return "My route" }
        return "From \(title(for: first).replacingOccurrences(of: "At ", with: ""))"
    }

    func rename(_ route: SavedRoute, to name: String) {
        guard let index = savedRoutes.firstIndex(where: { $0.id == route.id }) else { return }
        savedRoutes[index].name = name
        savedRoutes[index].updatedAt = Date()
        persist()
    }

    func delete(_ ids: Set<UUID>) {
        savedRoutes.removeAll { ids.contains($0.id) }
        if let editingRouteID, ids.contains(editingRouteID) { self.editingRouteID = nil }
        persist()
    }

    /// Loads a ready-made tour as a new, editable route, raising the limits to what the tour needs.
    func loadTour(_ tour: Tour) {
        preferences = preferences.applying(tour)
        waypoints = tour.waypoints
        editingRouteID = nil
        importedName = tour.name
        selectedEdgeID = nil
        selectedPlaceID = nil
        if let coords = plannedRoute?.coordinates, let bounds = BoundingBox(covering: coords) {
            focus = FocusRequest(bounds: bounds)
        }
    }

    /// Opens a saved route in the planner (re-plans with the current ski data).
    func edit(_ route: SavedRoute) {
        preferences = route.preferences
        waypoints = route.waypoints
        editingRouteID = route.id
        selectedTab = .plan
        if let coords = plannedRoute?.coordinates, let bounds = BoundingBox(covering: coords) {
            focus = FocusRequest(bounds: bounds)
        }
    }

    private func persist() {
        do {
            try store?.save(savedRoutes)
        } catch {
            lastError = "Couldn't save routes: \(error.localizedDescription)"
        }
    }

    // MARK: Route links (shared with the web planner)

    /// Where the web planner is hosted, from the WEB_PLANNER_URL build setting (optional).
    var webPlannerURL: URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "DoloWebPlannerURL") as? String,
              value.hasPrefix("http"), let url = URL(string: value) else { return nil }
        return url
    }

    /// A link that opens the route in the web planner (anyone) or, without a planner URL, in this app.
    func shareURL(for link: RouteLink) -> URL? {
        if let base = webPlannerURL { return try? link.webURL(base: base) }
        return try? link.appURL()
    }

    func currentRouteLink() -> RouteLink? {
        guard let route = plannedRoute else { return nil }
        return RouteLink(route: route, name: editingRouteName ?? defaultRouteName(), dataVersion: network?.dataVersion)
    }

    /// Handles `doloroutes://route?r=…` and web planner links: opens the route in the planner.
    func openLink(_ url: URL) {
        guard let link = RouteLink(url: url) else {
            lastError = "This link doesn't contain a Dolo Routes route."
            return
        }
        preferences = link.preferences
        waypoints = link.waypoints
        editingRouteID = nil
        importedName = link.name
        selectedEdgeID = nil
        selectedTab = .plan
        if case .unknownWaypoint = planningError {
            lastError = "This route was planned with different ski data, so some stops are missing. Remove them and pick them again."
        }
        if let coords = plannedRoute?.coordinates, let bounds = BoundingBox(covering: coords) {
            focus = FocusRequest(bounds: bounds)
        }
    }

    // MARK: Following

    func follow(_ route: PlannedRoute, name: String) {
        activeFollow = FollowRequest(name: name, steps: route.steps, totalSeconds: route.totalSeconds)
    }

    func follow(_ saved: SavedRoute) {
        activeFollow = FollowRequest(name: saved.name, steps: saved.steps, totalSeconds: saved.totalSeconds)
    }
}
