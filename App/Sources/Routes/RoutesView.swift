import SwiftUI
import SkiCore

struct RoutesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.savedRoutes) { route in
                    NavigationLink(value: route.id) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(route.name).font(.headline)
                            Text(route.summary).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .onDelete { offsets in
                    model.delete(Set(offsets.map { model.savedRoutes[$0].id }))
                }
            }
            .overlay {
                if model.savedRoutes.isEmpty {
                    ContentUnavailableView(
                        "No saved routes",
                        systemImage: "map",
                        description: Text("Plan a route on the map and tap Save. Saved routes work without signal.")
                    )
                }
            }
            .navigationTitle("My routes")
            .navigationDestination(for: UUID.self) { id in
                if let route = model.savedRoutes.first(where: { $0.id == id }) {
                    RouteDetailView(route: route)
                }
            }
        }
    }
}

struct RouteDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let route: SavedRoute
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(route.summary).font(.headline)
                    if route.dataVersion != model.network?.dataVersion {
                        Label("Saved with older ski data. Open in planner to refresh it.", systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Button {
                    model.follow(route)
                } label: {
                    Label("Follow this route", systemImage: "location.north.line.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }
            Section("Steps") {
                StepRows(steps: route.steps)
            }
        }
        .navigationTitle(route.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Open in planner", systemImage: "map") { model.edit(route) }
                    Button("Rename", systemImage: "pencil") {
                        newName = route.name
                        renaming = true
                    }
                    if let url = model.shareURL(for: RouteLink(saved: route)) {
                        ShareLink(item: url, subject: Text(route.name), message: Text(route.summary)) {
                            Label("Share link", systemImage: "link")
                        }
                    }
                    ShareLink(item: route.shareText) { Label("Share as text", systemImage: "square.and.arrow.up") }
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        model.delete([route.id])
                        dismiss()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert("Rename route", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { model.rename(route, to: newName) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

/// Numbered, followable list of steps.
struct StepList: View {
    let steps: [RouteStep]
    var currentIndex: Int? = nil

    var body: some View {
        List { StepRows(steps: steps, currentIndex: currentIndex) }
    }
}

struct StepRows: View {
    let steps: [RouteStep]
    var currentIndex: Int? = nil

    var body: some View {
        ForEach(steps) { step in
            HStack(spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    StepIcon(kind: step.kind, difficulty: step.difficulty)
                    if let currentIndex, step.id < currentIndex {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.white, .green)
                            .offset(x: 4, y: 4)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(step.id + 1). \(step.instruction)")
                        .font(.body.weight(step.id == currentIndex ? .bold : .regular))
                    Text(step.detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            .opacity(currentIndex.map { step.id < $0 ? 0.55 : 1 } ?? 1)
            .listRowBackground(step.id == currentIndex ? Color.yellow.opacity(0.18) : nil)
            .accessibilityElement(children: .combine)
        }
    }
}
