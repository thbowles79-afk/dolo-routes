import SwiftUI
import SkiCore

/// Map-first planner: tap lifts/runs to add stops, the app fills in the connections.
struct PlanView: View {
    @Environment(AppModel.self) private var model
    @State private var showSearch = false
    @State private var showPreferences = false
    @State private var showSteps = false
    @State private var showStops = false
    @State private var showSave = false
    @State private var saveName = ""
    @State private var locating = false

    var body: some View {
        ZStack(alignment: .bottom) {
            SkiMapView(
                network: model.network,
                styleURL: model.settings.styleURL,
                overlay: mapOverlay,
                onTapEdge: { id in
                    withAnimation(.snappy) { model.selectedEdgeID = id }
                },
                onTapPlace: { id in
                    withAnimation(.snappy) { model.selectedPlaceID = id }
                },
                onTapEmpty: { _ in
                    withAnimation(.snappy) {
                        model.selectedEdgeID = nil
                        model.selectedPlaceID = nil
                    }
                }
            )
            .ignoresSafeArea(edges: .top)

            VStack(spacing: 10) {
                if let id = model.selectedEdgeID, let edge = model.network?.edge(id: id) {
                    FeatureCard(edge: edge)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let id = model.selectedPlaceID, let place = model.network?.place(id: id) {
                    PlaceCard(place: place)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                RoutePanel(
                    showSteps: $showSteps, showStops: $showStops, showPreferences: $showPreferences,
                    onSave: {
                        saveName = model.editingRouteName ?? model.defaultRouteName()
                        showSave = true
                    }
                )
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .overlay(alignment: .top) { topBar }
        .sheet(isPresented: $showSearch) { SearchSheet() }
        .sheet(isPresented: $showPreferences) { PreferencesSheet() }
        .sheet(isPresented: $showStops) { StopsSheet() }
        .sheet(isPresented: $showSteps) {
            if let route = model.plannedRoute {
                NavigationStack {
                    StepList(steps: route.steps)
                        .navigationTitle(RouteFormatting.duration(route.totalSeconds))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSteps = false } } }
                }
                .presentationDetents([.medium, .large])
            }
        }
        .alert(model.isEditingSavedRoute ? "Update route" : "Save route", isPresented: $showSave) {
            TextField("Name", text: $saveName)
            Button("Save") { model.saveCurrentRoute(named: saveName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saved routes work offline and can be followed step by step.")
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { model.lastError != nil },
            set: { if !$0 { model.lastError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.lastError ?? "")
        }
    }

    private var mapOverlay: MapOverlay {
        MapOverlay(
            routeCoordinates: model.plannedRoute?.coordinates ?? [],
            waypointCoordinates: model.waypoints.compactMap { model.coordinate(for: $0) },
            selectedEdgeID: model.selectedEdgeID,
            selectedPlaceID: model.selectedPlaceID,
            avoidedEdgeIDs: model.preferences.avoidedEdgeIDs,
            showBuses: model.preferences.useSkiBuses,
            focus: model.focus
        )
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { showSearch = true } label: {
                Label("Search lifts, runs & places", systemImage: "magnifyingglass")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(.regularMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("searchButton")

            Button {
                locating = true
                Task {
                    await model.startFromCurrentLocation()
                    locating = false
                }
            } label: {
                Group {
                    if locating { ProgressView() } else { Image(systemName: "location.fill") }
                }
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Start at my location")
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }
}

/// Details and actions for the lift or run the user tapped.
struct FeatureCard: View {
    @Environment(AppModel.self) private var model
    let edge: SkiEdge

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                StepIcon(kind: edge.kind == .lift ? .lift : .run, difficulty: edge.difficulty)
                VStack(alignment: .leading, spacing: 2) {
                    Text(edge.displayName).font(.headline)
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    withAnimation(.snappy) { model.selectedEdgeID = nil }
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            HStack(spacing: 8) {
                if model.waypoints.isEmpty {
                    Button("Start here") { act { model.setStart(.edge(edge.id)) } }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Add stop") { act { model.addStop(.edge(edge.id)) } }
                        .buttonStyle(.borderedProminent)
                    Button("Start here") { act { model.setStart(.edge(edge.id)) } }
                        .buttonStyle(.bordered)
                }
                Spacer()
                let avoided = model.preferences.avoidedEdgeIDs.contains(edge.id)
                Button(avoided ? "Allow" : "Avoid", systemImage: avoided ? "checkmark.circle" : "nosign") {
                    model.toggleAvoid(edge.id)
                }
                .buttonStyle(.bordered)
                .tint(avoided ? .green : .red)
            }
            .controlSize(.regular)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var subtitle: String {
        var parts: [String] = []
        switch edge.kind {
        case .lift:
            parts.append(edge.liftType?.displayName ?? "Lift")
            if let duration = edge.durationS { parts.append("\(RouteFormatting.duration(duration)) ride") }
        case .run:
            parts.append(edge.difficulty.map { $0.colorName.capitalized } ?? "Unmarked")
        case .link, .bus:
            break
        }
        parts.append(RouteFormatting.distance(edge.lengthM))
        if let area = edge.area { parts.append(area) }
        return parts.joined(separator: " · ")
    }

    private func act(_ change: () -> Void) {
        withAnimation(.snappy) {
            change()
            model.selectedEdgeID = nil
        }
    }
}

/// Details and actions for the village, pass or hut picked in search or on the map. Routes go to where it is
/// reached (a lift's valley station, or the nearest lift station or run point), as the subtitle says.
struct PlaceCard: View {
    @Environment(AppModel.self) private var model
    let place: Place

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                PlaceIcon(kind: place.kind)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name).font(.headline)
                    Text(model.network?.subtitle(for: place) ?? place.kind.displayName)
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    withAnimation(.snappy) { model.selectedPlaceID = nil }
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            HStack(spacing: 8) {
                if model.waypoints.isEmpty {
                    Button("Start here") { act { model.setStart(.node(place.node)) } }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Add stop") { act { model.addStop(.node(place.node)) } }
                        .buttonStyle(.borderedProminent)
                    Button("Start here") { act { model.setStart(.node(place.node)) } }
                        .buttonStyle(.bordered)
                }
                Spacer()
            }
            .controlSize(.regular)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("placeCard")
    }

    private func act(_ change: () -> Void) {
        withAnimation(.snappy) {
            change()
            model.selectedPlaceID = nil
        }
    }
}
