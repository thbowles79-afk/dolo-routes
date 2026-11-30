import SwiftUI
import SkiCore

/// Bottom card: stops, settings summary, route summary and the main actions.
struct RoutePanel: View {
    @Environment(AppModel.self) private var model
    @Binding var showSteps: Bool
    @Binding var showStops: Bool
    @Binding var showPreferences: Bool
    var onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.waypoints.isEmpty {
                emptyState
            } else {
                stopsRow
                summary
            }
            preferencesChip
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Plan a ski day").font(.headline)
            Text("Tap a lift or run, or search for a village or hut, to start. Add more stops and the app finds the lifts and runs in between.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let tours = model.network?.tours, !tours.isEmpty {
                Menu {
                    ForEach(tours) { tour in
                        Button {
                            model.loadTour(tour)
                        } label: {
                            Text(tour.name)
                            Text(tour.description)
                        }
                    }
                } label: {
                    Label("Ready-made tours", systemImage: "map")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.top, 6)
                .accessibilityIdentifier("toursMenu")
            }
        }
    }

    private var stopsRow: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(model.waypoints.enumerated()), id: \.offset) { index, waypoint in
                        HStack(spacing: 5) {
                            Text("\(index + 1)")
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(Color(uiColor: PisteColors.route), in: Circle())
                            Text(model.title(for: waypoint)).font(.subheadline).lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(.thinMaterial, in: Capsule())
                    }
                }
            }
            Menu {
                Button("Edit stops", systemImage: "list.number") { showStops = true }
                Button("Return to start", systemImage: "arrow.uturn.backward") { model.returnToStart() }
                if let link = model.currentRouteLink(), let url = model.shareURL(for: link) {
                    ShareLink(item: url, subject: Text(link.name ?? "Ski route")) {
                        Label("Share link", systemImage: "link")
                    }
                }
                Button("Clear route", systemImage: "trash", role: .destructive) { model.clearPlan() }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title2)
            }
            .accessibilityLabel("Route options")
        }
    }

    @ViewBuilder private var summary: some View {
        if let route = model.plannedRoute {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    metric(RouteFormatting.duration(route.totalSeconds), "total")
                    metric("\(route.liftCount)", route.liftCount == 1 ? "lift" : "lifts")
                    metric(RouteFormatting.distance(route.skiDistanceM), "skiing")
                    Spacer()
                    Button("Steps") { showSteps = true }
                        .buttonStyle(.bordered)
                }
                HStack {
                    Button(model.isEditingSavedRoute ? "Update" : "Save", systemImage: "square.and.arrow.down") { onSave() }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button {
                        model.follow(route, name: model.editingRouteName ?? model.defaultRouteName())
                    } label: {
                        Label("Start", systemImage: "location.north.line.fill").frame(minWidth: 110)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        } else if let error = model.planningError {
            Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.orange)
        } else {
            Text("Add another stop: tap a lift or run, or use ··· › Return to start for a loop.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var preferencesChip: some View {
        Button { showPreferences = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                Text(preferencesSummary).lineLimit(1)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("preferencesButton")
    }

    private var preferencesSummary: String {
        let p = model.preferences
        var parts = [p.maxDifficulty.displayName, "\(p.ability.displayName) pace"]
        if p.avoidDragLifts { parts.append("no drag lifts") }
        if p.useSkiBuses { parts.append("ski buses") }
        if !p.avoidedEdgeIDs.isEmpty { parts.append("\(p.avoidedEdgeIDs.count) avoided") }
        return parts.joined(separator: " · ")
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.title3.bold()).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Reorder or remove stops.
struct StopsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(model.waypoints.enumerated()), id: \.offset) { index, waypoint in
                    Label {
                        Text(model.title(for: waypoint))
                    } icon: {
                        Text("\(index + 1)").font(.callout.bold()).monospacedDigit()
                    }
                }
                .onDelete { model.removeStops(at: $0) }
                .onMove { model.moveStops(from: $0, to: $1) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Stops")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Routing preferences.
struct PreferencesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    Picker("Hardest runs", selection: $model.preferences.maxDifficulty) {
                        ForEach(DifficultyLimit.allCases) { Text($0.displayName).tag($0) }
                    }
                    Picker("Pace", selection: $model.preferences.ability) {
                        ForEach(SkiAbility.allCases) { Text($0.displayName).tag($0) }
                    }
                } footer: {
                    Text("Runs without a difficulty in OpenStreetMap are treated as red. Stops you pick yourself are always allowed.")
                }
                Section {
                    Toggle("Avoid drag lifts & T-bars", isOn: $model.preferences.avoidDragLifts)
                    Toggle("Allow freeride routes", isOn: $model.preferences.allowFreeride)
                } footer: {
                    Text("Freeride routes are unpatrolled off-piste itineraries. Only with the right skills and avalanche gear.")
                }
                Section {
                    Toggle("Use ski buses", isOn: $model.preferences.useSkiBuses)
                } footer: {
                    Text("Adds ski buses that join ski areas (Val di Fassa, Cortina, Armentarola–Falzarego). Times are typical: check the timetable. Some buses need a ticket.")
                }
                if !model.preferences.avoidedEdgeIDs.isEmpty {
                    Section("Avoided") {
                        ForEach(model.preferences.avoidedEdgeIDs.sorted(), id: \.self) { id in
                            HStack {
                                Text(model.network?.edge(id: id)?.displayName ?? id)
                                Spacer()
                                Button("Allow") { model.toggleAvoid(id) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Route settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("preferencesDone")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Search lifts and runs by name or number, and villages, passes and huts by any of their names.
struct SearchSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List(results) { hit in
                Button {
                    switch hit {
                    case .feature(let result):
                        model.focus(onEdges: result.edgeIDs)
                        model.selectedEdgeID = result.primaryEdgeID
                    case .place(let place):
                        model.focus(on: place)
                        model.selectedPlaceID = place.id
                    }
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        switch hit {
                        case .feature(let result):
                            StepIcon(kind: result.kind == .lift ? .lift : .run, difficulty: result.difficulty, size: 30)
                        case .place(let place):
                            PlaceIcon(kind: place.kind, size: 30)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hit.title).foregroundStyle(.primary)
                            Text(subtitle(hit)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .overlay {
                if query.isEmpty {
                    ContentUnavailableView("Search the Dolomites", systemImage: "magnifyingglass",
                                           description: Text("Try “Saslong”, “Passo Sella” or “Corvara”."))
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Lift, run, village or hut")
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.accessibilityIdentifier("searchClose")
                }
            }
        }
    }

    private var results: [SearchHit] { model.network?.searchAll(query) ?? [] }

    private func subtitle(_ hit: SearchHit) -> String {
        switch hit {
        case .feature(let result): result.subtitle
        case .place(let place): model.network?.subtitle(for: place) ?? place.kind.displayName
        }
    }
}
