import Foundation
import Observation
@preconcurrency import MapLibre
import SkiCore

/// Manages MapLibre offline packs for the precomputed ski regions.
///
/// Lifts, runs and saved routes are bundled with the app and always work offline; these packs
/// add the background map (terrain, roads, villages) for places without signal.
@Observable
final class OfflineMapStore {
    enum Phase: Equatable {
        case notDownloaded
        case downloading
        case paused
        case complete
        case failed(String)
    }

    struct Status: Equatable {
        var phase: Phase
        var completedResources: UInt64 = 0
        var expectedResources: UInt64 = 0
        var bytes: UInt64 = 0

        var fraction: Double {
            expectedResources > 0 ? min(1, Double(completedResources) / Double(expectedResources)) : 0
        }
    }

    /// OpenFreeMap allows at most 50 MB per user-initiated download.
    static let maxBytesPerRegion: UInt64 = 50_000_000

    private(set) var statuses: [String: Status] = [:]

    @ObservationIgnored private var packs: [String: MLNOfflinePack] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var packsObservation: NSKeyValueObservation?

    private struct PackContext: Codable {
        let regionID: String
        let name: String
        let styleURL: String
    }

    init() {
        let center = NotificationCenter.default
        // MapLibre posts offline-pack notifications and calls its completion handlers on the main
        // queue (we also ask for `.main` below), so handing the non-Sendable notification/pack to
        // the main actor is safe. `nonisolated(unsafe)` tells the compiler we've checked that.
        observers.append(center.addObserver(forName: .MLNOfflinePackProgressChanged, object: nil, queue: .main) { [weak self] note in
            nonisolated(unsafe) let note = note
            MainActor.assumeIsolated {
                guard let pack = note.object as? MLNOfflinePack else { return }
                self?.update(from: pack)
            }
        })
        observers.append(center.addObserver(forName: .MLNOfflinePackError, object: nil, queue: .main) { [weak self] note in
            nonisolated(unsafe) let note = note
            MainActor.assumeIsolated {
                guard let self, let pack = note.object as? MLNOfflinePack, let id = Self.regionID(of: pack) else { return }
                let error = note.userInfo?[MLNOfflinePackUserInfoKey.error] as? NSError
                var status = self.statuses[id] ?? Status(phase: .failed(""))
                status.phase = .failed(error?.localizedDescription ?? "Download failed")
                self.statuses[id] = status
            }
        })
        packsObservation = MLNOfflineStorage.shared.observe(\.packs, options: [.initial, .new]) { [weak self] _, _ in
            guard let store = self else { return }
            Task { @MainActor in store.reloadPacks() }
        }
    }

    func status(for region: OfflineRegion) -> Status {
        statuses[region.id] ?? Status(phase: .notDownloaded)
    }

    func download(_ region: OfflineRegion, styleURL: URL) {
        if let pack = packs[region.id] {
            pack.resume()
            statuses[region.id]?.phase = .downloading
            return
        }
        guard let bounds = region.bounds else { return }
        let mlnBounds = MLNCoordinateBounds(sw: bounds.southWest.clCoordinate, ne: bounds.northEast.clCoordinate)
        let offlineRegion = MLNTilePyramidOfflineRegion(
            styleURL: styleURL, bounds: mlnBounds, fromZoomLevel: region.minZoom, toZoomLevel: region.maxZoom
        )
        let context = (try? JSONEncoder().encode(
            PackContext(regionID: region.id, name: region.name, styleURL: styleURL.absoluteString)
        )) ?? Data()
        statuses[region.id] = Status(phase: .downloading)
        MLNOfflineStorage.shared.addPack(for: offlineRegion, withContext: context) { [weak self] pack, error in
            nonisolated(unsafe) let pack = pack
            MainActor.assumeIsolated {
                guard let self else { return }
                if let error {
                    self.statuses[region.id] = Status(phase: .failed(error.localizedDescription))
                    return
                }
                guard let pack else { return }
                self.packs[region.id] = pack
                pack.resume()
            }
        }
    }

    func pause(_ region: OfflineRegion) {
        packs[region.id]?.suspend()
        statuses[region.id]?.phase = .paused
    }

    func delete(_ region: OfflineRegion) {
        guard let pack = packs[region.id] else {
            statuses[region.id] = nil
            return
        }
        MLNOfflineStorage.shared.removePack(pack) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.packs[region.id] = nil
                self?.statuses[region.id] = nil
            }
        }
    }

    var totalBytes: UInt64 { statuses.values.reduce(0) { $0 + $1.bytes } }

    // MARK: Private

    private func reloadPacks() {
        for pack in MLNOfflineStorage.shared.packs ?? [] {
            guard let id = Self.regionID(of: pack) else { continue }
            packs[id] = pack
            update(from: pack)
            pack.requestProgress()
        }
    }

    private func update(from pack: MLNOfflinePack) {
        guard let id = Self.regionID(of: pack) else { return }
        packs[id] = pack
        let progress = pack.progress
        var status = Status(
            phase: .paused,
            completedResources: progress.countOfResourcesCompleted,
            expectedResources: progress.countOfResourcesExpected,
            bytes: progress.countOfBytesCompleted
        )
        switch pack.state {
        case .complete:
            status.phase = .complete
        case .active:
            status.phase = .downloading
        case .inactive, .unknown:
            let done = progress.countOfResourcesExpected > 0
                && progress.countOfResourcesCompleted >= progress.countOfResourcesExpected
            status.phase = done ? .complete : .paused
        case .invalid:
            status.phase = .failed("This download is no longer valid. Delete it and download again.")
        @unknown default:
            break
        }
        if progress.countOfBytesCompleted > Self.maxBytesPerRegion, pack.state == .active {
            pack.suspend()
            status.phase = .failed("Stopped at 50 MB, the tile provider's per-download limit.")
        }
        statuses[id] = status
    }

    private static func regionID(of pack: MLNOfflinePack) -> String? {
        try? JSONDecoder().decode(PackContext.self, from: pack.context).regionID
    }
}
