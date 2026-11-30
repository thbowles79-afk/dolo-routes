import CoreLocation
import SwiftUI
import UIKit
@preconcurrency import MapLibre
import SkiCore

/// Everything the map draws on top of the base style. Cheap to compare, so SwiftUI updates
/// only touch MapLibre when something actually changed.
struct MapOverlay: Equatable {
    var routeCoordinates: [Coordinate] = []
    var highlightCoordinates: [Coordinate] = []
    var waypointCoordinates: [Coordinate] = []
    var selectedEdgeID: String? = nil
    /// A village, pass or hut picked in search or on the map: ringed in yellow.
    var selectedPlaceID: String? = nil
    var avoidedEdgeIDs: Set<String> = []
    /// Draw the ski bus lines (only while "Use ski buses" is on).
    var showBuses = false
    var followUser = false
    var focus: FocusRequest? = nil
}

/// MapLibre map showing the Dolomites piste network (colored by difficulty), lifts, huts and passes, the planned
/// route, numbered stops and the user's position.
struct SkiMapView: UIViewRepresentable {
    let network: SkiNetwork?
    let styleURL: URL
    var overlay: MapOverlay
    var onTapEdge: (String) -> Void = { _ in }
    var onTapPlace: (String) -> Void = { _ in }
    var onTapEmpty: (Coordinate) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> MLNMapView {
        let map = MLNMapView(frame: .zero, styleURL: styleURL)
        map.delegate = context.coordinator
        // UI tests run without the location prompt; everywhere else show the blue dot.
        map.showsUserLocation = !ProcessInfo.processInfo.arguments.contains("-ui-testing")
        map.isPitchEnabled = false
        map.minimumZoomLevel = 7
        map.maximumZoomLevel = 18
        map.compassViewPosition = .topLeft
        let c = MapConfiguration.initialCenter
        map.setCenter(CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude), zoomLevel: c.zoom, animated: false)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        for recognizer in map.gestureRecognizers ?? [] where recognizer is UITapGestureRecognizer {
            tap.require(toFail: recognizer)
        }
        map.addGestureRecognizer(tap)
        context.coordinator.mapView = map
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        context.coordinator.parent = self
        if map.styleURL != styleURL {
            context.coordinator.styleWillChange()
            map.styleURL = styleURL
        }
        context.coordinator.apply(overlay, to: map)
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate {
        enum ID {
            static let network = "dolo-network"
            static let route = "dolo-route"
            static let highlight = "dolo-highlight"
            static let stops = "dolo-stops"
            static let runCasing = "dolo-runs-casing"
            static let liftCasing = "dolo-lifts-casing"
            static let lifts = "dolo-lifts"
            static let selected = "dolo-selected"
            static let avoided = "dolo-avoided"
            static let labels = "dolo-labels"
            static let buses = "dolo-buses"
            static let places = "dolo-places"
            static let placeLabels = "dolo-place-labels"
            static let placeSelected = "dolo-place-selected"
            static func runs(_ difficulty: String) -> String { "dolo-runs-\(difficulty)" }
        }

        var parent: SkiMapView
        weak var mapView: MLNMapView?
        private var styleReady = false
        private var applied: MapOverlay?
        private var lastFocusID: UUID?

        init(parent: SkiMapView) {
            self.parent = parent
        }

        func styleWillChange() {
            styleReady = false
            applied = nil
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            installLayers(in: style)
            styleReady = true
            applied = nil
            apply(parent.overlay, to: mapView)
        }

        // MARK: Layers

        private func installLayers(in style: MLNStyle) {
            if let network = parent.network {
                let features: [MLNPolylineFeature] = network.edges.compactMap { edge in
                    guard edge.kind != .link, !edge.isDescent else { return nil }  // way down shares the line
                    let coords = edge.geometry.map { $0.clCoordinate }
                    let feature = MLNPolylineFeature(coordinates: coords, count: UInt(coords.count))
                    feature.identifier = edge.id
                    feature.attributes = [
                        "id": edge.id,
                        "kind": edge.kind.rawValue,
                        "difficulty": edge.difficulty?.rawValue ?? "unknown",
                        "label": edge.isNamed ? edge.displayName : "",
                    ]
                    return feature
                }
                let source = MLNShapeSource(identifier: ID.network, features: features, options: nil)
                style.addSource(source)

                let runCasing = line(ID.runCasing, source, color: UIColor.white.withAlphaComponent(0.9), width: 5.5)
                runCasing.predicate = NSPredicate(format: "kind == 'run'")
                style.addLayer(runCasing)

                for (difficulty, color) in PisteColors.byDifficulty {
                    let layer = line(ID.runs(difficulty), source, color: color, width: 3)
                    layer.predicate = NSPredicate(format: "kind == 'run' AND difficulty == %@", difficulty)
                    if difficulty == Difficulty.freeride.rawValue {
                        layer.lineDashPattern = NSExpression(forConstantValue: [2, 1.5])
                    }
                    style.addLayer(layer)
                }

                let liftCasing = line(ID.liftCasing, source, color: UIColor.white.withAlphaComponent(0.9), width: 4.5)
                liftCasing.predicate = NSPredicate(format: "kind == 'lift'")
                style.addLayer(liftCasing)
                let lifts = line(ID.lifts, source, color: PisteColors.lift, width: 2)
                lifts.predicate = NSPredicate(format: "kind == 'lift'")
                style.addLayer(lifts)

                let buses = line(ID.buses, source, color: PisteColors.bus, width: 2.5)
                buses.predicate = NSPredicate(format: "kind == 'bus'")
                buses.lineDashPattern = NSExpression(forConstantValue: [1.6, 1.6])
                buses.isVisible = false
                style.addLayer(buses)

                let avoided = line(ID.avoided, source, color: UIColor.systemRed, width: 2)
                avoided.lineDashPattern = NSExpression(forConstantValue: [1, 1.2])
                avoided.lineOpacity = NSExpression(forConstantValue: 0.9)
                avoided.predicate = NSPredicate(format: "id == '__none__'")
                style.addLayer(avoided)

                let selected = line(ID.selected, source, color: PisteColors.current, width: 8)
                selected.lineOpacity = NSExpression(forConstantValue: 0.85)
                selected.predicate = NSPredicate(format: "id == '__none__'")
                style.addLayer(selected)
            }

            let routeSource = MLNShapeSource(identifier: ID.route, shape: nil, options: nil)
            style.addSource(routeSource)
            style.addLayer(line("\(ID.route)-casing", routeSource, color: .white, width: 10))
            style.addLayer(line(ID.route, routeSource, color: PisteColors.route, width: 6))

            let highlightSource = MLNShapeSource(identifier: ID.highlight, shape: nil, options: nil)
            style.addSource(highlightSource)
            style.addLayer(line(ID.highlight, highlightSource, color: PisteColors.current, width: 7))

            if let network = parent.network {
                installPlaces(network, in: style)
            }

            if parent.network != nil {
                let labels = MLNSymbolStyleLayer(identifier: ID.labels, source: style.source(withIdentifier: ID.network)!)
                labels.predicate = NSPredicate(format: "label != '' AND kind != 'bus'")
                labels.text = NSExpression(forKeyPath: "label")
                labels.symbolPlacement = NSExpression(forConstantValue: "line")
                labels.textFontNames = NSExpression(forConstantValue: MapConfiguration.labelFont)
                labels.textFontSize = NSExpression(forConstantValue: 12)
                labels.textColor = NSExpression(forConstantValue: UIColor(white: 0.1, alpha: 1))
                labels.textHaloColor = NSExpression(forConstantValue: UIColor.white)
                labels.textHaloWidth = NSExpression(forConstantValue: 1.5)
                labels.minimumZoomLevel = 12.5
                style.addLayer(labels)
            }

            let stopsSource = MLNShapeSource(identifier: ID.stops, shape: nil, options: nil)
            style.addSource(stopsSource)
            let circles = MLNCircleStyleLayer(identifier: "\(ID.stops)-circles", source: stopsSource)
            circles.circleRadius = NSExpression(forConstantValue: 11)
            circles.circleColor = NSExpression(forConstantValue: PisteColors.route)
            circles.circleStrokeColor = NSExpression(forConstantValue: UIColor.white)
            circles.circleStrokeWidth = NSExpression(forConstantValue: 2)
            style.addLayer(circles)
            let numbers = MLNSymbolStyleLayer(identifier: "\(ID.stops)-numbers", source: stopsSource)
            numbers.text = NSExpression(forKeyPath: "label")
            numbers.textFontNames = NSExpression(forConstantValue: MapConfiguration.labelFont)
            numbers.textFontSize = NSExpression(forConstantValue: 12)
            numbers.textColor = NSExpression(forConstantValue: UIColor.white)
            numbers.textAllowsOverlap = NSExpression(forConstantValue: true)
            numbers.iconAllowsOverlap = NSExpression(forConstantValue: true)
            style.addLayer(numbers)
        }

        /// Huts and passes as small brown dots from zoom 11.5, named from 13 (villages are on the base map already).
        /// The selected place, of any kind, gets a yellow ring.
        private func installPlaces(_ network: SkiNetwork, in style: MLNStyle) {
            let points = network.places.map { place -> MLNPointFeature in
                let p = MLNPointFeature()
                p.coordinate = place.coordinate.clCoordinate
                p.attributes = ["id": place.id, "kind": place.kind.rawValue, "label": place.name]
                return p
            }
            let source = MLNShapeSource(identifier: ID.places, features: points, options: nil)
            style.addSource(source)

            let selected = MLNCircleStyleLayer(identifier: ID.placeSelected, source: source)
            selected.circleRadius = NSExpression(forConstantValue: 12)
            selected.circleColor = NSExpression(forConstantValue: PisteColors.current)
            selected.circleOpacity = NSExpression(forConstantValue: 0.9)
            selected.predicate = NSPredicate(format: "id == '__none__'")
            style.addLayer(selected)

            let dots = MLNCircleStyleLayer(identifier: ID.places, source: source)
            dots.predicate = NSPredicate(format: "kind != 'village'")
            dots.circleRadius = NSExpression(forConstantValue: 5)
            dots.circleColor = NSExpression(forConstantValue: PisteColors.place)
            dots.circleStrokeColor = NSExpression(forConstantValue: UIColor.white)
            dots.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
            dots.minimumZoomLevel = 11.5
            style.addLayer(dots)

            let labels = MLNSymbolStyleLayer(identifier: ID.placeLabels, source: source)
            labels.predicate = NSPredicate(format: "kind != 'village'")
            labels.text = NSExpression(forKeyPath: "label")
            labels.textFontNames = NSExpression(forConstantValue: MapConfiguration.labelFont)
            labels.textFontSize = NSExpression(forConstantValue: 11.5)
            labels.textColor = NSExpression(forConstantValue: PisteColors.place)
            labels.textHaloColor = NSExpression(forConstantValue: UIColor.white)
            labels.textHaloWidth = NSExpression(forConstantValue: 1.5)
            labels.textAnchor = NSExpression(forConstantValue: "top")
            labels.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: 0.7)))
            labels.textOptional = NSExpression(forConstantValue: true)
            labels.minimumZoomLevel = 13
            style.addLayer(labels)
        }

        private func line(_ id: String, _ source: MLNSource, color: UIColor, width: Double) -> MLNLineStyleLayer {
            let layer = MLNLineStyleLayer(identifier: id, source: source)
            layer.lineColor = NSExpression(forConstantValue: color)
            layer.lineWidth = NSExpression(forConstantValue: width)
            layer.lineCap = NSExpression(forConstantValue: "round")
            layer.lineJoin = NSExpression(forConstantValue: "round")
            return layer
        }

        // MARK: Updates

        func apply(_ overlay: MapOverlay, to map: MLNMapView) {
            if applied?.followUser != overlay.followUser || (applied == nil && overlay.followUser) {
                map.userTrackingMode = overlay.followUser ? .followWithCourse : .none
            }
            if let focus = overlay.focus, focus.id != lastFocusID, !overlay.followUser {
                lastFocusID = focus.id
                let b = MLNCoordinateBounds(sw: focus.bounds.southWest.clCoordinate, ne: focus.bounds.northEast.clCoordinate)
                map.setVisibleCoordinateBounds(
                    b, edgePadding: UIEdgeInsets(top: 90, left: 40, bottom: 280, right: 40), animated: true, completionHandler: nil
                )
            }
            guard styleReady, let style = map.style else { return }
            let old = applied
            applied = overlay

            if old?.routeCoordinates != overlay.routeCoordinates {
                (style.source(withIdentifier: ID.route) as? MLNShapeSource)?.shape = polyline(overlay.routeCoordinates)
            }
            if old?.highlightCoordinates != overlay.highlightCoordinates {
                (style.source(withIdentifier: ID.highlight) as? MLNShapeSource)?.shape = polyline(overlay.highlightCoordinates)
            }
            if old?.waypointCoordinates != overlay.waypointCoordinates {
                let points = overlay.waypointCoordinates.enumerated().map { (index, c) -> MLNPointFeature in
                    let p = MLNPointFeature()
                    p.coordinate = c.clCoordinate
                    p.attributes = ["label": "\(index + 1)"]
                    return p
                }
                (style.source(withIdentifier: ID.stops) as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: points)
            }
            if old?.selectedPlaceID != overlay.selectedPlaceID {
                (style.layer(withIdentifier: ID.placeSelected) as? MLNCircleStyleLayer)?.predicate =
                    NSPredicate(format: "id == %@", overlay.selectedPlaceID ?? "__none__")
            }
            if old?.selectedEdgeID != overlay.selectedEdgeID {
                (style.layer(withIdentifier: ID.selected) as? MLNLineStyleLayer)?.predicate =
                    NSPredicate(format: "id == %@", overlay.selectedEdgeID ?? "__none__")
            }
            if old?.showBuses != overlay.showBuses {
                style.layer(withIdentifier: ID.buses)?.isVisible = overlay.showBuses
            }
            if old?.avoidedEdgeIDs != overlay.avoidedEdgeIDs {
                let ids = overlay.avoidedEdgeIDs.isEmpty ? ["__none__"] : Array(overlay.avoidedEdgeIDs)
                (style.layer(withIdentifier: ID.avoided) as? MLNLineStyleLayer)?.predicate = NSPredicate(format: "id IN %@", ids)
            }
        }

        private func polyline(_ coordinates: [Coordinate]) -> MLNShape? {
            guard coordinates.count >= 2 else { return nil }
            let coords = coordinates.map { $0.clCoordinate }
            return MLNPolylineFeature(coordinates: coords, count: UInt(coords.count))
        }

        // MARK: Taps

        @objc func handleTap(_ sender: UITapGestureRecognizer) {
            guard sender.state == .ended, let map = mapView else { return }
            let point = sender.location(in: map)
            let coordinate = Coordinate(map.convert(point, toCoordinateFrom: map))
            // A hut or pass under the finger wins over the run it sits on.
            let placeRect = CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24)
            let placeHit = map.visibleFeatures(in: placeRect, styleLayerIdentifiers: [ID.places, ID.placeLabels]).lazy
                .compactMap { $0.attribute(forKey: "id") as? String }.first
            if let placeHit {
                parent.onTapPlace(placeHit)
                return
            }
            let rect = CGRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32)
            var layers: Set<String> = [ID.lifts, ID.liftCasing, ID.runCasing]
            for (difficulty, _) in PisteColors.byDifficulty { layers.insert(ID.runs(difficulty)) }
            let ids = Set(map.visibleFeatures(in: rect, styleLayerIdentifiers: layers).compactMap {
                $0.attribute(forKey: "id") as? String
            })
            // Several lines can be under a finger: pick the geometrically closest one.
            let best = ids.compactMap { id -> (String, Double)? in
                guard let edge = parent.network?.edge(id: id),
                      let p = Geo.project(coordinate, onto: edge.geometry) else { return nil }
                return (id, p.distance)
            }.min { $0.1 < $1.1 }
            if let best {
                parent.onTapEdge(best.0)
            } else {
                parent.onTapEmpty(coordinate)
            }
        }
    }
}
