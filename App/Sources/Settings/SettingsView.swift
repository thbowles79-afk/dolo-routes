import SwiftUI
import SkiCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(OfflineMapStore.self) private var offline

    var body: some View {
        @Bindable var settings = model.settings
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        OfflineMapsView()
                    } label: {
                        LabeledContent {
                            Text(ByteCountFormatter.string(fromByteCount: Int64(offline.totalBytes), countStyle: .file))
                        } label: {
                            Label("Offline maps", systemImage: "arrow.down.circle")
                        }
                    }
                } footer: {
                    Text("Lifts, runs and your routes always work without signal. Offline maps add the background map.")
                }

                Section("On the mountain") {
                    Toggle("Keep screen on while following", isOn: $settings.keepScreenAwake)
                    Toggle("Keep guiding when locked", isOn: $settings.followInBackground)
                    Toggle("Notify me about the next step", isOn: $settings.notifyStepChanges)
                }

                Section {
                    Picker("Map style", selection: $settings.mapStyleURL) {
                        ForEach(MapConfiguration.stylePresets) { preset in
                            Text(preset.name).tag(preset.url)
                        }
                        if !MapConfiguration.stylePresets.contains(where: { $0.url == settings.mapStyleURL }) {
                            Text("Custom").tag(settings.mapStyleURL)
                        }
                    }
                    TextField("Custom style URL", text: $settings.mapStyleURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.footnote.monospaced())
                } header: {
                    Text("Map")
                } footer: {
                    Text("Any MapLibre style URL works, e.g. MapTiler Outdoor with your own key. Offline downloads are tied to the style they were made with.")
                }

                Section("About") {
                    NavigationLink("Data, licenses & safety") { AboutView() }
                    LabeledContent("Ski data", value: model.network?.dataVersion ?? "–")
                    LabeledContent("App version", value: Bundle.main.appVersion)
                }
            }
            .navigationTitle("Settings")
        }
    }
}

struct OfflineMapsView: View {
    @Environment(AppModel.self) private var model
    @Environment(OfflineMapStore.self) private var offline

    var body: some View {
        List {
            Section {
                ForEach(model.network?.regions ?? []) { region in
                    OfflineRegionRow(region: region, status: offline.status(for: region))
                }
            } footer: {
                Text("Download each area on Wi-Fi before your trip. Map tiles: OpenFreeMap (OpenStreetMap data). Each download stays within the provider's limits (≤ 3,000 tiles, ≤ 50 MB).")
            }
        }
        .navigationTitle("Offline maps")
    }
}

private struct OfflineRegionRow: View {
    @Environment(AppModel.self) private var model
    @Environment(OfflineMapStore.self) private var offline
    let region: OfflineRegion
    let status: OfflineMapStore.Status

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(region.name).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                actions
            }
            if status.phase == .downloading || status.phase == .paused {
                ProgressView(value: status.fraction)
            }
            if case .failed(let message) = status.phase {
                Text(message).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
    }

    private var detail: String {
        let estimate = ByteCountFormatter.string(fromByteCount: Int64(region.estimatedBytes), countStyle: .file)
        switch status.phase {
        case .complete:
            return "Downloaded · \(ByteCountFormatter.string(fromByteCount: Int64(status.bytes), countStyle: .file))"
        case .downloading:
            return "Downloading \(Int(status.fraction * 100)) %"
        case .paused:
            return "Paused · \(Int(status.fraction * 100)) %"
        case .notDownloaded, .failed:
            return "About \(estimate) · \(region.tileCount) tiles"
        }
    }

    @ViewBuilder private var actions: some View {
        switch status.phase {
        case .notDownloaded, .failed:
            Button("Download", systemImage: "arrow.down.circle") {
                offline.download(region, styleURL: model.settings.styleURL)
            }
            .labelStyle(.iconOnly)
            .font(.title2)
        case .downloading:
            Button("Pause", systemImage: "pause.circle") { offline.pause(region) }
                .labelStyle(.iconOnly)
                .font(.title2)
        case .paused:
            HStack(spacing: 14) {
                Button("Resume", systemImage: "play.circle") { offline.download(region, styleURL: model.settings.styleURL) }
                Button("Delete", systemImage: "trash", role: .destructive) { offline.delete(region) }
            }
            .labelStyle(.iconOnly)
            .font(.title2)
        case .complete:
            Button("Delete", systemImage: "trash", role: .destructive) { offline.delete(region) }
                .labelStyle(.iconOnly)
                .font(.title3)
        }
    }
}

struct AboutView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section("Safety") {
                Text("Dolo Routes doesn't know which lifts and runs are open today, nor about closures, avalanche danger or weather. Always follow signage, the ski patrol and the official resort apps, and plan within your ability.")
                Text("Route times are estimates for average conditions, including typical lift queues.")
            }
            Section("Data") {
                Text(model.network?.attribution ?? "Piste and lift data © OpenStreetMap contributors (ODbL 1.0)")
                Link("OpenStreetMap copyright & license", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                Text("Map tiles: OpenFreeMap · © OpenMapTiles · © OpenStreetMap contributors")
                Link("Improve the ski map on OpenStreetMap", destination: URL(string: "https://www.openstreetmap.org/#map=11/46.55/11.85")!)
            }
            Section("Software") {
                Text("Map rendering: MapLibre Native (BSD 2-Clause).")
                Text("Dolo Routes is a personal project and not affiliated with Dolomiti Superski or any lift operator.")
            }
        }
        .navigationTitle("About")
    }
}

extension Bundle {
    var appVersion: String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
