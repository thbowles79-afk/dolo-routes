import SwiftUI
import SkiCore

@main
struct DoloRoutesApp: App {
    @State private var model: AppModel
    @State private var offlineMaps: OfflineMapStore

    init() {
        // MapLibre networking must be configured before the first map view or offline pack exists.
        MapConfiguration.configureNetworking()
        _model = State(initialValue: AppModel())
        _offlineMaps = State(initialValue: OfflineMapStore())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(offlineMaps)
                .task { await model.load() }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.loadState {
            case .loading:
                ProgressView("Loading Dolomites ski map…")
            case .failed(let message):
                ContentUnavailableView {
                    Label("Ski data missing", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                }
            case .ready:
                TabView(selection: $model.selectedTab) {
                    Tab("Plan", systemImage: "map", value: AppTab.plan) {
                        PlanView()
                    }
                    Tab("Routes", systemImage: "list.bullet.rectangle", value: AppTab.routes) {
                        RoutesView()
                    }
                    .badge(model.savedRoutes.count)
                    Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                        SettingsView()
                    }
                }
            }
        }
        .fullScreenCover(item: $model.activeFollow) { request in
            FollowView(request: request)
        }
        .onOpenURL { url in
            // Route links from the web planner or from friends. Don't hijack an active follow session.
            guard model.activeFollow == nil else { return }
            model.openLink(url)
        }
    }
}
